#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import MooniiCore
import Observation
import UniformTypeIdentifiers

enum Route: Hashable { case welcome, box(String), podcast, mp3, creations, transfers, library, settings }

struct StoryRow: Identifiable, Equatable {
    let story: DeviceStory
    var title: String
    var episodes: Int
    var origin: StoryOrigin
    var added: Date?
    var size: Int?
    var id: UUID { story.id }
    /// Les boîtes ne gardent qu'un numéro par histoire : sans catalogue ni souvenir de Moonii, il n'y a pas de titre à montrer.
    static let unknown = "Histoire inconnue"
}

/// Une boîte branchée.
struct Box: Identifiable, Equatable {
    enum Kind: Equatable { case flam, lunii, unreadable(String) }
    let id: String
    let url: URL
    let kind: Kind
    let device: StoryDevice?
    /// macOS refuse la lecture : un réglage suffit à la rétablir.
    var denied = false
    var name: String {
        switch kind {
        case .flam, .lunii: device?.model ?? "Boîte"
        case .unreadable: "Boîte illisible"
        }
    }
    /// Nom du pictogramme, voir `Glyph`.
    var symbol: String { kind == .flam ? "flam" : kind == .lunii ? "lunii" : "questionmark.folder" }
    var target: JobTarget { .box(id, model: name) }
    static func == (a: Box, b: Box) -> Bool { a.id == b.id && a.url == b.url && a.kind == b.kind }
}

struct Notice: Identifiable {
    let id = UUID()
    let title: String
    let text: String
    var action: (label: String, run: () -> Void)?
    /// Autre issue possible, sans danger.
    var other: (label: String, run: () -> Void)?
    /// Bouton qui referme sans rien faire.
    var dismiss = "Annuler"
    /// L'action efface ou remplace quelque chose.
    var destructive = true
}

struct Renaming: Identifiable {
    let id: UUID
    let title: String
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    var route: Route = .welcome
    private(set) var boxes: [Box] = []
    private(set) var rows: [String: [StoryRow]] = [:]
    private(set) var capacity: [String: (free: Int, total: Int)] = [:]
    /// Boîte pour laquelle la fenêtre d'import est ouverte.
    var choosingPack: Box?
    private(set) var packs: [PackInfo] = []
    /// Dossiers de l'audiothèque, et celui qui est ouvert.
    var folders: [PackFolder] = Storage.load([PackFolder].self, AppModel.foldersFile) ?? [] { didSet { if folders != oldValue { Storage.save(folders, Self.foldersFile) } } }
    var openFolder: UUID?
    var namingFolder: FolderNaming?
    private(set) var addingPacks = false
    private(set) var openingPack = false
    /// Téléchargement des titres officiels en cours.
    private(set) var fetchingTitles = false
    @ObservationIgnored private var lastTitles: Date?
    @ObservationIgnored private var packImages: [URL: PlatformImage] = [:]
    var notice: Notice?
    /// Boîte dont on teste la connexion.
    var testing: Box?
    /// Change quand des pochettes arrivent, pour redessiner les listes.
    private(set) var newCovers = 0
    @ObservationIgnored private var fetchingCovers = false
    @ObservationIgnored private var coverFailures = Set<UUID>()
    /// Fichiers ouverts avec Moonii pendant un autre import.
    @ObservationIgnored private var waitingFiles: [URL] = []
    /// Pack ouvert dans le simulateur.
    var trying: PackInfo?
    /// Histoire en cours de renommage.
    var renaming: Renaming?
    var quality = AudioQuality.saved { didSet { AudioQuality.saved = quality } }
    var textScale = TextScale.saved { didSet { TextScale.saved = textScale } }
    /// Fabrication des packs sur le Mac.
    let creations = TransferQueue(.creation)
    /// Copies sur les boîtes.
    let queue = TransferQueue(.transfer)
    let podcast = PodcastDraft()
    let files = FilesDraft()
    @ObservationIgnored let library = Library()
    @ObservationIgnored private var backedUp = Set<String>()
    /// Modifications pas encore écrites, par boîte : l'affichage ne se recharge qu'après la dernière.
    @ObservationIgnored private var pending: [String: Int] = [:]
    @ObservationIgnored private let deviceQueue = DispatchQueue(label: "fr.a-mnt.moonii.boite", qos: .userInitiated)

    private init() {
        #if !canImport(AppKit)
        Storage.followMove()
        #endif
        queue.app = self
        creations.app = self
        loadPacks()
        podcast.restore()
        files.restore()
        creations.restore()
        queue.restore()
        Follows.shared.seed(creations.jobs)
        Storage.cleanEditing(keeping: podcast.usedFiles + files.usedFiles + creations.jobs.flatMap(\.editedFiles))
        if !files.missing.isEmpty {
            notice = Notice(title: "Des fichiers de votre pack en préparation ont disparu",
                            text: "Ils ont été retirés de la page « Depuis mes MP3 » : " + files.missing.prefix(8).joined(separator: ", "))
        }
        #if canImport(AppKit)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            _ = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AppModel.shared.scan() }
            }
        }
        #else
        try? Sound.record(false)
        #endif
    }

    // MARK: Boîtes

    var selectedBox: Box? {
        if case .box(let id) = route { return boxes.first { $0.id == id && $0.device != nil } }
        return nil
    }
    var connected: [Box] { boxes.filter { $0.device != nil } }
    func device(serial: String) -> StoryDevice? { boxes.first { $0.id == serial }?.device }

    /// `retries` : une boîte qui vient d'être branchée met parfois quelques secondes à se laisser lire.
    func scan(manual folder: URL? = nil, retries: Int = 3) {
        deviceQueue.async {
            #if canImport(AppKit)
            let keys: Set<URLResourceKey> = [.volumeIsLocalKey, .volumeIsInternalKey]
            // Uniquement les volumes USB : ni disque interne, ni partage réseau.
            var volumes = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: []) ?? []).filter {
                let v = try? $0.resourceValues(forKeys: keys)
                return v?.volumeIsLocal != false && v?.volumeIsInternal != true
            }
            #else
            if let folder { BoxAccess.shared.add(folder) }
            var volumes = BoxAccess.shared.volumes(keeping: folder)
            #endif
            var chosen: URL?
            if let folder {
                // Un dossier choisi à l'intérieur de la boîte désigne la boîte elle-même.
                let root = (try? folder.resourceValues(forKeys: [.volumeURLKey]))?.volume
                chosen = [folder, root].compactMap { $0 }.first { [.flam, .lunii].contains(BoxProbe.look(at: $0)) } ?? folder
                volumes.removeAll { $0.standardizedFileURL.path == chosen?.standardizedFileURL.path }
                if let chosen { volumes.insert(chosen, at: 0) }
            }
            let chosenPath = chosen?.path
            var found: [Box] = []
            var unread = false
            var refusal = chosenPath == "/" ? "C'est le disque \(Machine.of). Choisissez celui de la boîte, souvent nommé LUNII ou FLAM." : nil
            for volume in volumes where volume.path != "/" {
                let probe = BoxProbe.look(at: volume)
                if let text = probe.explanation(volume: volume.lastPathComponent) {
                    if case .other = probe {} else if BoxProbe.looksLikeBox(volume) { unread = true }
                    if volume == chosen { refusal = text }
                    if BoxProbe.looksLikeBox(volume) {
                        found.append(Box(id: volume.path, url: volume, kind: .unreadable(text), device: nil, denied: probe == .denied))
                    }
                    continue
                }
                do {
                    let flam = probe == .flam
                    let device: StoryDevice = flam ? try FlamDevice(root: volume) : try LuniiDevice(root: volume, backups: [Storage.luniiQT])
                    if !found.contains(where: { $0.id == device.serial }) {
                        found.append(Box(id: device.serial, url: volume, kind: flam ? .flam : .lunii, device: device))
                    }
                } catch { found.append(Box(id: volume.path, url: volume, kind: .unreadable(error.localizedDescription), device: nil)) }
            }
            let boxes = found, again = unread && retries > 0, reason = refusal
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.apply(boxes, chosen: chosenPath, refusal: reason)
                    guard again else { return }
                    Task { try? await Task.sleep(for: .seconds(3)); self.scan(retries: retries - 1) }
                }
            }
        }
    }

    #if !canImport(AppKit)
    /// iPadOS ne prévient pas d'un branchement : Moonii regarde de temps en temps si les boîtes ont changé.
    func watchBoxes() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, queue.running == nil, UIApplication.shared.applicationState == .active else { continue }
            let shown = Set(boxes.map(\.url.path))
            deviceQueue.async {
                guard Set(BoxAccess.shared.volumes().map(\.path)) != shown else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { self.scan() } }
            }
        }
    }
    #endif

    private func apply(_ found: [Box], chosen: String?, refusal: String?) {
        #if canImport(AppKit)
        // Un dossier choisi à la main reste affiché tant qu'il existe.
        let kept = boxes.filter { old in old.device != nil && !found.contains { $0.id == old.id } && !old.url.path.hasPrefix("/Volumes/")
            && FileManager.default.fileExists(atPath: old.url.path) }
        #else
        let kept: [Box] = [] // `BoxAccess` rend déjà toutes les boîtes joignables
        #endif
        let all = found + kept
        let arrived = all.first { new in !boxes.contains { $0.id == new.id } }
        boxes = all
        for box in all where !backedUp.contains(box.id) { backedUp.insert(box.id); backup(box) }
        backedUp.formIntersection(all.map(\.id))
        if let picked = found.first(where: { $0.url.path == chosen }) { route = .box(picked.id) }
        else if let arrived, route == .welcome { route = .box(arrived.id) }
        if case .box(let id) = route, !all.contains(where: { $0.id == id }) {
            route = all.first.map { .box($0.id) } ?? .welcome
        }
        if let refusal, !found.contains(where: { $0.url.path == chosen }) {
            notice = Notice(title: "Moonii ne reconnaît pas de boîte ici", text: refusal)
        }
        reloadStories()
    }

    private func backup(_ box: Box) {
        guard let device = box.device else { return }
        deviceQueue.async { try? device.backupIndex(to: Storage.backups) }
    }

    func reloadStories() {
        for box in boxes {
            guard let device = box.device else { continue }
            deviceQueue.async {
                let result = Result { try device.stories() }
                let space = device.capacity
                DispatchQueue.main.async { MainActor.assumeIsolated { self.show(result, space, box) } }
            }
        }
    }

    private func show(_ result: Result<[DeviceStory], Error>, _ space: (free: Int, total: Int), _ box: Box) {
        guard pending[box.id, default: 0] == 0 else { return } // une nouvelle lecture suivra
        capacity[box.id] = space
        switch result {
        case .failure(let error):
            rows[box.id] = []
            notice = Notice(title: "Histoires illisibles", text: error.localizedDescription)
        case .success(let stories):
            let known = Dictionary((rows[box.id] ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            rows[box.id] = stories.map { story in
                let record = library.record(story.id)
                let sameCopy = known[story.id].map { $0.added == record?.added } ?? false
                return StoryRow(story: story, title: library.name(story.id) ?? record?.title ?? story.infoTitle
                                    ?? packs.first { $0.story == story.id && $0.named }?.title ?? StoryRow.unknown,
                                episodes: record?.episodes ?? 0, origin: record?.origin ?? .unknown,
                                added: record?.added, size: sameCopy ? known[story.id]?.size : nil)
            }
            measure(box)
            fetchCovers()
            if rows[box.id]?.contains(where: { $0.title == StoryRow.unknown }) == true { fetchTitles() }
        }
    }

    /// Calcule les tailles une par une, en laissant la boîte libre pour le reste.
    private func measure(_ box: Box) {
        guard let device = box.device, queue.running == nil, let next = rows[box.id]?.first(where: { $0.size == nil }) else { return }
        deviceQueue.async {
            let size = device.storySize(next.story)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let i = self.rows[box.id]?.firstIndex(where: { $0.id == next.id }) else { return }
                    self.rows[box.id]?[i].size = size
                    self.measure(box)
                }
            }
        }
    }

    // MARK: Gestion des histoires

    private func change(_ box: Box, _ work: @escaping (StoryDevice) throws -> Void) {
        guard let device = box.device else { return }
        pending[box.id, default: 0] += 1
        deviceQueue.async {
            let result = Result { try work(device) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.pending[box.id, default: 1] -= 1
                    if case .failure(let error) = result {
                        self.notice = Notice(title: "La boîte n'a pas pu être modifiée", text: error.localizedDescription)
                    }
                    self.reloadStories()
                }
            }
        }
    }

    func reorder(_ box: Box, _ order: [StoryRow]) {
        rows[box.id] = order
        let ids = order.map(\.id)
        change(box) { try $0.reorder(ids) }
    }

    func shift(_ box: Box, _ ids: Set<UUID>, by offset: Int) {
        guard var list = rows[box.id] else { return }
        let indices = list.indices.filter { ids.contains(list[$0].id) }
        for i in offset < 0 ? indices : indices.reversed() {
            let j = i + offset
            if list.indices.contains(j), !ids.contains(list[j].id) { list.swapAt(i, j) }
        }
        reorder(box, list)
    }

    func setHidden(_ box: Box, _ ids: Set<UUID>, _ hidden: Bool) { change(box) { for id in ids { try $0.setHidden(id, hidden) } } }
    func setNightMode(_ box: Box, _ ids: Set<UUID>, _ on: Bool) { change(box) { for id in ids { try $0.setNightMode(id, on) } } }

    func confirmRemoval(_ box: Box, _ ids: Set<UUID>) {
        let chosen = (rows[box.id] ?? []).filter { ids.contains($0.id) }
        guard let first = chosen.first else { return }
        let lost = chosen.filter { row in !packs.contains { $0.story == row.id } }
        let text = lost.isEmpty ? (chosen.count == 1 ? "Une copie est dans l'audiothèque : vous pourrez la remettre." : "Elles sont toutes dans l'audiothèque : vous pourrez les remettre.")
            : chosen.count == 1 ? "Elle n'est pas dans l'audiothèque : la suppression sera définitive."
            : "\(lost.count) sur \(chosen.count) ne sont pas dans l'audiothèque : leur suppression sera définitive."
        notice = Notice(title: chosen.count == 1 ? "Supprimer « \(first.title) » ?" : "Supprimer \(chosen.count) histoires ?", text: text,
                        action: ("Supprimer", { self.change(box) { for id in ids { try $0.remove(id) } } }),
                        other: lost.isEmpty ? nil : ("Copier d'abord " + Machine.on, { self.saveToMac(box, Set(lost.map(\.id))) }))
    }

    /// Copie des histoires de la boîte dans l'audiothèque.
    func saveToMac(_ box: Box, _ ids: Set<UUID>) {
        let chosen = (rows[box.id] ?? []).filter { ids.contains($0.id) && $0.story.exists }
        func start(_ rows: [StoryRow]) {
            for row in rows {
                queue.add(TransferJob(title: row.title, source: .story(box.id, row.id), target: .library, cover: library.coverData(row.id),
                                      expectedBytes: row.size ?? 50_000_000))
            }
            route = .transfers
        }
        let missing = chosen.filter { row in !packs.contains { $0.story == row.id } }
        guard missing.isEmpty, let first = chosen.first else { return start(missing) }
        notice = Notice(title: chosen.count == 1 ? "« \(first.title) » est déjà dans l'audiothèque" : "Ces histoires sont déjà dans l'audiothèque",
                        text: "Vous pouvez faire une deuxième copie à côté de la première.", action: ("Copier quand même", { start(chosen) }))
    }

    // MARK: Sauvegarde et test de la boîte

    private func backupName(_ serial: String, _ model: String) -> String { "Sauvegarde \(model) \(serial.suffix(4))" }

    /// Copie dans l'audiothèque toutes les histoires qui n'y sont pas encore, avec l'ordre et l'identité de la boîte.
    func backupBox(_ box: Box) {
        guard let device = box.device else { return }
        deviceQueue.async { try? device.backupIndex(to: Storage.backups) }
        let present = (rows[box.id] ?? []).filter(\.story.exists), stored = Set(packs.map(\.story))
        let missing = present.filter { !stored.contains($0.id) }
        guard !missing.isEmpty else {
            notice = Notice(title: present.isEmpty ? "Aucune histoire à sauvegarder" : "Tout est déjà sauvegardé",
                            text: present.isEmpty ? "Cette boîte est vide." : "Les \(present.count) histoires de la boîte sont dans l'audiothèque. L'ordre et l'identité de la boîte viennent d'être enregistrés.")
            return
        }
        let bytes = missing.reduce(0) { $0 + ($1.size ?? 80_000_000) }
        if let free = Storage.freeSpace, free < bytes + 500_000_000 {
            notice = Notice(title: "Pas assez de place \(Machine.on)", text: "La sauvegarde demande environ \(Format.bytes(bytes)). Il reste \(Format.bytes(free)).")
            return
        }
        let already = present.count - missing.count
        notice = Notice(title: "Sauvegarder \(box.name) ?",
                        text: "\(missing.count == 1 ? "Une histoire sera copiée" : "\(missing.count) histoires seront copiées") \(Machine.on), environ \(Format.bytes(bytes)), dans le dossier « \(backupName(box.id, box.kind == .flam ? "Flam" : "Lunii")) » de l'audiothèque."
                            + (already > 0 ? " Les \(already) autres y sont déjà." : "") + " Les histoires officielles ne pourront être remises que sur cette boîte.",
                        action: ("Sauvegarder", {
                            self.queue.add(TransferJob(title: "Sauvegarde de \(box.name)", source: .box(box.id, missing.map { SavedStory(id: $0.id, title: $0.title) }),
                                                       target: .library, expectedBytes: bytes))
                            self.route = .transfers
                        }), destructive: false)
    }

    /// Ce qu'une sauvegarde peut passer, et les pochettes à joindre.
    func stored(_ job: TransferJob) -> (ids: Set<UUID>, covers: [UUID: Data]) {
        guard case .box(_, let stories) = job.source else { return ([], [:]) }
        return (Set(packs.map(\.story)), Dictionary(stories.compactMap { story in library.coverData(story.id).map { (story.id, $0) } }, uniquingKeysWith: { a, _ in a }))
    }

    func fileBackup(_ files: [URL], serial: String, isFlam: Bool) {
        guard !files.isEmpty else { return }
        let name = backupName(serial, isFlam ? "Flam" : "Lunii")
        let folder: UUID
        if let old = folders.first(where: { $0.name.hasPrefix("Sauvegarde ") && $0.name.hasSuffix(" " + serial.suffix(4)) }) { folder = old.id } else {
            let new = PackFolder(name: name)
            folders.append(new)
            folder = new.id
        }
        move(files.map(\.lastPathComponent), to: folder)
    }

    func startTest(_ box: Box) {
        guard queue.running == nil else {
            notice = Notice(title: "Un transfert est en cours", text: "Attendez la fin pour tester la connexion.")
            return
        }
        testing = box
    }
    func test(_ box: Box, control: TransferControl, progress: TestProgress, done: @escaping @MainActor (Result<BoxTest.Report, Error>) -> Void) {
        deviceQueue.async {
            let result = Result { try BoxTest.run(box.url, control: control) { progress.set($0, $1) } }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(result) } }
        }
    }

    /// Titre et pochette à ranger avec une histoire copiée vers le Mac.
    func known(_ job: TransferJob) -> (title: String, cover: Data?) { (job.title, job.cover) }

    func rename(_ id: UUID, _ name: String) {
        library.rename(id, name)
        packImages = [:]
        packs = packs // redessine l'audiothèque
        reloadStories()
    }

    /// Place encore libre une fois les copies déjà prévues terminées.
    func room(on serial: String) -> Int? {
        guard let free = capacity[serial]?.free else { return nil }
        let planned = queue.jobs.filter { $0.state == .waiting || $0.state == .running }.reduce(0) { sum, job in
            if case .box(serial, _) = job.target { return sum + job.expectedBytes }
            return sum
        }
        return free - planned - 4_000_000
    }

    func eject(_ box: Box) {
        guard queue.running == nil else {
            notice = Notice(title: "Un transfert est en cours", text: "Attendez la fin ou annulez-le avant d'éjecter la boîte.")
            return
        }
        #if canImport(AppKit)
        deviceQueue.async {
            let result = Result { try NSWorkspace.shared.unmountAndEjectDevice(at: box.url) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if case .failure(let error) = result { self.notice = Notice(title: "Éjection impossible", text: error.localizedDescription) }
                    self.scan()
                }
            }
        }
        #else
        // iPadOS n'offre pas l'éjection aux apps : on s'assure que tout est écrit, en passant après les modifications en attente.
        deviceQueue.async {
            sync()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.notice = Notice(title: "Vous pouvez débrancher la boîte", text: "Tout est enregistré. Retirez simplement le câble.")
                }
            }
        }
        #endif
    }

    // MARK: Audiothèque

    func loadPacks() {
        let known = Dictionary(packs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), ready = Pictures(images: packImages)
        DispatchQueue.global(qos: .userInitiated).async {
            let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
            let files = (try? FileManager.default.contentsOfDirectory(at: Storage.packs, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
            let found = files.filter { ["zip", "pk"].contains($0.pathExtension.lowercased()) }.compactMap { url -> PackInfo? in
                // Un pack inchangé n'est pas relu.
                if let old = known[url], let now = try? url.resourceValues(forKeys: Set(keys)),
                   now.fileSize == old.bytes, now.contentModificationDate == old.created { return old }
                return try? PackInfo.read(url)
            }.sorted { $0.created > $1.created }
            // Pochettes réduites ici, hors du fil de l'interface. Celles d'un pack inchangé sont reprises.
            var made = Pictures()
            for pack in found {
                if let old = known[pack.id], old.created == pack.created, old.bytes == pack.bytes, let image = ready.images[pack.id] { made.images[pack.id] = image } else {
                    made.images[pack.id] = pack.thumbnail.flatMap(Thumb.make)
                }
            }
            let pictures = made
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.packImages = pictures.images
                    self.packs = found
                    self.fetchCovers()
                    // Un pack rangé ici peut donner son nom à une histoire de la boîte.
                    if self.rows.values.contains(where: { $0.contains { $0.title == StoryRow.unknown } }) { self.reloadStories() }
                }
            }
        }
    }

    func title(_ pack: PackInfo) -> String { library.name(pack.story) ?? (pack.named ? pack.title : library.record(pack.story)?.title ?? pack.title) }

    func cover(_ pack: PackInfo) -> PlatformImage? {
        _ = newCovers
        if let image = packImages[pack.id] { return image }
        let image = pack.thumbnail.flatMap(Thumb.make) ?? library.cover(pack.story)
        packImages[pack.id] = image
        return image
    }

    func origin(_ pack: PackInfo) -> StoryOrigin {
        if let known = library.record(pack.story)?.origin, [.podcast, .files, .official].contains(known) { return known }
        return .pack
    }

    func cover(story id: UUID) -> PlatformImage? {
        _ = newCovers
        return library.cover(id)
    }

    /// Va chercher les pochettes officielles qui manquent à l'écran, quelques-unes à la fois.
    private func fetchCovers() {
        guard !fetchingCovers else { return }
        let shown = rows.values.flatMap { $0.map(\.id) } + packs.filter { $0.thumbnail == nil }.map(\.story)
        let wanted = Set(shown).subtracting(coverFailures).compactMap { id in library.missingCover(id).map { (id, $0) } }
        guard !wanted.isEmpty else { return }
        fetchingCovers = true
        Task {
            for start in stride(from: 0, to: wanted.count, by: 4) {
                await withTaskGroup(of: (UUID, Data?).self) { group in
                    for (id, url) in wanted[start..<min(start + 4, wanted.count)] {
                        group.addTask {
                            guard let (data, response) = try? await URLSession.shared.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200,
                                  Thumb.make(data) != nil else { return (id, nil) }
                            return (id, data)
                        }
                    }
                    for await (id, data) in group {
                        if let data { library.keepCover(data, for: id) } else { coverFailures.insert(id) }
                    }
                }
                newCovers += 1
            }
            fetchingCovers = false
        }
    }

    /// Le pack accepte cette boîte. Une histoire protégée ne marche que sur celle d'où elle vient.
    func accepts(_ pack: PackInfo, _ box: Box) -> Bool { pack.limit?.accepts(serial: box.id, isFlam: box.kind == .flam) ?? true }
    func hosts(_ pack: PackInfo) -> [Box] { connected.filter { accepts(pack, $0) } }

    /// Fichiers ouverts avec Moonii depuis le Finder, Fichiers ou AirDrop.
    func openFiles(_ urls: [URL]) {
        route = .library
        guard !addingPacks else { waitingFiles += urls; return }
        addPacks(urls)
    }

    /// Range des packs dans l'audiothèque. `box` : les copie aussi sur cette boîte.
    func addPacks(_ urls: [URL], replacing: Bool = false, copyingTo box: Box? = nil) {
        guard !urls.isEmpty, !addingPacks else { return }
        let files = urls.filter { StoryPreparer.extensions.contains($0.pathExtension.lowercased()) }
        guard !files.isEmpty else {
            notice = Notice(title: "Format non reconnu", text: "Moonii importe les packs \(Machine.packFormats).")
            return
        }
        addingPacks = true
        let busy = Set(queue.jobs.filter { $0.state == .running || $0.state == .waiting }.compactMap(\.packFile))
        DispatchQueue.global(qos: .userInitiated).async {
            // Relu sur le disque : la liste affichée peut être en retard.
            let stored = (try? FileManager.default.contentsOfDirectory(at: Storage.packs, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            var index = Dictionary(stored.compactMap { try? PackInfo.read($0) }.map { ($0.story, $0.id) }, uniquingKeysWith: { a, _ in a })
            var ready: [URL] = [], twice: [URL] = [], problems: [String] = []
            for url in files {
                do {
                    let work = FileManager.default.temporaryDirectory.appendingPathComponent("Moonii-import-" + UUID().uuidString)
                    let free = index.filter { !busy.contains($0.value) || !replacing }
                    switch try PackInfo.add(url, to: Storage.packs, work: work, existing: free, replacing: replacing) {
                    case .new(let pack):
                        index[pack.story] = pack.id
                        ready.append(pack.id)
                    case .duplicate:
                        twice.append(url)
                        ready.append(url)
                    }
                } catch { problems.append("\(url.lastPathComponent) : \(error.localizedDescription)") }
            }
            let result = (ready, twice, problems)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.added(result.0, duplicates: result.1, problems: result.2, box) } }
        }
    }

    private func added(_ files: [URL], duplicates: [URL], problems: [String], _ box: Box?) {
        addingPacks = false
        // Importés depuis un dossier ouvert, ils y sont rangés.
        if box == nil, route == .library, let openFolder {
            let home = Storage.packs.standardizedFileURL.path
            move(files.filter { $0.deletingLastPathComponent().standardizedFileURL.path == home }.map(\.lastPathComponent), to: openFolder)
        }
        loadPacks()
        if let box {
            for url in files {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                queue.add(TransferJob(title: StoryPreparer.displayTitle(url), source: .pack(url), target: box.target, expectedBytes: size))
            }
            if !files.isEmpty { route = .transfers }
        }
        defer {
            let next = waitingFiles
            waitingFiles = []
            if !next.isEmpty { addPacks(next) }
        }
        if !problems.isEmpty {
            notice = Notice(title: problems.count == 1 ? "Un pack n'a pas pu être importé" : "\(problems.count) packs n'ont pas pu être importés",
                            text: problems.prefix(6).joined(separator: "\n"))
        } else if box == nil, let first = duplicates.first {
            notice = Notice(title: duplicates.count == 1 ? "« \(StoryPreparer.displayTitle(first)) » est déjà dans l'audiothèque"
                                : "\(duplicates.count) packs sont déjà dans l'audiothèque",
                            text: "Voulez-vous les remplacer par les fichiers que vous venez de choisir ?",
                            action: ("Remplacer", { self.addPacks(duplicates, replacing: true) }))
        }
    }

    func isOnBox(_ story: UUID, _ box: Box) -> Bool { rows[box.id]?.contains { $0.id == story } == true }

    /// Copie depuis l'audiothèque, avec confirmation si des histoires de la boîte vont être remplacées.
    func send(_ packs: [PackInfo], to box: Box) {
        let refused = packs.filter { !accepts($0, box) }
        if let first = refused.first {
            let rest = packs.filter { accepts($0, box) }
            notice = Notice(title: refused.count == 1 ? "« \(title(first)) » ne va pas sur cette boîte" : "\(refused.count) packs ne vont pas sur cette boîte",
                            text: "Ces histoires sont protégées ou faites pour un autre modèle : elles ne marchent que sur leur boîte d'origine.",
                            action: rest.isEmpty ? nil : ("Copier les autres", { self.send(rest, to: box) }), destructive: false)
            return
        }
        let present = packs.filter { isOnBox($0.story, box) }
        guard let first = present.first else { return transfer(packs, to: box) }
        notice = Notice(title: present.count == 1 ? "« \(title(first)) » est déjà sur la boîte" : "\(present.count) histoires sont déjà sur la boîte",
                        text: "La version de l'audiothèque remplacera celle de la boîte.",
                        action: ("Remplacer", { self.transfer(packs, to: box) }))
    }

    /// Ceux qui sont déjà sur la boîte y sont remplacés : l'écran d'appel l'a annoncé.
    func transfer(_ packs: [PackInfo], to box: Box) {
        for pack in packs {
            queue.add(TransferJob(title: title(pack), source: .pack(pack.id), target: box.target, cover: pack.thumbnail,
                                  expectedBytes: pack.bytes, replacing: isOnBox(pack.story, box)))
        }
        route = .transfers
    }

    /// Rouvre un pack dans la page « Depuis mes MP3 », après confirmation si quelque chose serait perdu.
    /// Cherche les épisodes parus depuis la création du pack, et l'ouvre avec eux.
    func update(_ pack: PackInfo) {
        guard !openingPack, let source = Follows.shared.source(pack.story) else { return }
        openingPack = true
        Task {
            do {
                let podcast = try await PodcastFeed.load(source.feed.absoluteString)
                openingPack = false
                let fresh = source.fresh(in: podcast.episodes)
                guard !fresh.isEmpty else {
                    notice = Notice(title: "« \(title(pack)) » est à jour", text: "Aucun épisode n'est paru après le dernier de ce pack.")
                    return
                }
                edit(pack, adding: fresh, from: source)
            } catch {
                openingPack = false
                notice = Notice(title: "Les nouveaux épisodes n'ont pas pu être cherchés", text: error.localizedDescription)
            }
        }
    }

    func edit(_ pack: PackInfo, adding episodes: [PodcastEpisode] = [], from source: PackSource? = nil) {
        guard !openingPack else { return }
        openingPack = true
        let folder = Storage.editing.appendingPathComponent(UUID().uuidString)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () -> (PackContents, [TimeInterval]) in
                let contents = try PackContents.open(pack.id, into: folder, media: SystemMedia())
                return (contents, try contents.sections.flatMap(\.stories).map { try SystemMedia.duration($0.audio) })
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.opened(pack, result, episodes, source) } }
        }
    }

    private func opened(_ pack: PackInfo, _ result: Result<(PackContents, [TimeInterval]), Error>, _ episodes: [PodcastEpisode], _ source: PackSource?) {
        openingPack = false
        switch result {
        case .failure(let error):
            notice = Notice(title: "« \(title(pack)) » ne peut pas être modifié", text: error.localizedDescription)
        case .success(let (contents, durations)):
            func show() {
                files.open(contents, durations: durations)
                if let source { files.append(episodes, from: source) }
                route = .mp3
                guard !episodes.isEmpty else { return }
                notice = Notice(title: episodes.count == 1 ? "Un nouvel épisode est ajouté" : "\(episodes.count) nouveaux épisodes sont ajoutés",
                                text: "Ils sont à la fin de la liste. Retirez ceux que vous ne voulez pas, puis créez le pack : il remplacera l'ancien. Les histoires déjà prêtes sont reprises telles quelles.")
            }
            var warnings: [String] = []
            if !files.isEmpty { warnings.append("Le contenu actuel de la page « Depuis mes MP3 » sera remplacé.") }
            if !contents.keepsIdentity {
                warnings.append("Ce pack ne vient pas de Moonii : le résultat sera un nouveau pack, à côté de l'original.")
            }
            if warnings.isEmpty { show() } else {
                notice = Notice(title: "Modifier « \(title(pack)) » ?", text: warnings.joined(separator: "\n\n"), action: ("Modifier", { show() }))
            }
        }
    }

    func confirmTrash(_ packs: [PackInfo]) {
        guard let first = packs.first else { return }
        notice = Notice(title: packs.count == 1 ? "Supprimer « \(title(first)) » de l'audiothèque ?" : "Supprimer \(packs.count) packs de l'audiothèque ?",
                        text: (Machine.isTouch ? "La suppression est définitive." : "Les fichiers iront dans la corbeille du Mac.") + " Les histoires déjà sur une boîte y restent.",
                        action: ("Supprimer", { for pack in packs { self.trash(pack) } }))
    }

    func trash(_ pack: PackInfo) {
        guard !queue.jobs.contains(where: { ($0.state == .running || $0.state == .waiting) && $0.packFile == pack.id }) else {
            notice = Notice(title: "« \(title(pack)) » est en cours de transfert", text: "Attendez la fin du transfert pour le supprimer.")
            return
        }
        do {
            #if canImport(AppKit)
            try FileManager.default.trashItem(at: pack.id, resultingItemURL: nil)
            #else
            try FileManager.default.removeItem(at: pack.id)
            #endif
            move([pack], to: nil)
            packs.removeAll { $0.id == pack.id }
        } catch { loadPacks() }
    }

    // MARK: Transferts

    /// Packs déposés ou choisis depuis la page d'une boîte : rangés dans l'audiothèque, puis copiés.
    func importPacks(_ urls: [URL], to box: Box) { addPacks(urls, copyingTo: box) }

    /// Lance la création d'un pack, après confirmation si une histoire du même nom est déjà là.
    func create(_ draft: PackDraft, source: JobSource, blocks: [PackBlock], extras: PackExtras = PackExtras(), duration: TimeInterval) {
        let cover = draft.cover, menu = draft.menu, voice = draft.voice, destination = draft.resolved(connected)
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            notice = Notice(title: "Donnez un nom au pack", text: "Ce nom sera affiché et lu par la boîte.")
            return
        }
        func start(_ target: JobTarget, replacing: Bool = false, sendTo: JobTarget? = nil) {
            draft.commit()
            let job = TransferJob(title: name, source: source, target: target, cover: cover, menu: menu, voice: voice, blocks: blocks, extras: extras,
                                  expectedBytes: Int(duration * quality.bytesPerSecond), expectedDuration: duration, replacing: replacing, sendTo: sendTo)
            // La création emporte la page avec elle : elle peut se vider pour le pack suivant.
            job.draft = String(data: draft.snapshot, encoding: .utf8)
            job.feed = (draft as? PodcastDraft)?.podcast?.feed ?? (draft as? FilesDraft)?.feed
            job.levels = draft.levels
            job.cut = draft.cut.isEmpty ? nil : draft.cut
            job.folder = draft.folder
            creations.add(job)
            draft.clear()
            draft.commit()
            route = .creations
        }
        // Le pack est toujours rangé dans l'audiothèque : une version du même nom y serait remplacée, quelle que soit la destination.
        let id = PackBuilder.storyID(title: name)
        func confirm(_ places: [String], _ run: @escaping () -> Void) {
            guard !places.isEmpty else { return run() }
            notice = Notice(title: "« \(name) » existe déjà " + places.joined(separator: " et "),
                            text: "Ce nouveau pack remplacera l'ancien. Pour garder les deux, changez son nom.", action: ("Remplacer", run))
        }
        var places = packs.contains { $0.story == id } ? ["dans l'audiothèque"] : []
        switch destination {
        case .file:
            #if canImport(AppKit)
            confirm(places) {
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.zip]
                panel.nameFieldStringValue = Storage.fileName(name) + ".zip"
                if panel.runModal() == .OK, let url = panel.url { start(.file(url)) }
            }
            #else
            confirm(places) { start(.library) } // sur iPad, le fichier se partage ensuite depuis l'audiothèque
            #endif
        case .library: confirm(places) { start(.library) }
        case .box(let serial):
            guard let box = connected.first(where: { $0.id == serial }) else { return }
            if rows[serial]?.contains(where: { $0.id == id }) == true { places.append("sur la boîte") }
            let lacking = Int(duration * quality.bytesPerSecond) - (room(on: serial) ?? .max)
            if lacking > 0, !places.contains("sur la boîte") {
                notice = Notice(title: "Il manque environ \(Format.bytes(lacking)) sur la boîte",
                                text: "Retirez des histoires, choisissez un niveau de conversion plus léger, ou créez le pack dans l'audiothèque pour le copier plus tard.",
                                action: ("Créer sans copier", { confirm(places) { start(.library) } }))
            } else { let onBox = places.contains("sur la boîte"); confirm(places) { start(.library, replacing: onBox, sendTo: box.target) } }
        }
    }

    /// Rouvre la page de création d'un pack, avec tout ce qu'elle contenait au lancement.
    func resume(_ job: TransferJob) {
        guard let page = job.draft, job.state != .running else { return }
        let podcasts = if case .podcast = job.source { true } else { false }
        let draft: PackDraft = podcasts ? podcast : files
        func show() {
            guard job.state != .running else { return } // la file a pu avancer pendant la question
            draft.resume(page)
            // Un pack réussi reste dans la liste. Les autres repartiront de la page.
            if job.state != .done { creations.remove(job) }
            route = podcasts ? .podcast : .mp3
            if !podcasts, !files.missing.isEmpty {
                notice = Notice(title: "Des fichiers ne sont plus à leur place", text: "Ils ont été retirés de la page : " + files.missing.prefix(8).joined(separator: ", "))
            }
        }
        if draft.isEmpty { show() } else {
            notice = Notice(title: "Reprendre « \(job.title) » ?",
                            text: "Le pack que vous préparez sur la page « \(podcasts ? "Depuis un podcast" : "Depuis mes MP3") » sera remplacé. La flèche de retour en arrière permet de le retrouver.",
                            action: ("Reprendre", { show() }))
        }
    }

    /// Retirer une création qui n'a pas abouti perd aussi sa page : on demande d'abord.
    func discard(_ jobs: [TransferJob], from queue: TransferQueue) {
        let remove = { for job in jobs { queue.remove(job) } }
        let unfinished = jobs.filter { $0.draft != nil && $0.state != .done }
        guard let first = unfinished.first else { return remove() }
        notice = Notice(title: unfinished.count == 1 ? "Retirer « \(first.title) » ?" : "Retirer \(unfinished.count) créations inachevées ?",
                        text: "Le choix des histoires, les titres et les réglages seront perdus. Vos fichiers audio ne risquent rien.", action: ("Retirer", remove))
    }

    /// Après une création : range le pack dans le dossier choisi et retient ses épisodes.
    func filed(_ job: TransferJob, _ pack: URL) {
        if let folder = job.folder, folders.contains(where: { $0.id == folder }) { move([pack.lastPathComponent], to: folder) }
        guard let feed = job.feed else { return }
        let story = PackBuilder.storyID(title: job.title)
        switch job.source {
        case .podcast(let episodes):
            Follows.shared.markPacked(episodes.map(\.id), feed: feed)
            Follows.shared.remember(story, PackSource(feed: feed, ids: episodes.map(\.id), cut: job.cut))
        case .files(let items):
            let added = items.compactMap(\.episode)
            guard !added.isEmpty else { return }
            Follows.shared.markPacked(added, feed: feed)
            var source = Follows.shared.source(story) ?? PackSource(feed: feed, ids: [])
            source.add(added)
            Follows.shared.remember(story, source)
        default: break
        }
    }

    /// Un pack prévu pour une boîte rejoint la file des transferts dès qu'il est créé.
    func transferCreated(_ job: TransferJob, pack: URL, to box: JobTarget) {
        let size = (try? FileManager.default.attributesOfItem(atPath: pack.path))?[.size] as? Int ?? job.expectedBytes
        queue.add(TransferJob(title: job.title, source: .pack(pack), target: box, cover: job.cover,
                              expectedBytes: size, replacing: job.replacing))
    }

    /// Demande confirmation avant d'arrêter le travail en cours.
    func confirmCancel(_ job: TransferJob, _ kind: JobKind) {
        let control = job.control
        notice = Notice(title: "Annuler \(kind.name) de « \(job.title) » ?",
                        text: kind == .creation ? "Le travail déjà fait sera perdu. Vos fichiers et vos autres packs ne risquent rien."
                            : "Ce qui a déjà été copié sera effacé de la boîte. Le pack reste dans l'audiothèque.",
                        action: ("Annuler \(kind.name)", { control.cancel() }), dismiss: "Continuer")
    }

    /// À la demande : le résultat est toujours annoncé.
    func refreshCatalog() {
        Task {
            guard !fetchingTitles else { return }
            if let problem = await downloadCatalog() { notice = Notice(title: "Titres officiels indisponibles", text: problem) } else {
                notice = Notice(title: "Titres officiels à jour", text: "Les histoires officielles de vos boîtes ont retrouvé leur nom.")
            }
        }
    }

    /// Dès qu'une histoire sans titre s'affiche, une fois par jour au plus et sans message si l'appareil est hors ligne.
    private func fetchTitles() {
        let written = (try? FileManager.default.attributesOfItem(atPath: Storage.catalog.path))?[.modificationDate] as? Date
        let recent = written.map { abs($0.timeIntervalSinceNow) < 86_400 } ?? false
        let tried = lastTitles.map { abs($0.timeIntervalSinceNow) < 300 } ?? false
        guard !fetchingTitles, !recent, !tried else { return }
        Task { _ = await downloadCatalog() }
    }

    /// Rend l'explication d'un échec, ou nil.
    private func downloadCatalog() async -> String? {
        fetchingTitles = true
        lastTitles = Date()
        defer { fetchingTitles = false }
        do {
            try await OfficialCatalog.download()
            library.reloadCatalogs()
            reloadStories()
            return nil
        } catch { return error.localizedDescription }
    }

    func saveDrafts() { podcast.commit(); files.commit() }

    func clearEpisodeCache() {
        for url in (try? FileManager.default.contentsOfDirectory(at: Storage.episodes, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
