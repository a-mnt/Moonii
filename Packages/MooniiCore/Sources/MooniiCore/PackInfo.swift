import Foundation

/// Un pack qui ne marche que sur certaines boîtes. Les histoires officielles copiées depuis une boîte restent protégées par sa clé.
public struct PackLimit: Equatable, Sendable {
    public let flam: Bool
    /// Numéro de série de la boîte d'origine, si le pack ne marche que sur elle.
    public let serial: String?

    init?(_ kind: PackKind, _ archive: StoryArchive, _ url: URL) {
        let name = url.lastPathComponent
        let origin = name.range(of: #"^[0-9A-Fa-f]{8,16}(?=\.)"#, options: .regularExpression).map { name[$0].uppercased() }
        switch kind {
        case .studio, .luniiPlain, .luniiV2: return nil
        case .flamPlain: flam = true; serial = nil
        case .flamBackup:
            flam = true
            serial = archive.names.contains { ($0 as NSString).lastPathComponent == "bt" } ? nil : origin
        case .luniiFlamBackup: flam = true; serial = origin
        case .luniiV3: flam = false; serial = origin
        }
    }
    public func accepts(serial box: String, isFlam: Bool) -> Bool { isFlam == flam && (serial == nil || serial == box.uppercased()) }
    /// « Sauvegarde, pour votre Flam seulement ».
    public var title: String { serial == nil ? (flam ? "Flam seulement" : "Lunii v3 d'origine seulement") : "Sauvegarde, pour votre \(flam ? "Flam" : "Lunii v3") seulement" }
}

/// Fiche d'un pack rangé sur le Mac, tous formats confondus, lue sans l'extraire.
public struct PackInfo: Identifiable, Sendable {
    public let id: URL
    /// Identifiant de l'histoire une fois sur la boîte.
    public let story: UUID
    public let title: String
    /// Faux quand le pack ne contient pas de titre : `title` vient alors du nom du fichier.
    public let named: Bool
    /// Zéro si le format ne permet pas de le savoir.
    public let episodeCount: Int
    public let bytes: Int
    public let created: Date
    public let thumbnail: Data?
    /// Format que Moonii sait rouvrir (STUdio).
    public let editable: Bool
    /// Boîtes qui acceptent ce pack. nil : toutes.
    public let limit: PackLimit?

    public static func read(_ url: URL) throws -> PackInfo { try inspect(ZipReader(url), url) }

    private static func inspect(_ archive: StoryArchive, _ url: URL) throws -> PackInfo {
        guard let kind = try PackKind.detect(archive) else { throw MooniiError("Moonii ne reconnaît pas ce format de pack.") }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        func info(_ story: UUID, _ title: String?, _ count: Int, _ picture: String?) -> PackInfo {
            let clean = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return PackInfo(id: url, story: story, title: clean.isEmpty ? StoryPreparer.title(of: url) : clean, named: !clean.isEmpty,
                            episodeCount: count, bytes: (attributes[.size] as? NSNumber)?.intValue ?? 0,
                            created: attributes[.modificationDate] as? Date ?? .distantPast,
                            thumbnail: picture.flatMap { archive.names.contains($0) ? try? archive.read($0) : nil }, editable: kind == .studio,
                            limit: PackLimit(kind, archive, url))
        }
        switch kind {
        case .studio:
            let json = archive.names.first { ($0 as NSString).lastPathComponent == "story.json" }!
            let studio = try StudioStory(json: archive.read(json))
            return info(studio.uuid, studio.title, studio.episodeCount, json.dropLast("story.json".count) + "thumbnail.png")
        case .luniiPlain, .flamPlain:
            let (uuid, title, _) = try StoryPreparer.plainIdentity(archive)
            return info(uuid, title, 0, "_thumbnail.png")
        case .luniiV2, .luniiV3, .luniiFlamBackup, .flamBackup:
            return info(try StoryPreparer.folderIdentity(archive).uuid, nil, 0, nil)
        }
    }

    public enum Added: Sendable {
        case new(PackInfo)
        /// Une version de cette histoire est déjà rangée.
        case duplicate(existing: URL)
    }

    /// Range une copie du pack dans `folder`. Un .7z est réécrit en .zip, que Moonii relit sans l'extraire.
    public static func add(_ url: URL, to folder: URL, work: URL, existing: [UUID: URL], replacing: Bool) throws -> Added {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: work) }
        let archive = try StoryPreparer.open(url, work: work)
        let story = try inspect(archive, url).story
        let old = existing[story]
        if let old, !replacing { return .duplicate(existing: old) }

        let partial = folder.appendingPathComponent(".import-\(UUID().uuidString)")
        do {
            if url.pathExtension.lowercased() == "7z" {
                let zip = try ZipWriter(partial)
                for name in archive.names { try zip.add(name, archive.read(name)) }
                try zip.finish()
            } else { try fm.copyItem(at: url, to: partial) }
            try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: partial.path)
            if let old, fm.fileExists(atPath: old.path) { try fm.removeItem(at: old) }
            let stem = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension.lowercased() == "pk" ? "pk" : "zip"
            var target = folder.appendingPathComponent(stem + "." + ext), number = 2
            while fm.fileExists(atPath: target.path) {
                target = folder.appendingPathComponent("\(stem) \(number).\(ext)")
                number += 1
            }
            try fm.moveItem(at: partial, to: target)
            return .new(try read(target))
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
    }
}
