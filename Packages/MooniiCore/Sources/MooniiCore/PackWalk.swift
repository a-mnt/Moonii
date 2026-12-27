import Foundation

/// Parcourt un pack STUdio comme le ferait la boîte : molette, OK, Maison, enchaînements.
public final class PackWalk {
    public struct Step: Sendable {
        public let name: String
        /// Rang dans la liste ouverte, à partir de 1.
        public let position, count: Int
        public let image: Data?
        public let sound: Data?
        /// Extension du son, pour l'écrire dans un fichier lisible.
        public let soundType: String
        public let wheel, ok, home, pause, autoplay: Bool
    }

    private let archive: ZipReader
    private let base: String
    private let stages: [String: [String: Any]]
    private let options: [String: [String]]
    private let first: String
    private var list: [String]
    private var index = 0

    public init(_ url: URL) throws {
        archive = try ZipReader(url)
        guard let json = archive.names.first(where: { ($0 as NSString).lastPathComponent == "story.json" }),
              let root = try? JSONSerialization.jsonObject(with: archive.read(json)) as? [String: Any],
              let nodes = root["stageNodes"] as? [[String: Any]], let start = nodes.first(where: { $0["squareOne"] as? Bool == true }) ?? nodes.first,
              let id = start["uuid"] as? String, let actions = root["actionNodes"] as? [[String: Any]] else {
            throw MooniiError("Seuls les packs au format STUdio peuvent être essayés ici.")
        }
        base = String(json.dropLast("story.json".count))
        stages = Dictionary(nodes.compactMap { n in (n["uuid"] as? String).map { ($0, n) } }, uniquingKeysWith: { a, _ in a })
        options = Dictionary(actions.compactMap { a in (a["id"] as? String).map { ($0, a["options"] as? [String] ?? []) } }, uniquingKeysWith: { a, _ in a })
        first = id
        list = [id]
    }

    private var stage: [String: Any] { stages[list[index]] ?? [:] }
    private func control(_ key: String) -> Bool { (stage["controlSettings"] as? [String: Any])?[key] as? Bool == true }

    public var step: Step {
        func asset(_ key: String) -> Data? { (stage[key] as? String).flatMap { try? archive.read(base + "assets/" + $0) } }
        return Step(name: stage["name"] as? String ?? "", position: index + 1, count: list.count, image: asset("image"), sound: asset("audio"),
                    soundType: ((stage["audio"] as? String ?? "") as NSString).pathExtension, wheel: control("wheel"), ok: control("ok"),
                    home: control("home"), pause: control("pause"), autoplay: control("autoplay"))
    }
    /// Retour à la pochette.
    public func restart() { list = [first]; index = 0 }
    public func turn(_ offset: Int) {
        guard control("wheel"), list.count > 1 else { return }
        index = ((index + offset) % list.count + list.count) % list.count
    }
    public func ok() { if control("ok") { follow("okTransition") } }
    public func home() { if control("home") { follow("homeTransition") } }
    /// Fin du son : l'étape s'enchaîne si le pack le prévoit.
    public func finished() { if control("autoplay") { follow("okTransition") } }

    private func follow(_ key: String) {
        guard let link = stage[key] as? [String: Any], let targets = options[link["actionNode"] as? String ?? ""]?.filter({ stages[$0] != nil }),
              !targets.isEmpty else { return restart() }
        let wanted = (link["optionIndex"] as? NSNumber)?.intValue ?? 0
        list = targets
        // Une position négative demande une histoire au hasard.
        index = wanted < 0 ? Int.random(in: 0..<targets.count) : min(wanted, targets.count - 1)
    }
}
