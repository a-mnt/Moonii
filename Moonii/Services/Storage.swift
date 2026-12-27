import Foundation
import MooniiCore

/// Dossiers de l'application sur le Mac.
enum Storage {
    static let support: URL = make(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Moonii"))
    static let backups: URL = make(support.appendingPathComponent("Sauvegardes"))
    static let covers: URL = make(support.appendingPathComponent("Pochettes"))
    static let packs: URL = make(support.appendingPathComponent("Packs"))
    static let episodes: URL = make(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Moonii/Episodes"))
    /// Histoires extraites d'un pack en cours de modification et annonces enregistrées au micro. Gardées tant qu'un brouillon s'en sert.
    static let editing: URL = make(support.appendingPathComponent("Edition"))
    /// Pages de création et files d'attente, retrouvées au lancement suivant.
    static let drafts: URL = make(support.appendingPathComponent("Brouillons"))
    static let library = support.appendingPathComponent("histoires.json")
    static let catalog = support.appendingPathComponent("catalogue-officiel.json")
    /// Données de Lunii.QT, lues mais jamais modifiées.
    static let luniiQT = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".lunii-qt")

    private static func make(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        (try? Data(contentsOf: drafts.appendingPathComponent(name + ".json"))).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
    static func save<T: Encodable>(_ value: T, _ name: String) {
        if let data = try? JSONEncoder().encode(value) { try? data.write(to: drafts.appendingPathComponent(name + ".json"), options: .atomic) }
    }

    /// Retire les dossiers d'édition dont plus aucun brouillon ni travail en attente n'a besoin.
    static func cleanEditing(keeping used: [URL]) {
        // Emplacement utilisé avant la version 0.2.
        let old = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Moonii/Edition")
        try? FileManager.default.removeItem(at: old)
        let kept = Set(used.map { $0.standardizedFileURL.path })
        for entry in (try? FileManager.default.contentsOfDirectory(at: editing, includingPropertiesForKeys: nil)) ?? [] {
            let path = entry.standardizedFileURL.path
            if !kept.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) { try? FileManager.default.removeItem(at: entry) }
        }
    }

    static func size(_ folder: URL) -> Int {
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let url as URL in walk { total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        return total
    }

    static func episodeFile(_ url: URL) -> URL {
        let ext = url.pathExtension.lowercased()
        let known = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac"]
        return episodes.appendingPathComponent(SHA1.hex(url.absoluteString) + "." + (known.contains(ext) ? ext : "mp3"))
    }

    static func fileName(_ title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)).joined(separator: "-")
        let name = String(cleaned.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return name.isEmpty ? "Pack" : name
    }
}
