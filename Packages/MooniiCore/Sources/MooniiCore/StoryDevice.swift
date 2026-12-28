import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Une histoire présente sur la boîte.
public struct DeviceStory: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var hidden: Bool
    public var nightMode = false
    /// Histoire au format Lunii (importée) : seules celles-ci acceptent le fichier de mode nuit.
    public var isLuniiFormat = false
    /// Le dossier de l'histoire existe bien sur la boîte.
    public var exists = true
    /// Titre écrit dans le fichier `info`, s'il est lisible.
    public var infoTitle: String?
}

/// Boîte à histoires montée comme volume USB. Le nom des dossiers et des listes dépend du modèle.
public class StoryDevice: @unchecked Sendable {
    public let root: URL
    public let firmware: String
    public let serial: String
    /// « Flam », « Lunii v3 »…
    public let model: String
    public let metadata: Data
    let lock = NSRecursiveLock()
    let fm = FileManager.default

    init(root: URL, firmware: String, serial: String, model: String, metadata: Data) {
        self.root = root; self.firmware = firmware; self.serial = serial; self.model = model; self.metadata = metadata
    }

    var stagingRoot: URL { root.appendingPathComponent(".moonii") }

    // MARK: À préciser par modèle

    /// Listes des histoires visibles puis masquées.
    var lists: [URL] { fatalError() }
    /// Extension donnée au fichier d'identité dans les sauvegardes.
    var metadataSuffix: String { fatalError() }
    func folder(_ id: UUID, hidden: Bool) -> URL { fatalError() }
    func decode(_ data: Data) throws -> [UUID] { fatalError() }
    func encode(_ ids: [UUID]) -> Data { fatalError() }
    func describe(_ story: inout DeviceStory, in dir: URL) {}
    func listsWritten() {}
    func check(_ story: PreparedStory) throws {}
    /// Dossiers d'histoires présents, pour repérer une liste disparue.
    var hasStoryFolders: Bool { false }
    /// Histoire ajoutée par un outil comme Moonii ou Lunii.QT : elle peut être relue. Les autres ne marchent que sur leur boîte.
    func isPersonal(_ dir: URL) -> Bool { false }
    func plain(_ data: Data) throws -> Data { data }
    /// Fichiers propres à cette boîte, inutiles dans une copie lisible partout.
    var ownFiles: Set<String> { ["bt", "key"] }

    public var capacity: (free: Int, total: Int) {
        let a = try? fm.attributesOfFileSystem(forPath: root.path)
        return ((a?[.systemFreeSize] as? NSNumber)?.intValue ?? 0, (a?[.systemSize] as? NSNumber)?.intValue ?? 0)
    }

    // MARK: Liste

    public func stories() throws -> [DeviceStory] {
        lock.lock(); defer { lock.unlock() }
        return try readIndex().map { entry in
            var story = DeviceStory(id: entry.id, hidden: entry.hidden)
            let dir = folder(entry.id, hidden: entry.hidden)
            story.exists = fm.fileExists(atPath: dir.path)
            story.isLuniiFormat = fm.fileExists(atPath: dir.appendingPathComponent("ni").path)
            story.nightMode = fm.fileExists(atPath: dir.appendingPathComponent("nm").path)
            describe(&story, in: dir)
            return story
        }
    }

    struct IndexEntry { let id: UUID; var hidden: Bool }

    private func readIndex() throws -> [IndexEntry] {
        var out: [IndexEntry] = [], seen = Set<UUID>()
        for (url, hidden) in zip(lists, [false, true]) where fm.fileExists(atPath: url.path) {
            for id in try decode(Data(contentsOf: url)) where seen.insert(id).inserted { out.append(IndexEntry(id: id, hidden: hidden)) }
        }
        // Sans liste mais avec des histoires, écrire une nouvelle liste les ferait disparaître du menu.
        if !fm.fileExists(atPath: lists[0].path), hasStoryFolders {
            throw MooniiError("La boîte contient des histoires mais plus de liste. Réparez-la d'abord avec Lunii.QT.")
        }
        return out
    }

    private func writeIndex(_ entries: [IndexEntry]) throws {
        try fm.createDirectory(at: lists[0].deletingLastPathComponent(), withIntermediateDirectories: true)
        for (url, hidden) in zip(lists, [false, true]) {
            let temporary = url.appendingPathExtension("tmp")
            try DeviceWriter.write(encode(entries.filter { $0.hidden == hidden }.map(\.id)), to: temporary)
            guard rename(temporary.path, url.path) == 0 else { throw DeviceWriter.failure("La liste des histoires") }
            DeviceWriter.removeSidecar(of: url)
        }
        listsWritten()
    }

    // MARK: Gestion

    func edit(_ change: (inout [IndexEntry]) throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        var entries = try readIndex()
        try change(&entries)
        try writeIndex(entries)
    }

    /// Réécrit l'ordre. Les histoires absentes de `order` gardent leur place à la fin.
    public func reorder(_ order: [UUID]) throws {
        try edit { entries in
            let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            entries = entries.enumerated().sorted {
                (rank[$0.element.id] ?? Int.max, $0.offset) < (rank[$1.element.id] ?? Int.max, $1.offset)
            }.map(\.element)
        }
    }

    public func setHidden(_ id: UUID, _ hidden: Bool) throws {
        try edit { entries in
            guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].hidden != hidden else { return }
            let target = folder(id, hidden: hidden)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: folder(id, hidden: !hidden), to: target)
            entries[i].hidden = hidden
        }
    }

    public func setNightMode(_ id: UUID, _ enabled: Bool) throws {
        lock.lock(); defer { lock.unlock() }
        guard let entry = try readIndex().first(where: { $0.id == id }) else { return }
        let file = folder(id, hidden: entry.hidden).appendingPathComponent("nm")
        if enabled { try DeviceWriter.write(Data(), to: file) } else if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
    }

    public func remove(_ id: UUID) throws {
        // La liste d'abord : une coupure laisse un dossier inutile, jamais une entrée cassée.
        try edit { entries in entries.removeAll { $0.id == id } }
        lock.lock(); defer { lock.unlock() }
        for hidden in [false, true] {
            let dir = folder(id, hidden: hidden)
            if fm.fileExists(atPath: dir.path) { try fm.removeItem(at: dir) }
        }
    }

    public func storySize(_ story: DeviceStory) -> Int {
        guard let walk = fm.enumerator(at: folder(story.id, hidden: story.hidden), includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let file as URL in walk { total += (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        return total
    }

    public func contains(_ id: UUID) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        return try readIndex().contains { $0.id == id }
    }

    /// Copie le fichier d'identité et les listes sur le Mac. L'identité contient les clés propres à cette boîte.
    public func backupIndex(to folder: URL) throws {
        lock.lock(); defer { lock.unlock() }
        let target = folder.appendingPathComponent(serial)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd-HHmmss"
        let prefix = stamp.string(from: Date())
        let identity = target.appendingPathComponent("v\(firmware)\(metadataSuffix)")
        if !fm.fileExists(atPath: identity.path) { try metadata.write(to: identity) }
        for (url, name) in zip(lists, ["list", "list.hidden"]) {
            if let data = try? Data(contentsOf: url) { try data.write(to: target.appendingPathComponent("\(prefix).\(name)")) }
        }
        let old = try fm.contentsOfDirectory(atPath: target.path).filter { !$0.hasSuffix(metadataSuffix) }.sorted().dropLast(40)
        for name in old { try? fm.removeItem(at: target.appendingPathComponent(name)) }
    }

    // MARK: Copie vers le Mac

    /// Copie une histoire dans `folder`. Une histoire ajoutée par l'utilisateur devient un `.plain.pk`, lisible sur toutes les boîtes ;
    /// les autres sont copiées telles quelles et ne pourront être remises que sur cette boîte.
    public func save(_ id: UUID, title: String, details: String = "", thumbnail: Data?, to folder: URL, control: TransferControl,
                     progress: (Int, Int, String) -> Void) throws -> URL {
        lock.lock()
        let entry = try? readIndex().first { $0.id == id }
        lock.unlock()
        let source = self.folder(id, hidden: entry?.hidden ?? false).resolvingSymlinksInPath()
        guard entry != nil, let walk = fm.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else {
            throw MooniiError("Les fichiers de cette histoire manquent sur la boîte.")
        }
        var files: [(name: String, url: URL, size: Int)] = []
        for case let url as URL in walk {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, !url.lastPathComponent.hasPrefix("._") else { continue }
            files.append((url.pathComponents.dropFirst(source.pathComponents.count).joined(separator: "/"), url, values.fileSize ?? 0))
        }
        files.sort { $0.name < $1.name }
        guard !files.isEmpty else { throw MooniiError("Les fichiers de cette histoire manquent sur la boîte.") }
        let personal = isPersonal(source)
        let clean = String(title.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)).joined(separator: "-").prefix(80))
        let short = id.lower.suffix(8)
        let target = folder.appendingPathComponent(personal ? "\(clean).\(short).plain.pk" : "\(serial).\(clean).\(short).zip")
        let partial = folder.appendingPathComponent(".copie-\(UUID().uuidString)")
        let total = files.reduce(0) { $0 + $1.size }
        var done = 0
        do {
            let zip = try ZipWriter(partial)
            for file in files {
                try control.checkpoint()
                progress(done, total, file.name)
                if personal {
                    if ownFiles.contains(file.name) || file.name == "info" || file.name.hasPrefix("img/") { done += file.size; continue }
                    let raw = try Data(contentsOf: file.url)
                    let head = file.name.hasSuffix("ni") || file.name.hasSuffix("nm") ? raw : try plain(raw)
                    let name = file.name.hasPrefix("rf/") ? file.name + ".bmp" : file.name.hasPrefix("sf/") ? file.name + ".mp3"
                        : ["ri", "si", "li"].contains(file.name) ? file.name + ".plain" : file.name
                    try zip.add(name, head)
                } else {
                    try zip.add(id.uuidString + "/" + file.name, Data(contentsOf: file.url))
                }
                done += file.size
            }
            if personal {
                try zip.add("uuid.bin", Data(id.bytes))
                try zip.add("_metadata.json", JSONSerialization.data(withJSONObject: ["uuid": id.lower, "title": title, "description": details], options: [.sortedKeys]))
                if let thumbnail { try zip.add("_thumbnail.png", thumbnail) }
            }
            try zip.finish()
            // Remplace d'un coup une copie précédente du même nom.
            guard rename(partial.path, target.path) == 0 else { throw MooniiError("Impossible d'enregistrer « \(title) » : \(String(cString: strerror(errno))).") }
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
        progress(total, total, "")
        return target
    }

    // MARK: Installation

    /// Copie l'histoire dans un dossier provisoire, puis la met en place d'un coup :
    /// une annulation ou un câble débranché ne laisse jamais d'histoire incomplète dans le menu.
    /// Chaque fichier est relu sur la boîte et comparé à l'original avant la mise en place : `verifying` suit cette étape, en octets.
    public func install(_ story: PreparedStory, replacing: Bool, control: TransferControl, verifying: (Int, Int) -> Void = { _, _ in },
                        progress: (CopyProgress) -> Void) throws {
        try check(story)
        if try !replacing && contains(story.uuid) { throw MooniiError("« \(story.title) » est déjà sur la boîte.") }
        let staging = stagingRoot.appendingPathComponent(story.uuid.lower)
        try? fm.removeItem(at: stagingRoot)
        let margin = 4_000_000
        let free = capacity.free
        guard free > story.totalBytes + margin else {
            throw MooniiError("Il manque \(Format.bytes(story.totalBytes + margin - free)) sur la \(model) pour cette histoire.")
        }
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            var done = 0
            for (index, file) in story.files.enumerated() {
                let target = staging.appendingPathComponent(file.path)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try DeviceWriter.copy(file.source, to: target, control: control) { written in
                    progress(CopyProgress(done: done + written, total: story.totalBytes, fileIndex: index,
                                          fileCount: story.files.count, fileDone: written, fileSize: file.size, label: file.label))
                }
                DeviceWriter.removeSidecar(of: target)
                done += file.size
            }
            try control.checkpoint()
            var checked = 0
            verifying(0, story.totalBytes)
            for file in story.files {
                let target = staging.appendingPathComponent(file.path)
                func same() throws -> Bool {
                    do {
                        return try DeviceReader.same(file.source, target, control: control) { verifying(checked + $0, story.totalBytes) }
                    } catch let fault as DeviceReader.Fault {
                        errno = fault.code
                        throw DeviceWriter.failure(file.label, "relu")
                    }
                }
                if try !same() {
                    // Une deuxième chance : l'erreur vient souvent d'un faux contact passager.
                    try DeviceWriter.copy(file.source, to: target, control: control) { _ in }
                    DeviceWriter.removeSidecar(of: target)
                    guard try same() else {
                        throw MooniiError("La boîte a mal enregistré « \(file.label) », deux fois de suite. L'histoire n'a pas été ajoutée. Testez la connexion depuis la page de la boîte.")
                    }
                }
                checked += file.size
            }
            try activate(story.uuid, from: staging)
        } catch {
            try? fm.removeItem(at: stagingRoot)
            throw error
        }
        try? fm.removeItem(at: stagingRoot)
    }

    private func activate(_ id: UUID, from staging: URL) throws {
        lock.lock(); defer { lock.unlock() }
        var entries = try readIndex()
        let hidden = entries.first { $0.id == id }?.hidden ?? false
        let target = folder(id, hidden: hidden)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = stagingRoot.appendingPathComponent("ancienne")
        let hadOld = fm.fileExists(atPath: target.path)
        if hadOld { try fm.moveItem(at: target, to: old) }
        do {
            try fm.moveItem(at: staging, to: target)
            if !entries.contains(where: { $0.id == id }) { entries.append(IndexEntry(id: id, hidden: false)) }
            try writeIndex(entries)
        } catch {
            try? fm.removeItem(at: target)
            if hadOld { try? fm.moveItem(at: old, to: target) }
            throw error
        }
    }
}

public struct CopyProgress: Sendable {
    public let done, total, fileIndex, fileCount, fileDone, fileSize: Int
    public let label: String
}

/// Écritures sur la boîte sans passer par le cache de macOS, pour que la progression soit réelle.
enum DeviceWriter {
    static func failure(_ what: String, _ action: String = "écrit") -> MooniiError {
        switch errno {
        case ENOSPC: MooniiError("La boîte est pleine.")
        case ENXIO, EIO, ENOENT, ENODEV: MooniiError("La boîte ne répond plus. Vérifiez le câble USB.")
        case EROFS: MooniiError("La boîte est en lecture seule. Éjectez-la puis rebranchez-la.")
        case EACCES, EPERM: MooniiError("\(Machine.system) refuse l'accès à la boîte. Pour l'autoriser, \(Machine.filesSetting).")
        default: MooniiError("\(what) n'a pas pu être \(action) (\(String(cString: strerror(errno)))).")
        }
    }

    private static func open(_ url: URL) throws -> Int32 {
        #if canImport(Darwin)
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        if fd >= 0 { _ = fcntl(fd, F_NOCACHE, 1) }
        #else
        let fd = Glibc.open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        #endif
        guard fd >= 0 else { throw failure(url.lastPathComponent) }
        return fd
    }

    private static func writeAll(_ data: Data, _ fd: Int32, _ name: String) throws {
        try data.withUnsafeBytes { raw in
            var o = 0
            while o < raw.count {
                let n = systemWrite(fd, raw.baseAddress! + o, raw.count - o)
                if n < 0 { if errno == EINTR { continue }; throw failure(name) }
                o += n
            }
        }
    }
    private static func systemWrite(_ fd: Int32, _ p: UnsafeRawPointer, _ n: Int) -> Int {
        #if canImport(Darwin)
        Darwin.write(fd, p, n)
        #else
        Glibc.write(fd, p, n)
        #endif
    }

    static func write(_ data: Data, to url: URL) throws {
        let fd = try open(url)
        defer { close(fd) }
        try writeAll(data, fd, url.lastPathComponent)
        guard fsync(fd) == 0 else { throw failure(url.lastPathComponent) }
        removeSidecar(of: url)
    }

    static func copy(_ source: URL, to url: URL, control: TransferControl, progress: (Int) -> Void) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let fd = try open(url)
        defer { close(fd) }
        var written = 0
        progress(0)
        while true {
            try control.checkpoint()
            guard let chunk = try input.read(upToCount: 65_536), !chunk.isEmpty else { break }
            try writeAll(chunk, fd, url.lastPathComponent)
            written += chunk.count
            progress(written)
        }
        guard fsync(fd) == 0 else { throw failure(url.lastPathComponent) }
    }

    /// Sur un volume FAT, macOS peut créer un fichier « ._nom » : la boîte n'en a pas besoin.
    static func removeSidecar(of url: URL) {
        let sidecar = url.deletingLastPathComponent().appendingPathComponent("._" + url.lastPathComponent)
        unlink(sidecar.path)
    }
}
