import SwiftUI
import MooniiCore
import Observation

enum Destination: Hashable { case box(String), library, file }

/// Mot placé devant les titres, avec un numéro.
enum PrefixChoice: String, Codable, CaseIterable, Identifiable {
    case none = "Aucun", chapter = "Chapitre", story = "Histoire", episode = "Épisode", number = "Numéro seul", custom = "Autre mot…"
    var id: String { rawValue }
}

/// Réglages communs aux deux écrans de création.
@MainActor @Observable
class PackDraft {
    var name = ""
    var cover: Data?
    var menu = MenuDisplay.title
    var voice: String? = Voices.shared.preferred { didSet { Voices.shared.remember(voice) } }
    var destination: Destination?
    /// Dossier de l'audiothèque où ranger le pack. Gardé d'un pack à l'autre, comme la destination.
    var folder: UUID?
    var prefix = PrefixChoice.none
    var customWord = ""
    var restarts = false
    var marks = BlockMarks()
    var pace = SpeechPace.saved { didSet { SpeechPace.saved = pace } }
    /// À la fin d'une histoire, la suivante du même bloc démarre toute seule.
    var chained = false
    /// Annonces personnalisées, par ligne, par bloc (`blockKey`) et pour le pack (`packKey`).
    var announcements: [String: Announcement] = [:]
    static let packKey = "pack"
    static func blockKey(_ title: String) -> String { "bloc:" + title }

    // MARK: Enregistrement et annulation

    struct Common: Codable, Equatable {
        var name: String, cover: Data?, menu: MenuDisplay, prefix: PrefixChoice, customWord: String, restarts: Bool, marks: BlockMarks
        var chained: Bool, announcements: [String: Announcement]
    }
    var common: Common {
        get { Common(name: name, cover: cover, menu: menu, prefix: prefix, customWord: customWord, restarts: restarts, marks: marks,
                     chained: chained, announcements: announcements) }
        set {
            name = newValue.name; cover = newValue.cover; menu = newValue.menu; prefix = newValue.prefix; customWord = newValue.customWord
            restarts = newValue.restarts; marks = newValue.marks; chained = newValue.chained; announcements = newValue.announcements
        }
    }
    /// Contenu de la page, toujours écrit de la même façon pour repérer les changements.
    var snapshot: Data { Data() }
    func apply(_ snapshot: Data) {}
    var file: String { "" }
    private(set) var undoSteps = 0
    @ObservationIgnored private var history: [Data] = []
    @ObservationIgnored private var last: Data?

    static func encode<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)) ?? Data()
    }

    /// Range l'état actuel sur le disque et permet d'y revenir.
    func commit() {
        let now = snapshot
        guard now != last else { return }
        if let last { history = (history + [last]).suffix(30) }
        last = now
        undoSteps = history.count
        write(now)
    }
    private func write(_ data: Data) { try? data.write(to: Storage.drafts.appendingPathComponent(file + ".json"), options: .atomic) }

    func undo() {
        commit()
        guard let previous = history.popLast() else { return }
        apply(previous)
        last = previous
        undoSteps = history.count
        write(previous)
    }

    /// Remet une page gardée avec une création. On peut revenir en arrière.
    func resume(_ page: String) {
        commit()
        apply(Data(page.utf8))
        commit()
    }

    /// Reprend la page laissée à la fermeture de l'app.
    func restore() {
        if let data = try? Data(contentsOf: Storage.drafts.appendingPathComponent(file + ".json")) { apply(data) }
        last = snapshot
    }

    /// Identifiants de toutes les lignes, dans l'ordre affiché, et titres sans préfixe des histoires retenues.
    var order: [String] { [] }
    var kept: [String: String] { [:] }

    var titlePrefix: TitlePrefix {
        switch prefix {
        case .none: TitlePrefix(word: nil)
        case .number: TitlePrefix(word: "", restarts: restarts)
        case .custom: TitlePrefix(word: customWord, restarts: restarts)
        default: TitlePrefix(word: prefix.rawValue, restarts: restarts)
        }
    }

    struct Plan {
        /// Titres définitifs et étiquettes seules (« Chapitre 3 »), par identifiant.
        var titles: [String: String] = [:], labels: [String: String] = [:]
        var blocks: [PackBlock] = []
        /// Nombre d'histoires retenues dans chaque bloc, par marque.
        var counts: [String: Int] = [:]
    }

    /// Numérotation et blocs, en ne comptant que les histoires retenues.
    func plan() -> Plan {
        var plan = Plan(), number = 0
        let kept = kept, rule = titlePrefix
        for section in marks.sections(order) {
            if rule.restarts { number = 0 }
            let ids = section.ids.filter { kept[$0] != nil }
            for id in ids {
                number += 1
                plan.titles[id] = rule.apply(number, to: kept[id] ?? "")
                plan.labels[id] = rule.label(number)
            }
            if !marks.isEmpty {
                if let mark = section.mark { plan.counts[mark] = ids.count }
                if !ids.isEmpty { plan.blocks.append(PackBlock(title: section.title, count: ids.count, announcement: announcement(Self.blockKey(section.title)))) }
            }
        }
        return plan
    }

    func announcement(_ key: String) -> Announcement? { announcements[key].flatMap { $0.isEmpty ? nil : $0 } }

    /// Fichiers du dossier d'édition utilisés par la page.
    var usedFiles: [URL] { announcements.values.compactMap(\.audio) }

    var isEmpty: Bool { name.isEmpty && cover == nil }

    /// Vide la page. La voix, l'affichage et la destination restent, ce sont des habitudes plus que du contenu.
    func clear() {
        name = ""
        cover = nil
        marks.clear()
        prefix = .none
        customWord = ""
        restarts = false
        chained = false
        announcements = [:]
    }

    func groupBlocks(by size: Int) {
        let kept = kept, order = order
        marks.group(by: size, order.filter { kept[$0] != nil }, in: order)
    }

    /// Destination réelle : la dernière choisie si elle est encore là, sinon la première boîte branchée.
    func resolved(_ boxes: [Box]) -> Destination {
        if let destination {
            if case .box(let id) = destination, !boxes.contains(where: { $0.id == id }) {} else { return destination }
        }
        return boxes.first.map { .box($0.id) } ?? .library
    }
}

@MainActor @Observable
final class PodcastDraft: PackDraft {
    enum Order: String, Codable, CaseIterable, Identifiable {
        case date = "Du plus ancien au plus récent"
        case title = "Par titre"
        var id: String { rawValue }
    }
    var link = ""
    var loading = false
    var problem: String?
    private(set) var podcast: Podcast?
    var chosen = Set<String>()
    var sorting = Order.date { didSet { marks.normalise(order) } }
    private(set) var recents: [String: String] = UserDefaults.standard.dictionary(forKey: "podcasts") as? [String: String] ?? [:]

    struct State: Codable, Equatable { var common: Common, link: String, podcast: Podcast?, chosen: [String], sorting: Order }
    var state: State { State(common: common, link: link, podcast: podcast, chosen: chosen.sorted(), sorting: sorting) }
    override var snapshot: Data { Self.encode(state) }
    override var file: String { "podcast" }
    override func apply(_ snapshot: Data) {
        guard let state = try? JSONDecoder().decode(State.self, from: snapshot) else { return }
        podcast = state.podcast
        chosen = Set(state.chosen)
        sorting = state.sorting
        link = state.link
        common = state.common
    }

    var episodes: [PodcastEpisode] {
        guard let podcast else { return [] }
        return sorting == .date ? podcast.episodes : podcast.episodes.sorted {
            Self.sortKey($0.title).localizedStandardCompare(Self.sortKey($1.title)) == .orderedAscending
        }
    }
    override var order: [String] { episodes.map(\.id) }
    override var kept: [String: String] { Dictionary(selection.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a }) }
    var selection: [PodcastEpisode] { episodes.filter { chosen.contains($0.id) } }
    /// Dix minutes par défaut quand le flux ne donne pas la durée.
    var duration: TimeInterval { selection.reduce(0) { $0 + ($1.duration ?? 600) } }

    override var isEmpty: Bool { super.isEmpty && podcast == nil && link.isEmpty }

    /// Les podcasts récents et les épisodes déjà téléchargés sont gardés.
    override func clear() {
        super.clear()
        podcast = nil
        chosen = []
        sorting = .date
        link = ""
        problem = nil
    }

    /// « … première partie » avant « … deuxième partie ».
    private static func sortKey(_ title: String) -> String {
        var key = title.lowercased()
        for (word, digit) in [("première", "1"), ("deuxième", "2"), ("troisième", "3")] {
            key = key.replacingOccurrences(of: word + " partie", with: digit)
        }
        return key
    }

    func load() {
        guard !loading, !link.isEmpty else { return }
        loading = true
        problem = nil
        let text = link
        Task {
            defer { loading = false }
            do {
                let found = try await PodcastFeed.load(text)
                podcast = found
                marks.clear()
                name = String(found.title.prefix(65))
                Follows.shared.refresh(found)
                // Les nouveautés d'un podcast suivi, sinon les derniers épisodes qui ne sont pas encore dans un pack.
                let packed = Follows.shared.packed(found.feed), left = found.episodes.filter { !packed.contains($0.id) }
                if let fresh = Follows.shared.followed(found.feed)?.fresh, !fresh.isEmpty { chosen = Set(fresh) } else {
                    chosen = Set((left.isEmpty ? found.episodes : left).suffix(10).map(\.id))
                }
                recents[found.title] = found.feed.absoluteString
                UserDefaults.standard.set(recents, forKey: "podcasts")
                cover = nil
                if let url = found.coverURL, let (data, _) = try? await URLSession.shared.data(from: url), PlatformImage(data: data) != nil { cover = data }
            } catch { problem = error.localizedDescription }
        }
    }

    func forget(_ title: String) {
        recents[title] = nil
        UserDefaults.standard.set(recents, forKey: "podcasts")
    }
}

@MainActor @Observable
final class FilesDraft: PackDraft {
    var items: [LocalAudio] = []
    /// Titre du pack de l'audiothèque en cours de modification.
    private(set) var editing: String?
    /// Garder les images et annonces d'origine du pack modifié.
    var keepsLooks = true
    private var original = PackExtras()
    private var originalCover: Data?
    private var originalBlocks: [String: PackBlock] = [:]
    /// Fichiers audio disparus depuis la dernière ouverture de l'app.
    private(set) var missing: [String] = []

    struct State: Codable, Equatable {
        var common: Common, items: [LocalAudio], editing: String?, keepsLooks: Bool
        var original: PackExtras, originalCover: Data?, originalBlocks: [String: PackBlock]
    }
    var state: State {
        State(common: common, items: items, editing: editing, keepsLooks: keepsLooks, original: original, originalCover: originalCover,
              originalBlocks: originalBlocks)
    }
    override var snapshot: Data { Self.encode(state) }
    override var file: String { "mp3" }
    override func apply(_ snapshot: Data) {
        guard let state = try? JSONDecoder().decode(State.self, from: snapshot) else { return }
        common = state.common
        items = state.items
        editing = state.editing
        keepsLooks = state.keepsLooks
        original = state.original
        originalCover = state.originalCover
        originalBlocks = state.originalBlocks
    }
    override func restore() {
        super.restore()
        dropMissing()
    }
    override func resume(_ page: String) {
        super.resume(page)
        dropMissing()
        commit()
    }
    /// Retire les histoires dont le fichier audio a été déplacé ou supprimé.
    private func dropMissing() {
        let gone = items.filter { !FileManager.default.fileExists(atPath: $0.url.path) }
        missing = gone.map { $0.title.isEmpty ? $0.url.lastPathComponent : $0.title }
        edit { marks, order in for item in gone { marks.remove(item.id.uuidString, from: &order) } }
    }
    override var usedFiles: [URL] {
        super.usedFiles + items.flatMap(\.files) + original.files
            + originalBlocks.values.flatMap { [$0.look?.image, $0.look?.audio, $0.question?.image, $0.question?.audio] }.compactMap { $0 }
    }

    var hasLooks: Bool {
        original.cover != nil || original.question != nil || !originalBlocks.isEmpty || items.contains { $0.look != nil }
    }
    private func matching(_ look: NodeLook?, _ title: String) -> NodeLook? { keepsLooks && look?.title == title ? look : nil }

    /// Ce qui part à la fabrication. Une étape renommée ou ajoutée n'a pas d'image d'origine : elle est refaite.
    func result() -> (items: [LocalAudio], blocks: [PackBlock], extras: PackExtras) {
        let plan = plan()
        let list = items.map { item -> LocalAudio in
            var item = item
            item.title = plan.titles[item.id.uuidString] ?? item.title
            item.look = matching(item.look, item.title)
            item.announcement = announcement(item.id.uuidString)
            return item
        }
        let blocks = plan.blocks.map { block -> PackBlock in
            guard keepsLooks, let old = originalBlocks[block.title] else { return block }
            return PackBlock(title: block.title, count: block.count, look: old.look, question: old.question, announcement: block.announcement)
        }
        var extras = PackExtras(chained: chained, nightMode: original.nightMode, announcement: announcement(Self.packKey))
        if keepsLooks {
            extras.question = original.question
            extras.cover = matching(original.cover, name.trimmingCharacters(in: .whitespacesAndNewlines))
            if let look = extras.cover, cover != originalCover { extras.cover = NodeLook(title: look.title, image: nil, audio: look.audio) }
        }
        return (list, blocks, extras)
    }
    var duration: TimeInterval { items.reduce(0) { $0 + $1.duration } }
    static let audioTypes = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "caf", "m4b"]

    override var order: [String] { items.map(\.id.uuidString) }
    override var kept: [String: String] { Dictionary(items.map { ($0.id.uuidString, $0.title) }, uniquingKeysWith: { a, _ in a }) }

    private static func audio(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
            .filter { audioTypes.contains($0.pathExtension.lowercased()) }
    }
    private static func isFolder(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    private static func before(_ a: URL, _ b: URL) -> Bool { a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending }

    /// Ajoute des fichiers ou des dossiers. Plusieurs dossiers, ou des sous-dossiers, deviennent des blocs. Renvoie les noms refusés.
    func add(_ urls: [URL]) async -> [String] {
        var groups: [(name: String?, files: [URL])] = [(nil, urls.filter { !Self.isFolder($0) })]
        for folder in urls.filter(Self.isFolder).sorted(by: Self.before) {
            groups.append((folder.lastPathComponent, Self.audio(in: folder)))
            let inside = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            for child in inside.filter(Self.isFolder).sorted(by: Self.before) { groups.append((child.lastPathComponent, Self.audio(in: child))) }
            if name.isEmpty { name = folder.lastPathComponent }
            for picture in ["thumbnail.png", "cover.jpg", "cover.png", "cover.jpeg"] where cover == nil {
                if let data = try? Data(contentsOf: folder.appendingPathComponent(picture)), PlatformImage(data: data) != nil { cover = data }
            }
        }
        let list = groups.filter { !$0.files.isEmpty }.map { (name: $0.name, files: $0.files.sorted(by: Self.before)) }
        let read = await Task.detached { () -> ([(String?, [LocalAudio])], [String]) in
            var good: [(String?, [LocalAudio])] = [], bad: [String] = []
            for group in list {
                var found: [LocalAudio] = []
                for url in group.files {
                    if let seconds = try? SystemMedia.duration(url) {
                        let base = FileName.repaired(url.deletingPathExtension().lastPathComponent)
                        let title = base.replacingOccurrences(of: #"^\d+\s*[-_.]?\s*"#, with: "", options: .regularExpression)
                        found.append(LocalAudio(title: title.isEmpty ? base : title, url: url, duration: seconds))
                    } else { bad.append(url.lastPathComponent) }
                }
                if !found.isEmpty { good.append((group.name, found)) }
            }
            return (good, bad)
        }.value
        let named = read.0.filter { $0.0 != nil }.count
        for (title, files) in read.0 {
            items += files
            if let title, named > 1 || !marks.isEmpty, let first = files.first { marks.start(at: first.id.uuidString, title: title, in: order) }
        }
        return read.1
    }

    override var isEmpty: Bool { super.isEmpty && items.isEmpty }

    /// Retire les fichiers de la page, sans toucher aux originaux sur le Mac.
    override func clear() {
        super.clear()
        items = []
        editing = nil
        missing = []
        keepsLooks = true
        original = PackExtras()
        originalCover = nil
        originalBlocks = [:]
    }

    /// Reprend un pack de l'audiothèque. `durations` suit l'ordre des histoires.
    func open(_ pack: PackContents, durations: [TimeInterval]) {
        clear()
        editing = pack.title
        name = pack.title
        cover = pack.cover
        original = pack.extras
        originalCover = pack.cover
        chained = pack.extras.chained
        if let word = pack.prefix.word {
            prefix = word.isEmpty ? .number : PrefixChoice(rawValue: word) ?? .custom
            customWord = prefix == .custom ? word : ""
            restarts = pack.prefix.restarts
        }
        var index = 0
        for section in pack.sections {
            let files = section.stories.map { story -> LocalAudio in
                defer { index += 1 }
                return LocalAudio(title: story.title, url: story.audio, duration: durations[index], look: story.look)
            }
            items += files
            if let title = section.title, section.look != nil || section.question != nil {
                originalBlocks[title] = PackBlock(title: title, count: 0, look: section.look, question: section.question)
            }
            if let title = section.title, let first = files.first { marks.start(at: first.id.uuidString, title: title.isEmpty ? nil : title, in: order) }
        }
    }

    /// Applique une modification de l'ordre et des blocs aux fichiers.
    func edit(_ change: (inout BlockMarks, inout [String]) -> Void) {
        var ids = order
        change(&marks, &ids)
        let byID = Dictionary(items.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { a, _ in a })
        items = ids.compactMap { byID[$0] }
    }
}
