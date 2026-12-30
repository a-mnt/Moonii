import Foundation

public struct DeviceFile: Sendable {
    public let path: String
    public let source: URL
    public let size: Int
    public let label: String
}

/// Histoire convertie et chiffrée sur le Mac, prête à être copiée telle quelle.
public struct PreparedStory: Sendable {
    public let uuid: UUID
    public let title: String
    public let details: String
    public let nightMode: Bool
    public let episodeCount: Int
    public let needsFirmware2: Bool
    public let thumbnail: Data?
    public let files: [DeviceFile]
    public var totalBytes: Int { files.reduce(0) { $0 + $1.size } }
}

/// Conversions qui dépendent du système (AVFoundation, CoreGraphics).
public protocol MediaConverting {
    func image(_ data: Data, _ size: ImageSize) throws -> RGBImage
    /// Convertit n'importe quel fichier audio lisible en MP3 mono 44,1 kHz.
    func audio(from source: URL, to target: URL, control: TransferControl, progress: (Double) -> Void) throws
}

public enum PackKind: Equatable, Sendable {
    case studio, luniiPlain, luniiV2, luniiV3, luniiFlamBackup, flamPlain, flamBackup

    static func detect(_ archive: StoryArchive) throws -> PackKind? {
        let names = archive.names
        func file(_ name: String) -> String? { names.first { ($0 as NSString).lastPathComponent == name } }
        if file("uuid.bin") != nil {
            if names.contains(where: { $0.hasSuffix(".lua.plain") || $0.hasSuffix(".lua") }) { return .flamPlain }
            if file("ri.plain") != nil, file("si.plain") != nil, file("li.plain") != nil { return .luniiPlain }
        }
        if names.contains(where: { $0.lowercased().hasSuffix(".lsf") }) { return .flamBackup }
        if let ri = file("ri"), file("si") != nil, file("li") != nil, file("ni") != nil {
            if let bt = file("bt") { return archive.size(bt) == 0x20 ? .luniiV3 : .luniiV2 }
            if file("key") != nil { return .luniiFlamBackup }
            return try StoryCipher.decryptLuniiV2Head(archive.read(ri)).starts(with: Array("000\\".utf8)) ? .luniiV2 : nil
        }
        return file("story.json") != nil ? .studio : nil
    }
}

public enum StoryPreparer {
    public static let extensions = ["zip", "7z", "pk"]

    public static func open(_ url: URL, work: URL) throws -> StoryArchive {
        guard url.pathExtension.lowercased() == "7z" else { return try ZipReader(url) }
        #if os(iOS)
        throw MooniiError("Les packs .7z ne s'ouvrent pas \(Machine.on). Ouvrez-le avec Moonii sur un Mac, ou refaites-le en .zip.")
        #else
        let folder = work.appendingPathComponent("7z")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar") // lit le 7z, fourni avec macOS
        tar.arguments = ["-x", "-f", url.path, "-C", folder.path]
        tar.standardError = FileHandle.nullDevice
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw MooniiError("Ce fichier 7z est illisible ou incomplet.") }
        return try DirectoryArchive(folder)
        #endif
    }

    public static func displayTitle(_ url: URL) -> String { title(of: url) }

    /// Titre tiré du nom de fichier, pour les packs qui n'en contiennent pas.
    static func title(of url: URL) -> String {
        var name = url.deletingPathExtension().lastPathComponent
        for suffix in [".plain", ".v1", ".v2"] where name.lowercased().hasSuffix(suffix) { name.removeLast(suffix.count) }
        // Copies faites depuis une boîte : « 23023030A1B2.Titre.1234abcd ».
        if let end = name.range(of: #"\.[0-9a-fA-F]{8}$"#, options: .regularExpression) { name.removeSubrange(end) }
        if let start = name.range(of: #"^[0-9A-F]{8,16}\."#, options: .regularExpression), start.upperBound < name.endIndex { name.removeSubrange(start) }
        return name
    }

    /// Identité d'un pack en clair (`uuid.bin` et `_metadata.json`).
    static func plainIdentity(_ archive: StoryArchive) throws -> (UUID, title: String?, details: String?) {
        guard let uuid = UUID(bytes: Array(try archive.read("uuid.bin"))) else { throw MooniiError("L'identifiant de ce pack est incorrect.") }
        let meta = archive.names.contains("_metadata.json")
            ? (try? JSONSerialization.jsonObject(with: archive.read("_metadata.json"))) as? [String: Any] : nil
        return (uuid, meta?["title"] as? String, meta?["description"] as? String)
    }

    /// Dossier du pack portant l'identifiant de l'histoire.
    static func folderIdentity(_ archive: StoryArchive) throws -> (folder: String, uuid: UUID) {
        for name in archive.names {
            for part in name.split(separator: "/").dropLast() {
                if let uuid = UUID(loose: String(part)) { return (String(part), uuid) }
            }
        }
        throw MooniiError("L'identifiant de l'histoire manque dans ce pack.")
    }

    /// Prépare un pack pour cette boîte. `work` doit rester en place jusqu'à la fin de la copie.
    public static func prepare(_ url: URL, for device: StoryDevice, media: MediaConverting, work: URL,
                               control: TransferControl, progress: @escaping (Double) -> Void) throws -> PreparedStory {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let archive = try open(url, work: work)
        guard let kind = try PackKind.detect(archive) else { throw MooniiError("Moonii ne reconnaît pas ce format de pack.") }
        let builder = Builder(device: device, media: media, work: work, control: control, archive: archive, fileName: title(of: url), rawName: url.lastPathComponent, progress: progress)
        switch kind {
        case .studio: return try builder.studio()
        case .luniiPlain: return try builder.luniiPlain()
        case .luniiV2: return try builder.luniiV2()
        case .luniiV3: return try builder.luniiV3()
        case .luniiFlamBackup, .flamBackup, .flamPlain:
            guard let flam = device as? FlamDevice else { throw MooniiError("Cette histoire est faite pour la Flam : elle ne marche pas sur une Lunii.") }
            return try builder.flam(kind, flam)
        }
    }

    private final class Builder {
        let device: StoryDevice, media: MediaConverting, work: URL, control: TransferControl
        let archive: StoryArchive, fileName: String, rawName: String, progress: (Double) -> Void
        private var files: [DeviceFile] = []

        init(device: StoryDevice, media: MediaConverting, work: URL, control: TransferControl,
             archive: StoryArchive, fileName: String, rawName: String, progress: @escaping (Double) -> Void) {
            self.device = device; self.media = media; self.work = work; self.control = control
            self.archive = archive; self.fileName = fileName; self.rawName = rawName; self.progress = progress
        }

        private func add(_ path: String, _ data: Data, _ label: String = "Fichiers de l'histoire") throws {
            guard isSafePath(path) else { throw MooniiError("Ce pack contient un chemin de fichier interdit.") }
            guard !files.contains(where: { $0.path.lowercased() == path.lowercased() }) else {
                throw MooniiError("Ce pack contient deux fois le même fichier.")
            }
            let source = work.appendingPathComponent("f\(files.count)")
            try data.write(to: source)
            files.append(DeviceFile(path: path, source: source, size: data.count, label: label))
        }

        /// Chiffrement des histoires au format Lunii : 512 premiers octets, sauf `ni` et `nm`.
        private func lunii(_ name: String, _ data: Data) throws -> Data {
            if name.hasSuffix("ni") || name.hasSuffix("nm") { return data }
            if let lunii = device as? LuniiDevice { return try lunii.cipher(data) }
            let flam = try flamDevice()
            return try StoryCipher.encryptHead(data, key: StoryCipher.swapped(flam.storyKey), iv: StoryCipher.swapped(flam.storyIV))
        }

        private func flamDevice() throws -> FlamDevice {
            guard let flam = device as? FlamDevice else { throw MooniiError("Cette boîte n'est pas une Flam.") }
            return flam
        }

        /// Nom sur la boîte : minuscules sans extension, nom de fichier en majuscules à partir de 8 caractères.
        private func luniiPath(_ name: String) -> String {
            var path = name.hasSuffix(".plain") ? String(name.dropLast(6)) : name
            path = path.lowercased()
            for ext in [".mp3", ".bmp"] where path.hasSuffix(ext) { path.removeLast(4) }
            var parts = path.split(separator: "/").map(String.init)
            if let last = parts.last, last.count >= 8 { parts[parts.count - 1] = last.uppercased() }
            return parts.joined(separator: "/")
        }

        private func finishLunii(uuid: UUID, title: String, details: String, author: String?, night: Bool,
                                 episodes: Int, thumbnail: Data?) throws -> PreparedStory {
            if let lunii = device as? LuniiDevice {
                guard let ri = files.first(where: { $0.path == "ri" }) else { throw MooniiError("Ce pack est incomplet : la liste des images manque.") }
                try add("bt", lunii.authorization(ri: Data(contentsOf: ri.source)))
                if night, !files.contains(where: { $0.path == "nm" }) { try add("nm", Data()) }
                return PreparedStory(uuid: uuid, title: title, details: details, nightMode: night, episodeCount: episodes,
                                     needsFirmware2: false, thumbnail: thumbnail, files: files)
            }
            let ascii = Self.ascii(title)
            try add("info", Data("\(ascii)\n\(ascii)\n0\n\(ascii)\n\(Self.ascii(author ?? "No authors."))".utf8))
            let picture = thumbnail.flatMap { try? media.image($0, .thumbnail) }
                ?? RGBImage(width: 104, height: 104, pixels: (0..<104 * 104).flatMap { _ in [UInt8(0x37), 0x97, 0x92] })
            try add("img/thumbnail.lif", DeviceImage.liff(picture))
            if night, !files.contains(where: { $0.path == "nm" }) { try add("nm", Data()) }
            try add("key", flamDevice().keyFile)
            return PreparedStory(uuid: uuid, title: title, details: details, nightMode: night, episodeCount: episodes,
                                 needsFirmware2: true, thumbnail: thumbnail, files: files)
        }

        func studio() throws -> PreparedStory {
            let json = archive.names.first { ($0 as NSString).lastPathComponent == "story.json" }!
            let base = String(json.dropLast("story.json".count))
            let story = try StudioStory(json: archive.read(json))
            let total = max(1, story.images.count + story.sounds.count)
            var step = 0
            func asset(_ name: String) throws -> Data {
                try control.checkpoint()
                let path = base + "assets/" + name
                guard archive.names.contains(path) else { throw MooniiError("Il manque un fichier dans ce pack : \(name)") }
                return try archive.read(path)
            }
            func advance(_ part: Double = 1) { progress((Double(step) + part) / Double(total)); if part >= 1 { step += 1 } }

            for image in story.images {
                let data = try asset(image.asset)
                let bmp = DeviceImage.isReadyBMP(data) ? data : DeviceImage.bmpRLE4(try media.image(data, .screen), color: device is FlamDevice)
                try add("rf/000/" + image.short, lunii("image", bmp), "Images")
                advance()
            }
            for sound in story.sounds {
                var data = try asset(sound.asset)
                var bytes = Array(data)
                if !MP3File.isDeviceReady(bytes) {
                    let source = work.appendingPathComponent("source." + (sound.asset as NSString).pathExtension)
                    let target = work.appendingPathComponent("converti.mp3")
                    try data.write(to: source)
                    try media.audio(from: source, to: target, control: control) { advance(min($0, 0.99)) }
                    bytes = Array(try Data(contentsOf: target))
                }
                data = Data(bytes[MP3File.audioRange(bytes)])
                try add("sf/000/" + sound.short, lunii("audio", data), story.labels[sound.asset] ?? "Audio")
                advance()
            }
            try add("ri", lunii("ri", story.ri))
            try add("si", lunii("si", story.si))
            try add("li", lunii("li", story.li))
            try add("ni", story.ni)
            var thumbnail = archive.names.contains(base + "thumbnail.png") ? try archive.read(base + "thumbnail.png") : nil
            if thumbnail == nil, let first = story.images.first { thumbnail = try asset(first.asset) }
            return try finishLunii(uuid: story.uuid, title: story.title, details: story.description, author: nil,
                                   night: story.nightMode, episodes: story.episodeCount, thumbnail: thumbnail)
        }

        private func copyAll(skip: Set<String>, _ transform: (String, Data) throws -> (String, Data)?) throws {
            for (i, name) in archive.names.enumerated() {
                try control.checkpoint()
                if skip.contains((name as NSString).lastPathComponent) { continue }
                if let (path, data) = try transform(name, archive.read(name)) { try add(path, data, "Fichier \(i + 1)") }
                progress(Double(i + 1) / Double(archive.names.count))
            }
        }

        func luniiPlain() throws -> PreparedStory {
            let (uuid, title, details) = try StoryPreparer.plainIdentity(archive)
            var night = false
            try copyAll(skip: ["uuid.bin", "_metadata.json", "_thumbnail.png", "bt"]) { name, data in
                if name == "nm" { night = true }
                return try (self.luniiPath(name), self.lunii(name, data))
            }
            let thumbnail = archive.names.contains("_thumbnail.png") ? try archive.read("_thumbnail.png") : nil
            return try finishLunii(uuid: uuid, title: title ?? fileName, details: details ?? "", author: nil,
                                   night: night, episodes: 0, thumbnail: thumbnail)
        }

        private func inside(_ name: String, _ folder: String) -> String? {
            let parts = name.split(separator: "/")
            guard let i = parts.firstIndex(where: { $0 == folder }), i + 1 < parts.count else { return nil }
            return parts[(i + 1)...].joined(separator: "/")
        }

        func luniiV2() throws -> PreparedStory {
            let (folder, uuid) = try StoryPreparer.folderIdentity(archive)
            var night = false
            try copyAll(skip: ["uuid.bin", "bt"]) { name, data in
                guard let path = self.inside(name, folder) else { return nil }
                if path == "nm" { night = true }
                let plain = path.hasSuffix("ni") || path.hasSuffix("nm") ? data : try StoryCipher.decryptLuniiV2Head(data)
                return try (self.luniiPath(path), self.lunii(path, plain))
            }
            return try finishLunii(uuid: uuid, title: fileName, details: "", author: nil, night: night, episodes: 0, thumbnail: nil)
        }

        /// Sauvegarde d'une Lunii v3, à remettre telle quelle sur la même boîte.
        func luniiV3() throws -> PreparedStory {
            guard device is LuniiDevice, rawName.lowercased().hasPrefix(device.serial.lowercased() + ".") else {
                throw MooniiError("Ce pack est une sauvegarde de Lunii v3 : elle ne marche que sur la boîte d'origine.")
            }
            let (folder, uuid) = try StoryPreparer.folderIdentity(archive)
            try copyAll(skip: ["uuid.bin"]) { name, data in self.inside(name, folder).map { ($0, data) } }
            return PreparedStory(uuid: uuid, title: fileName, details: "", nightMode: files.contains { $0.path == "nm" }, episodeCount: 0,
                                 needsFirmware2: false, thumbnail: nil, files: files)
        }

        /// Histoires Flam natives, et sauvegardes faites sur cette même Flam.
        func flam(_ kind: PackKind, _ device: FlamDevice) throws -> PreparedStory {
            if kind == .flamPlain {
                let (uuid, title, details) = try StoryPreparer.plainIdentity(archive)
                try copyAll(skip: ["uuid.bin", "_metadata.json", "_thumbnail.png"]) { name, data in
                    let cipher = name.hasSuffix(".plain") || name.hasSuffix(".lua")
                    var path = name.hasSuffix(".plain") ? String(name.dropLast(6)) : name
                    if path.hasSuffix(".lua") { path = String(path.dropLast(4)) + ".lsf" }
                    return try (path, cipher ? self.flamCipher(data, device) : data)
                }
                try add("key", device.keyFile)
                return PreparedStory(uuid: uuid, title: title ?? fileName, details: details ?? "", nightMode: false, episodeCount: 0,
                                     needsFirmware2: false, thumbnail: nil, files: files)
            }
            let (folder, uuid) = try StoryPreparer.folderIdentity(archive)
            let keys = archive.names.first { ($0 as NSString).lastPathComponent == "bt" }
            if kind == .luniiFlamBackup, !rawName.lowercased().hasPrefix(device.serial.lowercased()) {
                throw MooniiError("Cette sauvegarde vient d'une autre Flam : elle ne marche que sur sa boîte d'origine.")
            }
            if kind == .flamBackup, keys == nil, !archive.names.contains(where: { ($0 as NSString).lastPathComponent == "key" }) {
                throw MooniiError("Il manque la clé dans cette sauvegarde de Flam.")
            }
            let secret = kind == .flamBackup ? try keys.map { Array(try archive.read($0)) } : nil
            if let secret, secret.count < 32 { throw MooniiError("La clé de cette sauvegarde est incorrecte.") }
            try copyAll(skip: secret == nil ? [] : ["bt", "key"]) { name, data in
                guard let path = self.inside(name, folder) else { return nil }
                guard let secret, path.hasSuffix(".lsf") || path.hasSuffix("info") else { return (path, data) }
                let plain = try StoryCipher.decryptAll(data, key: Array(secret[0..<16]), iv: Array(secret[16..<32]))
                return try (path, self.flamCipher(plain, device))
            }
            if secret != nil { try add("key", device.keyFile) }
            return PreparedStory(uuid: uuid, title: fileName, details: "", nightMode: files.contains { $0.path == "nm" }, episodeCount: 0,
                                 needsFirmware2: kind == .luniiFlamBackup, thumbnail: nil, files: files)
        }

        private func flamCipher(_ data: Data, _ device: FlamDevice) throws -> Data {
            try StoryCipher.encryptHead(data, key: device.storyKey, iv: device.storyIV, length: data.count)
        }

        /// La Flam n'affiche que l'ASCII dans ses listes.
        static func ascii(_ text: String) -> String {
            var t = text
            for (a, b) in [("œ", "oe"), ("Œ", "OE"), ("æ", "ae"), ("Æ", "AE"), ("’", "'"), ("‘", "'"), ("“", "\""), ("”", "\""),
                           ("«", "<<"), ("»", ">>"), ("–", "-"), ("—", "--"), ("…", "..."), ("\u{A0}", " "), ("\u{202F}", " "),
                           ("ß", "ss"), ("°", "deg"), ("€", "EUR"), ("\n", " "), ("\r", " ")] {
                t = t.replacingOccurrences(of: a, with: b)
            }
            return String(t.decomposedStringWithCanonicalMapping.unicodeScalars.filter { $0.value >= 32 && $0.value < 127 }.map(Character.init))
        }
    }
}
