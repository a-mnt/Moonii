import SwiftUI
import MooniiCore

enum StoryOrigin: String, Codable {
    case podcast, files, pack, official, unknown
    var title: String {
        switch self {
        case .podcast: "Podcast"
        case .files: "Mes MP3"
        case .pack: "Pack importé"
        case .official: "Officielle"
        case .unknown: "Inconnue"
        }
    }
}

struct StoryRecord: Codable {
    var title: String
    var origin: StoryOrigin
    var episodes: Int
    var added: Date?
}

/// Titres et pochettes des histoires : celles de Moonii, puis celles déjà connues de Lunii.QT.
@MainActor
final class Library {
    private var records: [String: StoryRecord] = [:]
    private var foreign: [String: StoryRecord] = [:]
    private var images: [UUID: PlatformImage] = [:]
    /// Pochettes des histoires officielles, d'après le catalogue.
    private var pictures: [String: String] = [:]
    /// Noms donnés par l'utilisateur, pour l'affichage sur le Mac.
    private var names: [String: String] = Storage.load([String: String].self, "noms") ?? [:]

    init() {
        if let data = try? Data(contentsOf: Storage.library),
           let saved = try? JSONDecoder().decode([String: StoryRecord].self, from: data) { records = saved }
        reloadCatalogs()
    }

    func reloadCatalogs() {
        foreign = [:]
        pictures = [:]
        func load(_ url: URL, _ origin: StoryOrigin) {
            guard let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            for case let entry as [String: Any] in json.values {
                guard let id = (entry["uuid"] as? String).flatMap(UUID.init(loose:)), let title = Self.title(entry) else { continue }
                foreign[id.lower] = StoryRecord(title: title, origin: origin, episodes: 0, added: nil)
                if origin == .official, let picture = Self.picture(entry) { pictures[id.lower] = picture }
            }
        }
        load(Storage.luniiQT.appendingPathComponent("third-party.db"), .pack)
        load(Storage.luniiQT.appendingPathComponent("official.db"), .official)
        load(Storage.catalog, .official)
    }

    private static func title(_ entry: [String: Any]) -> String? {
        if let locales = entry["localized_infos"] as? [String: [String: Any]] {
            return (locales["fr_FR"] ?? locales.values.first)?["title"] as? String
        }
        return entry["title"] as? String
    }

    private static func picture(_ entry: [String: Any]) -> String? {
        guard let locales = entry["localized_infos"] as? [String: [String: Any]] else { return nil }
        return ((locales["fr_FR"] ?? locales.values.first)?["image"] as? [String: Any])?["image_url"] as? String
    }

    /// Adresse de la pochette d'une histoire officielle qui n'en a pas encore ici.
    func missingCover(_ id: UUID) -> URL? {
        guard let path = pictures[id.lower], !path.isEmpty, cover(id) == nil else { return nil }
        return path.hasPrefix("https://") ? URL(string: path)
            : URL(string: "https://storage.googleapis.com/lunii-data-prod" + (path.hasPrefix("/") ? "" : "/") + path)
    }
    func keepCover(_ data: Data, for id: UUID) {
        try? data.write(to: Storage.covers.appendingPathComponent(id.lower + ".png"), options: .atomic)
        images[id] = nil
    }

    func name(_ id: UUID) -> String? { names[id.lower] }
    func rename(_ id: UUID, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        names[id.lower] = name.isEmpty ? nil : name
        Storage.save(names, "noms")
    }

    func record(_ id: UUID) -> StoryRecord? { records[id.lower] ?? foreign[id.lower] }

    func save(_ id: UUID, _ record: StoryRecord, cover: Data?) {
        records[id.lower] = record
        if let cover { try? cover.write(to: Storage.covers.appendingPathComponent(id.lower + ".png")); images[id] = nil }
        if let data = try? JSONEncoder().encode(records) { try? data.write(to: Storage.library, options: .atomic) }
    }

    func coverData(_ id: UUID) -> Data? {
        [Storage.covers.appendingPathComponent(id.lower + ".png"), Storage.luniiQT.appendingPathComponent("cache/" + id.uuidString)]
            .lazy.compactMap { try? Data(contentsOf: $0) }.first
    }

    func cover(_ id: UUID) -> PlatformImage? {
        if let image = images[id] { return image }
        let places = [Storage.covers.appendingPathComponent(id.lower + ".png"),
                      Storage.luniiQT.appendingPathComponent("cache/" + id.uuidString)]
        for url in places {
            if let data = try? Data(contentsOf: url), let image = Thumb.make(data) { images[id] = image; return image }
        }
        return nil
    }
}

/// Liste publique des histoires officielles, demandée au même service que Lunii.QT.
enum OfficialCatalog {
    static func download() async throws {
        let failure = MooniiError("Le catalogue officiel n'est pas disponible pour le moment.")
        let (tokenData, _) = try await URLSession.shared.data(from: URL(string: "https://server-auth-prod.lunii.com/guest/create")!)
        guard let json = try JSONSerialization.jsonObject(with: tokenData) as? [String: Any],
              let response = json["response"] as? [String: Any], let token = response["token"] as? [String: Any],
              let server = token["server"] as? String else { throw failure }
        var request = URLRequest(url: URL(string: "https://server-data-prod.lunii.com/v2/packs")!)
        request.setValue("luniistore_desktop", forHTTPHeaderField: "Application-Sender")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(server, forHTTPHeaderField: "X-AUTH-TOKEN")
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let packs = root["response"] as? [String: Any], !packs.isEmpty else { throw failure }
        try JSONSerialization.data(withJSONObject: packs).write(to: Storage.catalog, options: .atomic)
    }
}
