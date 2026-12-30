import Foundation

/// Contenu d'un pack STUdio remis sous forme modifiable : pochette, blocs, titres et sons.
public struct PackContents: Sendable {
    public struct Story: Sendable {
        public let title: String
        public let audio: URL
        public let look: NodeLook?
        /// Couleurs propres à ce titre.
        public let colors: TitleColors?
    }
    public struct Section: Sendable {
        /// nil quand le pack n'a pas de blocs.
        public let title: String?
        public let look: NodeLook?
        public let question: NodeLook?
        public let colors: TitleColors?
        public let stories: [Story]
    }

    public let title: String
    /// Le pack porte l'identifiant que Moonii donnerait à ce titre : le refaire le met à jour.
    public let keepsIdentity: Bool
    public let cover: Data?
    /// Préfixe reconnu dans les titres. Il en a été retiré.
    public let prefix: TitlePrefix
    public let sections: [Section]
    public let extras: PackExtras

    /// Lit un pack et extrait ses histoires dans `folder`. Refuse les packs dont une partie serait perdue.
    public static func open(_ url: URL, into folder: URL, media: PackMedia) throws -> PackContents {
        let archive = try ZipReader(url)
        guard let json = archive.names.first(where: { ($0 as NSString).lastPathComponent == "story.json" }),
              let root = try? JSONSerialization.jsonObject(with: archive.read(json)) as? [String: Any],
              let stages = root["stageNodes"] as? [[String: Any]], let first = stages.first,
              let actions = root["actionNodes"] as? [[String: Any]] else {
            throw MooniiError("Seuls les packs au format STUdio peuvent être modifiés.")
        }
        let base = String(json.dropLast("story.json".count))
        let byID = Dictionary(stages.compactMap { s in (s["uuid"] as? String).map { ($0, s) } }, uniquingKeysWith: { a, _ in a })
        let options = Dictionary(actions.compactMap { a in (a["id"] as? String).map { ($0, a["options"] as? [String] ?? []) } }, uniquingKeysWith: { a, _ in a })
        let special = MooniiError("Ce pack a une navigation particulière (choix, embranchements) : le modifier dans Moonii en ferait perdre une partie.")

        let title = root["title"] as? String ?? ""
        let cover = stages.first { $0["squareOne"] as? Bool == true } ?? first
        let own = (cover["uuid"] as? String).flatMap(UUID.init(loose:)) == PackBuilder.storyID(title: title)

        var seen = Set<String>(), opened = Set<String>()
        func action(_ stage: [String: Any]) -> String? { (stage["okTransition"] as? [String: Any])?["actionNode"] as? String }
        func next(_ stage: [String: Any]) throws -> [[String: Any]] {
            guard let id = action(stage), let ids = options[id] else { return [] }
            return try ids.map { id in
                guard let found = byID[id] else { throw special }
                return found
            }
        }
        func control(_ stage: [String: Any], _ key: String) -> Bool { (stage["controlSettings"] as? [String: Any])?[key] as? Bool == true }
        /// Écran « quelle saison ? » : il se lit tout seul, puis ouvre un menu qu'on n'a pas encore vu.
        func isQuestion(_ stage: [String: Any]) -> Bool {
            guard control(stage, "autoplay"), !control(stage, "pause"), let id = action(stage), !opened.contains(id),
                  let after = try? next(stage), let one = after.first else { return false }
            return after.count > 1 || control(one, "wheel")
        }
        func isStory(_ stage: [String: Any]) -> Bool {
            stage["audio"] is String && (control(stage, "pause") || control(stage, "autoplay")) && !isQuestion(stage)
        }
        func mark(_ stage: [String: Any]) throws {
            guard let id = stage["uuid"] as? String, seen.insert(id).inserted else { throw special }
        }
        /// Les titres de Moonii sont repris tels quels, ceux de STUdio perdent « .mp3 item ».
        func name(_ stage: [String: Any]) -> String {
            let name = (stage["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return own ? name : cleaned(name)
        }
        /// Choix proposés après une étape, avec l'écran de question éventuel.
        func menu(_ stage: [String: Any]) throws -> (question: [String: Any]?, list: [[String: Any]]) {
            if let id = action(stage) { opened.insert(id) }
            let after = try next(stage)
            guard after.count == 1, isQuestion(after[0]) else { return (nil, after) }
            try mark(after[0])
            if let id = action(after[0]) { opened.insert(id) }
            return (after[0], try next(after[0]))
        }

        typealias Found = (title: String, stage: [String: Any]?, leaf: [String: Any])
        /// Histoire directement accessible depuis cette étape, ou nil si l'étape ouvre un menu.
        func story(_ stage: [String: Any]) throws -> Found? {
            if isStory(stage) { try mark(stage); return (name(stage), nil, stage) }
            let after = try next(stage)
            guard after.count == 1, isStory(after[0]) else { return nil }
            try mark(stage); try mark(after[0])
            return (name(stage).isEmpty ? name(after[0]) : name(stage), stage, after[0])
        }

        try mark(cover)
        var found: [(title: String?, stage: [String: Any]?, question: [String: Any]?, stories: [Found])] = []
        let start = try menu(cover)
        for stage in start.list {
            if let one = try story(stage) {
                if found.isEmpty || found[found.count - 1].title != nil { found.append((nil, nil, nil, [])) }
                found[found.count - 1].stories.append(one)
            } else {
                try mark(stage)
                let inside = try menu(stage)
                let list = try inside.list.map { inner -> Found in
                    guard let one = try story(inner) else { throw special }
                    return one
                }
                guard !list.isEmpty else { throw special }
                found.append((name(stage), stage, inside.question, list))
            }
        }
        guard !found.isEmpty, seen.count == stages.count else { throw special }

        let blocks = found.contains { $0.title != nil }
        let detected = TitlePrefix.detect(found.map { $0.stories.map(\.title) })
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func extract(_ asset: Any?, _ file: String) throws -> URL? {
            guard let asset = asset as? String else { return nil }
            let ext = (asset as NSString).pathExtension.lowercased(), url = folder.appendingPathComponent(file + "." + (ext.isEmpty ? "mp3" : ext))
            try archive.read(base + "assets/" + asset).write(to: url)
            return url
        }
        /// Image dessinée par Moonii : elle se refait, avec la police et les couleurs du moment.
        func drawn(_ stage: [String: Any]) -> Bool { own && stage[PackStyle.drawnKey] as? Bool == true }
        func colors(_ stage: [String: Any]?) -> TitleColors? { own ? TitleColors(json: stage?[PackStyle.colorsKey]) : nil }
        /// Dans un pack de Moonii, seules les étapes venues d'un autre pack sont à garder : le reste se refait à l'identique.
        func look(_ stage: [String: Any]?, _ title: String, _ file: String) throws -> NodeLook? {
            guard let stage, !own || stage[NodeLook.key] as? Bool == true else { return nil }
            let look = NodeLook(title: title, image: drawn(stage) ? nil : try extract(stage["image"], file + "-image"), audio: try extract(stage["audio"], file + "-annonce"))
            return look.image == nil && look.audio == nil ? nil : look
        }

        var number = 0, sections: [Section] = [], follows = 0, pairs = 0
        for (index, section) in found.enumerated() {
            var stories: [Story] = []
            for (i, one) in section.stories.enumerated() {
                number += 1
                guard let file = try extract(one.leaf["audio"], "\(number)") else { throw special }
                stories.append(Story(title: detected?.titles[index][i] ?? one.title, audio: file, look: try look(one.stage, one.title, "\(number)"), colors: colors(one.stage)))
                if i + 1 < section.stories.count {
                    pairs += 1
                    let after = try next(one.leaf)
                    if after.count == 1, after[0]["uuid"] as? String == section.stories[i + 1].leaf["uuid"] as? String { follows += 1 }
                }
            }
            sections.append(Section(title: blocks ? section.title ?? "" : nil, look: try look(section.stage, section.title ?? "", "bloc\(index)"),
                                    question: try look(section.question, "", "question\(index)"), colors: colors(section.stage), stories: stories))
        }
        let saved = own ? root[PackStyle.key] as? [String: Any] : nil
        let style = PackStyle(font: saved?["font"] as? String ?? TitleStyle.arial, colors: TitleColors(json: saved) ?? .plain)
        let extras = PackExtras(cover: try look(cover, title, "pochette"), question: try look(start.question, "", "question"),
                                chained: follows > 0 && follows == pairs, nightMode: root["nightModeAvailable"] as? Bool == true, style: style)

        var picture: Data?
        let screen = (cover["image"] as? String).flatMap { try? archive.read(base + "assets/" + $0) }
        if archive.names.contains(base + "thumbnail.png") { picture = try archive.read(base + "thumbnail.png") }
        picture = picture ?? screen
        // Sans pochette, Moonii dessine le titre à la place : ce n'est pas une image à reprendre.
        if own, picture == screen, picture == (try? media.titleScreen(title, style: style.style())) { picture = nil }
        return PackContents(title: title, keepsIdentity: own, cover: picture, prefix: detected?.prefix ?? TitlePrefix(), sections: sections, extras: extras)
    }

    /// « 01.mp3 item » devient « 01 ».
    static func cleaned(_ name: String) -> String {
        var name = name
        for rule in [#"(?i) (item|stage node|cover node)$"#, #"(?i)\.(mp3|m4a|ogg|opus|wav|flac|aac|webm)$"#] {
            name = name.replacingOccurrences(of: rule, with: "", options: .regularExpression)
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension TitlePrefix {
    /// Reconnaît « Chapitre 1 : … » ou « 1. … » si tous les titres suivent la même règle, et rend les titres sans préfixe.
    static func detect(_ groups: [[String]]) -> (prefix: TitlePrefix, titles: [[String]])? {
        guard let first = groups.first?.first,
              let match = first.range(of: #"^(.*? )?1(?= : |\. |$)"#, options: .regularExpression) else { return nil }
        let word = first[match].dropLast().trimmingCharacters(in: .whitespaces)
        for restarts in [false, true] {
            let rule = TitlePrefix(word: word, restarts: restarts)
            var number = 0, titles: [[String]] = [], valid = true
            for group in groups {
                if restarts { number = 0 }
                var list: [String] = []
                for title in group {
                    number += 1
                    let label = rule.label(number)!, start = label + (word.isEmpty ? ". " : " : ")
                    if title == label { list.append("") } else if title.hasPrefix(start) { list.append(String(title.dropFirst(start.count))) } else { valid = false }
                }
                titles.append(list)
            }
            if valid { return (rule, titles) }
        }
        return nil
    }
}
