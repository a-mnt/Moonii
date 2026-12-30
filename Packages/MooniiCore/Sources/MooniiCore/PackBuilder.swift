import Foundation

public enum MenuDisplay: String, Codable, CaseIterable, Sendable {
    case title, number
}

public struct PackEpisode: Sendable {
    public let title: String
    public let audio: URL
    /// Durée en secondes, pour répartir la progression.
    public let duration: TimeInterval
    public let look: NodeLook?
    public let announcement: Announcement?
    /// Partie du fichier à garder, nil pour tout.
    public let clip: SoundClip?
    public init(title: String, audio: URL, duration: TimeInterval, look: NodeLook? = nil, announcement: Announcement? = nil, clip: SoundClip? = nil) {
        self.clip = clip.flatMap { $0.isEmpty ? nil : $0 }
        self.title = title; self.audio = audio; self.duration = duration; self.look = look; self.announcement = announcement
    }
}

/// Annonce personnalisée d'une étape : un texte à lire à la place du titre, ou un enregistrement.
public struct Announcement: Codable, Equatable, Sendable {
    public var text: String?
    public var audio: URL?
    public init(text: String? = nil, audio: URL? = nil) { self.text = text; self.audio = audio }
    public var isEmpty: Bool { audio == nil && (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Image et annonce d'origine d'une étape, gardées quand on modifie un pack.
public struct NodeLook: Codable, Equatable, Sendable {
    /// Marque ces étapes dans `story.json`, pour les retrouver à la modification suivante.
    static let key = "mooniiOriginal"
    /// Titre auquel elles correspondent : une étape renommée est refaite.
    public let title: String
    public let image: URL?
    public let audio: URL?
    public init(title: String, image: URL?, audio: URL?) { self.title = title; self.image = image; self.audio = audio }
}

/// Réglages d'un pack repris d'un autre, vides pour un pack neuf.
public struct PackExtras: Codable, Equatable, Sendable {
    public var cover: NodeLook?
    /// Écran affiché entre la pochette et le menu (« quelle saison ? »).
    public var question: NodeLook?
    /// À la fin d'une histoire, la suivante du même bloc démarre toute seule.
    public var chained: Bool
    public var nightMode: Bool
    /// Annonce personnalisée du nom du pack.
    public var announcement: Announcement?
    /// Police et couleurs des titres. nil : blanc sur noir, en Arial.
    public var style: PackStyle?
    public init(cover: NodeLook? = nil, question: NodeLook? = nil, chained: Bool = false, nightMode: Bool = false, announcement: Announcement? = nil,
                style: PackStyle? = nil) {
        self.style = style
        self.announcement = announcement
        self.cover = cover; self.question = question; self.chained = chained; self.nightMode = nightMode
    }
}

/// Images et voix d'un pack. Les images sont des PNG de 320 × 240.
public protocol PackMedia: MediaConverting {
    func coverScreen(cover: Data?, title: String, style: TitleStyle) throws -> Data
    func titleScreen(_ text: String, style: TitleStyle) throws -> Data
    func numberScreen(cover: Data?, title: String, label: String, style: TitleStyle) throws -> Data
    func thumbnail(cover: Data?, title: String, style: TitleStyle) throws -> Data
    /// Une histoire, éventuellement coupée.
    func story(from source: URL, clip: SoundClip?, to target: URL, control: TransferControl, progress: (Double) -> Void) throws
    /// Annonce vocale en MP3. Renvoie false si aucune voix n'est disponible.
    func announce(_ text: String, voice: String, to target: URL) throws -> Bool
}

extension PackMedia {
    public func story(from source: URL, clip: SoundClip?, to target: URL, control: TransferControl, progress: (Double) -> Void) throws {
        guard clip == nil else { throw MooniiError("Les coupes ne sont pas prises en charge ici.") }
        try audio(from: source, to: target, control: control, progress: progress)
    }
}

/// Fabrique un pack au format STUdio. Portage de `lunii_pack.py` (lunii-podcast-pack, MIT).
public struct PackBuilder {
    public let title: String
    public let episodes: [PackEpisode]
    /// Niveau de navigation supplémentaire, dans l'ordre des épisodes. Vide : une seule liste.
    public let blocks: [PackBlock]
    public let cover: Data?
    public let menu: MenuDisplay
    /// Nom de la voix macOS, ou nil pour un simple petit son.
    public let voice: String?
    public let extras: PackExtras
    private static let notes = [523.0, 587, 659, 784]

    public init(title: String, episodes: [PackEpisode], blocks: [PackBlock] = [], cover: Data?, menu: MenuDisplay, voice: String?,
                extras: PackExtras = PackExtras()) {
        self.extras = extras; self.blocks = blocks; self.title = title; self.episodes = episodes; self.cover = cover; self.menu = menu; self.voice = voice
    }

    /// L'identifiant de l'histoire dépend du nom : refaire un pack du même nom le met à jour sur la boîte.
    public static func storyID(title: String) -> UUID {
        UUID.v5(namespace: UUID.v5(namespace: .urlNamespace, name: "lunii:" + title), name: "cover")
    }

    public func build(to destination: URL, media: PackMedia, work: URL, control: TransferControl,
                      stage: (JobStage) -> Void, progress: @escaping (Double, String) -> Void) throws {
        guard !episodes.isEmpty else { throw MooniiError("Choisissez au moins un épisode.") }
        guard blocks.isEmpty || (blocks.allSatisfy { $0.count > 0 } && blocks.reduce(0) { $0 + $1.count } == episodes.count) else {
            throw MooniiError("Le découpage en blocs ne correspond pas aux histoires choisies.")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let base = UUID.v5(namespace: .urlNamespace, name: "lunii:" + title)
        func uid(_ key: String) -> String { UUID.v5(namespace: base, name: key).lower }
        func sound(_ key: String) -> URL { work.appendingPathComponent(uid("audio" + key) + ".mp3") }

        stage(.convert)
        try convertAll(media: media, control: control, target: { sound("play\($0)") }, progress: progress)

        stage(.voice)
        // Écrans de question, avec l'étape qui y mène.
        var questions: [String: NodeLook] = [:]
        questions["question"] = extras.question
        for (b, block) in blocks.enumerated() { questions["question\(b)"] = block.question }
        var looks = questions
        looks["cover"] = extras.cover
        for (b, block) in blocks.enumerated() { looks["bloc\(b)"] = block.look }
        for (i, episode) in episodes.enumerated() { looks["\(i)"] = episode.look }

        // Un enregistrement ou un texte choisi passe avant le titre, et avant l'annonce d'origine.
        var custom: [String: Announcement] = [:]
        custom["cover"] = extras.announcement
        for (b, block) in blocks.enumerated() { custom["bloc\(b)"] = block.announcement }
        for (i, episode) in episodes.enumerated() { custom["\(i)"] = episode.announcement }
        custom = custom.filter { !$0.value.isEmpty }

        let announced = [("cover", title, 392.0)] + questions.keys.sorted().map { ($0, title, 392.0) }
            + blocks.enumerated().map { ("bloc\($0)", $1.title, 440.0) }
            + episodes.enumerated().map { ("\($0)", $1.title, Self.notes[$0 % 4]) }
        for (i, item) in announced.enumerated() {
            try control.checkpoint()
            progress(Double(i) / Double(announced.count), item.1)
            var done = false
            if let original = custom[item.0]?.audio ?? (custom[item.0] == nil ? looks[item.0]?.audio : nil) {
                try media.audio(from: original, to: sound(item.0), control: control) { _ in }
                done = true
            } else if let voice { done = (try? media.announce(custom[item.0]?.text ?? item.1, voice: voice, to: sound(item.0))) ?? false }
            if !done { try MP3Encoder.ding(to: sound(item.0), frequency: item.2) }
        }
        progress(1, title)

        let style = extras.style ?? PackStyle()
        var assets: [(String, Data)] = []
        func image(_ key: String, _ drawn: @autoclosure () throws -> Data) throws -> String {
            let original = looks[key]?.image
            let name = uid("image" + key) + "." + (original?.pathExtension ?? "png")
            let data = try original.map { try Data(contentsOf: $0) } ?? drawn()
            assets.append((name, data))
            return name
        }
        func link(_ name: String, _ index: Int = 0) -> [String: Any] { ["actionNode": uid(name), "optionIndex": index] }
        func action(_ name: String, _ targets: [String]) -> [String: Any] { ["id": uid(name), "options": targets.map(uid)] }
        func node(_ key: String, _ name: String, _ image: String?, _ audio: String, ok: [String: Any], home: [String: Any]?,
                  x: Int, y: Int) -> [String: Any] {
            let play = key.hasPrefix("play"), question = key.hasPrefix("question")
            var stage: [String: Any] = ["uuid": uid(key), "name": name, "type": "stage", "squareOne": key == "cover",
                    "position": ["x": x, "y": y], "image": image ?? NSNull(), "audio": audio,
                    "okTransition": ok, "homeTransition": home ?? NSNull(),
                    "controlSettings": ["wheel": key.hasPrefix("select") || key.hasPrefix("bloc"), "ok": !play, "home": home != nil,
                                        "pause": play, "autoplay": play || question]]
            let step = key.hasPrefix("select") ? String(key.dropFirst(6)) : key
            // Marquée aussi quand l'annonce est personnalisée, pour la retrouver en modifiant le pack.
            if looks[step] != nil || custom[step] != nil {
                stage[NodeLook.key] = true
                if image != nil, looks[step]?.image == nil { stage[PackStyle.drawnKey] = true }
            }
            if !play, let colors = style.own[step] { stage[PackStyle.colorsKey] = colors.json }
            return stage
        }

        let count = episodes.count
        func screen(_ key: String, _ text: String, _ rank: Int, _ total: Int) throws -> Data {
            try menu == .title ? media.titleScreen(text, style: style.style(key))
                : media.numberScreen(cover: cover, title: title, label: "\(rank + 1)/\(total)", style: style.style(key))
        }
        // Sans bloc : pochette > épisodes. Avec : pochette > blocs > épisodes du bloc.
        let groups = blocks.isEmpty ? [count] : blocks.map(\.count)
        var actions = [action("start", ["cover"])], stages: [[String: Any]] = []
        if blocks.isEmpty {
            actions.append(action("menu", (0..<count).map { "select\($0)" }))
        } else {
            actions.append(action("blocs", blocks.indices.map { "bloc\($0)" }))
        }
        /// Passe par l'écran de question quand il y en a un.
        func entry(_ list: String, _ key: String, home: [String: Any], x: Int, y: Int) throws -> [String: Any] {
            guard let look = questions[key] else { return link(list) }
            actions.append(action("ask" + key, [key]))
            stages.append(node(key, "Question", look.image == nil ? nil : try image(key, Data()), sound(key).lastPathComponent,
                               ok: link(list), home: home, x: x, y: y))
            return link("ask" + key)
        }
        // La pochette doit rester la première étape du fichier.
        let begin = try entry(blocks.isEmpty ? "menu" : "blocs", "question", home: link("start"), x: 200, y: 0)
        stages.insert(node("cover", title, try image("cover", media.coverScreen(cover: cover, title: title, style: style.style())),
                           sound("cover").lastPathComponent, ok: begin, home: nil, x: 0, y: 0), at: 0)
        var first = 0
        for (b, size) in groups.enumerated() {
            let list = blocks.isEmpty ? "menu" : "menu\(b)"
            if !blocks.isEmpty {
                actions.append(action(list, (first..<first + size).map { "select\($0)" }))
                let open = try entry(list, "question\(b)", home: link("blocs", b), x: first * 400, y: 260)
                stages.append(node("bloc\(b)", blocks[b].title, try image("bloc\(b)", screen("bloc\(b)", blocks[b].title, b, blocks.count)),
                                   sound("bloc\(b)").lastPathComponent, ok: open, home: link("start"), x: first * 400, y: 175))
            }
            for j in 0..<size {
                let i = first + j, episode = episodes[i], last = j == size - 1
                actions.append(action("open\(i)", ["play\(i)"]))
                stages.append(node("select\(i)", episode.title, try image("\(i)", screen("\(i)", episode.title, j, size)), sound("\(i)").lastPathComponent,
                                   ok: link("open\(i)"), home: blocks.isEmpty ? link("start") : link("blocs", b), x: i * 400, y: 350))
                // Après la dernière histoire d'un bloc, la boîte propose le bloc suivant.
                stages.append(node("play\(i)", episode.title, nil, sound("play\(i)").lastPathComponent,
                                   ok: extras.chained && !last ? link("open\(i + 1)") : last && !blocks.isEmpty ? link("blocs", (b + 1) % blocks.count) : link(list, (j + 1) % size),
                                   home: link(list, j), x: i * 400, y: 700))
            }
            first += size
        }
        var story: [String: Any] = ["format": "v1", "version": 1, "title": title,
                                    "description": "\(title) en \(count) épisode\(count > 1 ? "s" : "")",
                                    "nightModeAvailable": extras.nightMode, "stageNodes": stages, "actionNodes": actions]

        if style.font != TitleStyle.arial || style.colors != .plain { story[PackStyle.key] = style.colors.json.merging(["font": style.font]) { a, _ in a } }

        let partial = work.appendingPathComponent("pack.partiel")
        let zip = try ZipWriter(partial)
        try zip.add("story.json", JSONSerialization.data(withJSONObject: story, options: [.prettyPrinted, .sortedKeys]))
        try zip.add("thumbnail.png", media.thumbnail(cover: cover, title: title, style: style.style()))
        for (name, data) in assets { try zip.add("assets/" + name, data) }
        for key in ["cover"] + questions.keys.sorted() + blocks.indices.map({ "bloc\($0)" }) + (0..<count).flatMap({ ["\($0)", "play\($0)"] }) {
            try control.checkpoint()
            try zip.add("assets/" + sound(key).lastPathComponent, Data(contentsOf: sound(key)))
        }
        try zip.finish()
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: partial, to: destination)
    }

    /// Convertit plusieurs épisodes en parallèle.
    private func convertAll(media: PackMedia, control: TransferControl, target: @escaping (Int) -> URL,
                            progress: @escaping (Double, String) -> Void) throws {
        let weights = episodes.map { max(1, $0.duration) }, total = weights.reduce(0, +)
        let lock = NSLock()
        var parts = [Double](repeating: 0, count: episodes.count), next = 0, failure: Error?
        let workers = min(episodes.count, max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)))
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            while true {
                lock.lock()
                let i = next
                next += 1
                let stop = failure != nil || i >= episodes.count
                lock.unlock()
                if stop { return }
                do {
                    try media.story(from: episodes[i].audio, clip: episodes[i].clip, to: target(i), control: control) { fraction in
                        lock.lock()
                        parts[i] = fraction
                        let sum = zip(parts, weights).reduce(0) { $0 + $1.0 * $1.1 } / total
                        progress(sum, episodes[i].title)
                        lock.unlock()
                    }
                } catch {
                    lock.lock()
                    if failure == nil {
                        failure = error is CancellationError ? error
                            : MooniiError("« \(episodes[i].title) » n'a pas pu être converti : \(error.localizedDescription)")
                    }
                    lock.unlock()
                }
            }
        }
        if let failure { throw failure }
    }
}
