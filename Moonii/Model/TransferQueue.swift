import Foundation
import MooniiCore
import Observation

struct AlreadyThereError: Error {}

struct JobOutcome: Sendable {
    var story: PreparedStory?
    var pack: URL?
    var summary = ""
}

/// Fabrication d'un pack sur le Mac, ou copie sur une boîte. Chacune a sa file et sa page.
enum JobKind {
    case creation, transfer
    /// « la création », « le transfert ».
    var name: String { self == .creation ? "la création" : "le transfert" }
}

/// File d'attente : un seul travail à la fois. Les créations et les transferts avancent chacun de leur côté.
@MainActor @Observable
final class TransferQueue {
    let kind: JobKind
    init(_ kind: JobKind) { self.kind = kind }

    private(set) var jobs: [TransferJob] = []
    @ObservationIgnored weak var app: AppModel?
    @ObservationIgnored private var activity: NSObjectProtocol?

    var running: TransferJob? { jobs.first { $0.state == .running } }
    var waiting: [TransferJob] { jobs.filter { $0.state == .waiting } }
    var finished: [TransferJob] { jobs.filter { $0.state != .waiting && $0.state != .running }.reversed() }

    func add(_ job: TransferJob) {
        Alerts.prepare()
        jobs.append(job)
        // Les pages gardées pèsent leur poids : seules celles des derniers packs réussis restent.
        for old in jobs.filter({ $0.state == .done }).dropLast(10) { old.draft = nil }
        startNext()
        save()
    }

    private var file: String { kind == .creation ? "creations" : "transferts" }
    private func save() { Storage.save(jobs.suffix(60).map(\.saved), file) }
    func restore() { jobs = (Storage.load([TransferJob.Saved].self, file) ?? []).map(TransferJob.init) }

    func remove(_ job: TransferJob) {
        guard job.state != .running else { return }
        jobs.removeAll { $0.id == job.id }
        save()
    }

    func retry(_ job: TransferJob, replacing: Bool = false) {
        guard job.state != .running else { return }
        job.replacing = job.replacing || replacing
        job.state = .waiting
        jobs.removeAll { $0.id == job.id }
        add(job)
    }

    private func startNext() {
        guard running == nil, let job = waiting.first, let app else { return }
        var device: StoryDevice?
        var wanted: (serial: String, model: String)?
        if case .box(let serial, let model) = job.target { wanted = (serial, model) }
        if case .story(let serial, _) = job.source { wanted = (serial, "boîte") }
        if case .box(let serial, _) = job.source { wanted = (serial, "boîte") }
        if let wanted {
            device = app.device(serial: wanted.serial)
            guard device != nil else {
                job.state = .failed("\(wanted.model == "boîte" ? "La boîte" : "La \(wanted.model)") n'est pas branchée. Branchez-la puis réessayez.")
                save()
                return startNext()
            }
        }
        job.prepareRun()
        job.state = .running
        #if !canImport(AppKit)
        Awake.begin()
        #endif
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: kind == .creation ? "Création d'un pack" : "Transfert vers la boîte à histoires")
        var worker = JobWorker(title: job.title, source: job.source, target: job.target, cover: job.cover, menu: job.menu, voice: job.voice,
                               replacing: job.replacing, builtPack: job.builtPack, duration: job.expectedDuration, kbps: job.quality.kbps, blocks: job.blocks, extras: job.extras, pace: job.pace, device: device,
                               known: app.known(job), stored: app.stored(job),
                               monitor: job.monitor, control: job.control)
        worker.levels = job.levels
        let ready = worker, work = FileManager.default.temporaryDirectory.appendingPathComponent("Moonii-" + job.id.uuidString)
        DispatchQueue.global(qos: .userInitiated).async {
            var built: [URL] = []
            let result = Result { try ready.run(work: work, built: { built.append($0) }) }
            try? FileManager.default.removeItem(at: work)
            let packs = built
            DispatchQueue.main.async { MainActor.assumeIsolated { self.complete(job, result, packs: packs) } }
        }
    }

    /// Un pack recopié ou modifié depuis l'audiothèque garde son origine.
    private func origin(of job: TransferJob, _ id: UUID) -> StoryOrigin {
        if case .podcast = job.source { return .podcast }
        if let known = app?.library.record(id)?.origin, known == .podcast || known == .files { return known }
        return job.source.origin
    }

    private func complete(_ job: TransferJob, _ result: Result<JobOutcome, Error>, packs: [URL]) {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        #if !canImport(AppKit)
        Awake.end()
        #endif
        if case .box(let serial, _) = job.source {
            // Même interrompue, une sauvegarde garde ce qui est déjà copié.
            app?.fileBackup(packs, serial: serial, isFlam: !job.title.contains("Lunii"))
        } else if let pack = packs.last {
            // Le pack reste sur le Mac : il pourra être recopié depuis l'audiothèque.
            job.builtPack = pack
            let id = PackBuilder.storyID(title: job.title)
            if case .story = job.source {} else {
                app?.library.save(id, StoryRecord(title: job.title, origin: origin(of: job, id), episodes: job.source.count, added: nil), cover: nil)
                app?.filed(job, pack)
            }
        }
        switch result {
        case .success(let outcome):
            job.summary = outcome.summary
            if let story = outcome.story {
                app?.library.save(story.uuid, StoryRecord(title: story.title, origin: origin(of: job, story.uuid), episodes: story.episodeCount, added: Date()),
                                  cover: story.thumbnail)
            }
            job.state = .done
            if let box = job.sendTo, let pack = job.builtPack { app?.transferCreated(job, pack: pack, to: box) }
            Alerts.finished(kind == .creation ? "Pack créé" : "Copie terminée", job.heading)
        case .failure(let error) where error is AlreadyThereError:
            job.state = .alreadyThere
        case .failure(let error) where error is CancellationError:
            job.state = .cancelled(kind == .creation ? "Création annulée. Aucun pack n'a été ajouté." : "Transfert annulé. Rien n'a changé sur la boîte.")
        case .failure(let error):
            job.state = .failed(error.localizedDescription)
            Alerts.finished(kind == .creation ? "La création a échoué" : "La copie a échoué", job.title)
        }
        if kind == .transfer { app?.reloadStories() }
        if !packs.isEmpty { app?.loadPacks() }
        startNext()
        save()
    }
}

/// Exécute un travail sur un fil d'arrière-plan.
struct JobWorker: @unchecked Sendable {
    let title: String
    let source: JobSource
    let target: JobTarget
    let cover: Data?
    let menu: MenuDisplay
    let voice: String?
    let replacing: Bool
    let builtPack: URL?
    let duration: TimeInterval
    let device: StoryDevice?
    let pace: SpeechPace
    /// Titre et pochette connus, pour une histoire copiée vers le Mac.
    let known: (title: String, cover: Data?)
    /// Pour une sauvegarde de boîte : histoires déjà rangées, à passer, et pochettes connues.
    let stored: (ids: Set<UUID>, covers: [UUID: Data])
    let monitor: JobMonitor
    let control: TransferControl
    let kbps: Int
    let blocks: [PackBlock]
    let extras: PackExtras
    /// Même volume partout, à la création seulement : un pack prêt se copie tel quel.
    var levels = false
    private var media: SystemMedia { SystemMedia(kbps: kbps, pace: pace) }

    init(title: String, source: JobSource, target: JobTarget, cover: Data?, menu: MenuDisplay, voice: String?, replacing: Bool, builtPack: URL?,
         duration: TimeInterval, kbps: Int, blocks: [PackBlock], extras: PackExtras, pace: SpeechPace, device: StoryDevice?,
         known: (title: String, cover: Data?), stored: (ids: Set<UUID>, covers: [UUID: Data]), monitor: JobMonitor, control: TransferControl) {
        self.title = title; self.source = source; self.target = target; self.cover = cover; self.menu = menu; self.voice = voice
        self.replacing = replacing; self.builtPack = builtPack; self.duration = duration; self.kbps = kbps; self.blocks = blocks; self.extras = extras; self.device = device; self.pace = pace; self.known = known; self.stored = stored
        self.monitor = monitor; self.control = control
    }

    func run(work: URL, built: (URL) -> Void) throws -> JobOutcome {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        if case .story(_, let id) = source {
            guard let device else { throw MooniiError("La boîte n'est plus branchée.") }
            return try save(id, from: device, built)
        }
        if case .box(_, let stories) = source {
            guard let device else { throw MooniiError("La boîte n'est plus branchée.") }
            return try saveAll(stories.filter { !stored.ids.contains($0.id) }, from: device, built)
        }
        let pack: URL
        if let builtPack, FileManager.default.fileExists(atPath: builtPack.path) {
            pack = builtPack
        } else if case .pack(let url) = source {
            pack = url
        } else {
            pack = try create(work: work.appendingPathComponent("pack"))
            built(pack)
        }

        if case .file(let destination) = target {
            // Le remplacement a déjà été confirmé dans le panneau d'enregistrement de macOS.
            _ = try? FileManager.default.removeItem(at: destination)
            try FileManager.default.copyItem(at: pack, to: destination)
            monitor.finish()
            return JobOutcome(pack: destination, summary: "Enregistré en " + Format.duration(monitor.elapsed))
        }
        if case .library = target {
            monitor.finish()
            return JobOutcome(pack: pack, summary: "Créé en " + Format.duration(monitor.elapsed))
        }
        guard let device else { throw MooniiError("La boîte n'est plus branchée.") }

        // Conversion et chiffrement sur le Mac : la taille exacte est connue avant de copier.
        monitor.start(.prepare)
        let story = try StoryPreparer.prepare(pack, for: device, media: media, work: work.appendingPathComponent("histoire"), control: control) {
            monitor.update($0, file: "Préparation des fichiers")
        }
        if try !replacing && device.contains(story.uuid) { throw AlreadyThereError() }
        try device.backupIndex(to: Storage.backups)

        monitor.estimate(.copy, Double(story.totalBytes) / Speeds.copy)
        monitor.start(.copy)
        var verifying = false
        try device.install(story, replacing: replacing, control: control, verifying: { done, total in
            if !verifying { verifying = true; monitor.start(.verify) }
            monitor.update(total > 0 ? Double(done) / Double(total) : 1, file: "Relecture de la boîte")
            monitor.transfer(done: done, total: total)
        }) { p in
            monitor.update(p.total > 0 ? Double(p.done) / Double(p.total) : 1, file: p.label,
                           fileFraction: p.fileSize > 0 ? Double(p.fileDone) / Double(p.fileSize) : 1)
            monitor.transfer(done: p.done, total: p.total)
        }
        monitor.finish()
        let seconds = monitor.duration(.copy)
        Speeds.learn("vitesse.copie", amount: Double(story.totalBytes), seconds: seconds)
        let rate = seconds > 0 ? ", " + Format.rate(Double(story.totalBytes) / seconds) + " en moyenne" : ""
        return JobOutcome(story: story, summary: Format.bytes(story.totalBytes) + ", copié et vérifié en " + Format.duration(seconds + monitor.duration(.verify)) + rate)
    }

    private func save(_ id: UUID, from device: StoryDevice, _ built: (URL) -> Void) throws -> JobOutcome {
        monitor.start(.save)
        let file = try device.save(id, title: known.title, thumbnail: known.cover, to: Storage.packs, control: control) { done, total, name in
            monitor.update(total > 0 ? Double(done) / Double(total) : 0, file: name)
            monitor.transfer(done: done, total: total)
        }
        // Un format inconnu ne serait pas visible dans l'audiothèque : mieux vaut le dire.
        do { _ = try PackInfo.read(file) } catch {
            try? FileManager.default.removeItem(at: file)
            throw MooniiError("Le format de cette histoire n'est pas reconnu, elle n'a pas pu être copiée.")
        }
        built(file)
        monitor.finish()
        return JobOutcome(pack: file, summary: "Copié en " + Format.duration(monitor.elapsed))
    }

    /// Une histoire illisible n'arrête pas les autres, sauf si la boîte a disparu.
    private func saveAll(_ stories: [SavedStory], from device: StoryDevice, _ built: (URL) -> Void) throws -> JobOutcome {
        monitor.start(.save)
        try device.backupIndex(to: Storage.backups)
        var saved = 0, failed: [String] = [], first: Error?
        for (index, story) in stories.enumerated() {
            try control.checkpoint()
            do {
                let file = try device.save(story.id, title: story.title, thumbnail: stored.covers[story.id], to: Storage.packs, control: control) { done, total, _ in
                    let part = total > 0 ? Double(done) / Double(total) : 0
                    monitor.update((Double(index) + part) / Double(stories.count), file: story.title, fileFraction: part, left: "Histoire \(index + 1) sur \(stories.count)")
                }
                do { _ = try PackInfo.read(file) } catch {
                    try? FileManager.default.removeItem(at: file)
                    throw MooniiError("Le format de cette histoire n'est pas reconnu.")
                }
                built(file)
                saved += 1
            } catch let error where !(error is CancellationError) {
                guard [.flam, .lunii].contains(BoxProbe.look(at: device.root)) else {
                    throw MooniiError("La boîte s'est déconnectée. \(saved) histoires sur \(stories.count) sont déjà sauvegardées : rebranchez-la, puis Réessayer continuera avec les autres.")
                }
                first = first ?? error
                failed.append(story.title)
            }
        }
        if saved == 0, let first { throw first }
        monitor.finish()
        let text = "\(saved) histoire\(saved > 1 ? "s sauvegardées" : " sauvegardée") en " + Format.duration(monitor.elapsed)
        return JobOutcome(summary: failed.isEmpty ? text : text + ". Impossible de copier : " + failed.prefix(5).joined(separator: ", "))
    }

    private func create(work: URL) throws -> URL {
        var episodes: [PackEpisode] = []
        /// Durée gardée, pour répartir la progression et vérifier la coupe.
        func kept(_ title: String, _ clip: SoundClip?, _ seconds: TimeInterval) throws -> TimeInterval {
            guard let clip, !clip.isEmpty else { return seconds }
            guard let part = clip.range(in: seconds) else { throw MooniiError("« \(title) » est plus courte que ce que vous coupez au début et à la fin.") }
            return part.end - part.start
        }
        switch source {
        case .podcast(let list):
            let seconds = try download(list.map { Remote(url: $0.url, title: $0.title, weight: $0.duration ?? 600) })
            episodes = try list.map { episode in
                PackEpisode(title: episode.title, audio: Storage.episodeFile(episode.url), duration: try kept(episode.title, episode.clip, seconds[episode.url] ?? 600),
                            announcement: episode.announcement, clip: episode.clip)
            }
        case .files(let list):
            let remote = list.filter(\.isRemote).map { Remote(url: $0.url, title: $0.title, weight: $0.duration) }
            let seconds = remote.isEmpty ? [:] : try download(remote)
            episodes = try list.map { item in
                // Pour un chapitre, la fin est déjà connue. Sinon, la durée réelle du fichier compte.
                let length = item.clip?.to ?? seconds[item.url] ?? item.duration
                return PackEpisode(title: item.title, audio: item.isRemote ? Storage.episodeFile(item.url) : item.url, duration: try kept(item.title, item.clip, length),
                                   look: item.look, announcement: item.announcement, clip: item.clip)
            }
        case .pack, .story, .box: break
        }
        let result = Storage.packs.appendingPathComponent(
            Storage.fileName(title) + "-" + PackBuilder.storyID(title: title).lower.prefix(8) + ".zip")
        let count = episodes.count
        var stage = JobStage.convert
        try PackBuilder(title: title, episodes: episodes, blocks: blocks, cover: cover, menu: menu, voice: voice, extras: extras)
            .build(to: result, media: SystemMedia(kbps: kbps, pace: pace, levels: levels), work: work, control: control, stage: { stage = $0; monitor.start($0) }, progress: { fraction, name in
                monitor.update(fraction, file: name, left: stage == .convert ? "\(count) épisode\(count > 1 ? "s" : "")" : "")
            })
        Speeds.learn("vitesse.conversion", amount: episodes.reduce(0) { $0 + $1.duration }, seconds: monitor.duration(.convert))
        return result
    }

    private struct Remote { let url: URL, title: String, weight: Double }

    /// Télécharge ce qui manque, trois fichiers à la fois. Renvoie la durée réelle de chacun.
    private func download(_ wanted: [Remote]) throws -> [URL: TimeInterval] {
        monitor.start(.download)
        var seen = Set<URL>()
        let list = wanted.filter { seen.insert($0.url).inserted }
        // Les tailles annoncées par les flux sont souvent fausses : chaque épisode pèse selon sa durée.
        let total = max(1, list.reduce(0) { $0 + $1.weight })
        var parts = [Double](repeating: 0, count: list.count), sizes = [Int](repeating: 0, count: list.count), seconds: [URL: TimeInterval] = [:]
        func show(_ i: Int, _ part: Double) {
            parts[i] = part
            monitor.update(zip(parts, list).reduce(0) { $0 + $1.0 * $1.1.weight } / total, file: list[i].title, fileFraction: part,
                           left: "\(seconds.count) épisode\(seconds.count > 1 ? "s" : "") sur \(list.count)")
        }
        func check(_ i: Int) throws {
            let file = Storage.episodeFile(list[i].url)
            do { seconds[list[i].url] = try SystemMedia.duration(file) } catch {
                try? FileManager.default.removeItem(at: file)
                throw MooniiError("« \(list[i].title) » n'est pas un fichier audio lisible. Retirez-le ou réessayez.")
            }
            show(i, 1)
        }
        var missing: [Int] = []
        for i in list.indices {
            try control.checkpoint()
            if FileManager.default.fileExists(atPath: Storage.episodeFile(list[i].url).path) { try check(i) } else { missing.append(i) }
        }
        let ranks = missing
        try Downloader.fetchAll(ranks.map { (list[$0].url, Storage.episodeFile(list[$0].url)) }, control: control, progress: { rank, done, expected in
            sizes[ranks[rank]] = done
            show(ranks[rank], expected > 0 ? min(1, Double(done) / Double(expected)) : 0)
        }, finished: { try check(ranks[$0]) })
        Speeds.learn("vitesse.telechargement", amount: Double(sizes.reduce(0, +)), seconds: monitor.duration(.download))
        return seconds
    }
}
