import Foundation

/// Lecture d'un `story.json` au format STUdio et production des index `ri`, `si`, `li`, `ni`.
struct StudioStory {
    let title: String
    let description: String
    let uuid: UUID
    let nightMode: Bool
    private(set) var images: [(asset: String, short: String)] = []
    private(set) var sounds: [(asset: String, short: String)] = []
    /// Nom de l'étape qui utilise chaque fichier, pour l'affichage de la progression.
    private(set) var labels: [String: String] = [:]
    /// Nombre d'étapes lues automatiquement (épisodes).
    private(set) var episodeCount = 0

    private let formatVersion: Int
    private let packVersion: Int
    private let stages: [[String: Any]]
    private let actions: [String: (index: Int, count: Int)]
    private let links: [Int]

    init(json: Data) throws {
        let broken = MooniiError("Le fichier story.json de ce pack est incorrect.")
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let stages = root["stageNodes"] as? [[String: Any]], !stages.isEmpty,
              let actionNodes = root["actionNodes"] as? [[String: Any]],
              let first = (stages[0]["uuid"] as? String).flatMap(UUID.init(loose:)) else { throw broken }
        self.stages = stages
        uuid = first
        title = root["title"] as? String ?? "Histoire sans titre"
        description = root["description"] as? String ?? ""
        nightMode = root["nightModeAvailable"] as? Bool ?? false
        formatVersion = Int((root["format"] as? String ?? "v1").dropFirst()) ?? 1
        packVersion = (root["version"] as? NSNumber)?.intValue ?? 1

        func short(_ file: String) -> String {
            let base = (file as NSString).deletingPathExtension
            return String(base.suffix(8)).uppercased()
        }
        var seenImages = Set<String>(), seenSounds = Set<String>()
        for stage in stages {
            let name = stage["name"] as? String ?? ""
            if let image = stage["image"] as? String, !image.isEmpty, seenImages.insert(image).inserted {
                images.append((image, short(image)))
                labels[image] = name
            }
            if let sound = stage["audio"] as? String, !sound.isEmpty, seenSounds.insert(sound).inserted {
                sounds.append((sound, short(sound)))
                labels[sound] = name
            }
        }
        // Les écrans de question se lisent aussi tout seuls, mais sans pause possible.
        let played = stages.compactMap { $0["controlSettings"] as? [String: Any] }.filter { $0["autoplay"] as? Bool == true }
        let pausable = played.filter { $0["pause"] as? Bool == true }.count
        episodeCount = pausable > 0 ? pausable : played.count
        guard Set(images.map(\.short)).count == images.count, Set(sounds.map(\.short)).count == sounds.count else {
            throw MooniiError("Deux fichiers de ce pack auraient le même nom sur la boîte.")
        }

        var stageIndex: [String: Int] = [:]
        for (i, stage) in stages.enumerated() {
            if let id = stage["uuid"] as? String, stageIndex[id] == nil { stageIndex[id] = i }
        }
        var actions: [String: (index: Int, count: Int)] = [:], links: [Int] = []
        for node in actionNodes {
            guard let id = node["id"] as? String, let options = node["options"] as? [String] else { throw broken }
            if actions[id] == nil { actions[id] = (links.count, options.count) }
            links += options.map { stageIndex[$0] ?? -1 }
        }
        self.actions = actions
        self.links = links
        for stage in stages {
            for key in ["okTransition", "homeTransition"] {
                if let t = stage[key] as? [String: Any], !t.isEmpty,
                   actions[t["actionNode"] as? String ?? ""] == nil { throw broken }
            }
        }
    }

    var ri: Data { Data(images.map { "000\\" + $0.short }.joined().utf8) }
    var si: Data { Data(sounds.map { "000\\" + $0.short }.joined().utf8) }

    var li: Data {
        var out = Data()
        for l in links { out.appendLE32(l) }
        while out.count < 8 { out.append(0) }
        return out
    }

    var ni: Data {
        var out = Data()
        out.appendLE16(formatVersion); out.appendLE16(packVersion)
        out.appendLE32(512); out.appendLE32(44)
        out.appendLE32(stages.count); out.appendLE32(images.count); out.appendLE32(sounds.count)
        out.append(1)
        out.append(Data(count: 512 - out.count))
        let imageIndex = Dictionary(uniqueKeysWithValues: images.enumerated().map { ($1.asset, $0) })
        let soundIndex = Dictionary(uniqueKeysWithValues: sounds.enumerated().map { ($1.asset, $0) })
        for stage in stages {
            var node = Data()
            node.appendLE32((stage["image"] as? String).flatMap { imageIndex[$0] } ?? -1)
            node.appendLE32((stage["audio"] as? String).flatMap { soundIndex[$0] } ?? -1)
            for key in ["okTransition", "homeTransition"] {
                if let t = stage[key] as? [String: Any], let a = actions[t["actionNode"] as? String ?? ""] {
                    node.appendLE32(a.index); node.appendLE32(a.count)
                    node.appendLE32((t["optionIndex"] as? NSNumber)?.intValue ?? 0)
                } else {
                    for _ in 0..<3 { node.appendLE32(-1) }
                }
            }
            if let c = stage["controlSettings"] as? [String: Any], !c.isEmpty {
                for key in ["wheel", "ok", "home", "pause", "autoplay"] { node.appendLE16(c[key] as? Bool == true ? 1 : 0) }
                node.appendLE16(0)
            }
            while node.count < 44 { node.append(0xAA) }
            out += node
        }
        return out
    }
}
