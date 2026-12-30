import Foundation
import MooniiCore
import Observation

struct LocalAudio: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var title: String
    let url: URL
    let duration: TimeInterval
    /// Image et annonce d'origine, pour une histoire reprise d'un pack.
    var look: NodeLook?
    var announcement: Announcement?
    /// Chapitre d'un livre audio, et coupes au moment de la création. `duration` est celle du chapitre, sans les coupes.
    var clip: SoundClip?
    /// Épisode d'un podcast à télécharger (`url` est alors son adresse), pour compléter un pack.
    var episode: String?
    var isRemote: Bool { !url.isFileURL }
}

struct SavedStory: Codable, Sendable {
    let id: UUID
    let title: String
}

enum JobSource: Codable, Sendable {
    case podcast([PodcastEpisode])
    case files([LocalAudio])
    case pack(URL)
    /// Histoire à copier depuis une boîte (numéro de série, identifiant).
    case story(String, UUID)
    /// Sauvegarde de plusieurs histoires d'une boîte (numéro de série).
    case box(String, [SavedStory])

    var count: Int {
        switch self {
        case .podcast(let list): list.count
        case .files(let list): list.count
        case .pack, .story, .box: 0
        }
    }

    var origin: StoryOrigin {
        switch self {
        case .podcast: .podcast
        case .files: .files
        case .pack, .story, .box: .pack
        }
    }
}

enum JobTarget: Codable, Sendable {
    /// Numéro de série et modèle de la boîte : elle peut être rebranchée entre-temps.
    case box(String, model: String)
    case file(URL)
    /// Le pack reste dans l'audiothèque, sans copie.
    case library
}

enum JobState: Codable, Equatable {
    case waiting, running, done
    case alreadyThere
    case failed(String)
    case cancelled(String)
}

extension LocalAudio {
    var files: [URL] { [url, look?.image, look?.audio, announcement?.audio].compactMap { $0 } }
}
extension PackExtras {
    var files: [URL] { [cover?.image, cover?.audio, question?.image, question?.audio, announcement?.audio].compactMap { $0 } }
}

/// Un pack à créer ou à copier, avec tout ce qu'il faut pour le refaire.
@MainActor @Observable
final class TransferJob: Identifiable {
    let id = UUID()
    let title: String
    let source: JobSource
    let target: JobTarget
    let cover: Data?
    let menu: MenuDisplay
    let blocks: [PackBlock]
    let extras: PackExtras
    let voice: String?
    let pace: SpeechPace
    /// Niveau choisi au moment de la création : le changer ensuite ne touche pas la file d'attente.
    let quality: AudioQuality
    let expectedBytes: Int
    let expectedDuration: TimeInterval
    var replacing: Bool
    /// Boîte où copier le pack une fois créé.
    let sendTo: JobTarget?
    var state = JobState.waiting
    var summary = ""
    /// Page de création telle qu'elle était au lancement, pour la reprendre. En texte, comme les autres chemins enregistrés : `Storage.followMove` le corrige.
    var draft: String?
    /// Flux du podcast, pour retenir quels épisodes sont dans un pack.
    var feed: URL?
    /// Dossier de l'audiothèque où ranger le pack créé.
    var folder: UUID?
    /// Ramener toutes les histoires au même volume.
    var levels = SoundLevels.saved
    /// Coupe appliquée à tout le pack, pour les épisodes ajoutés plus tard.
    var cut: SoundClip?
    /// Pack déjà fabriqué : une nouvelle tentative ne le refait pas.
    var builtPack: URL?
    private(set) var control = TransferControl()
    private(set) var monitor = JobMonitor(control: TransferControl(), estimates: [])

    init(title: String, source: JobSource, target: JobTarget, cover: Data? = nil, menu: MenuDisplay = .title, voice: String? = nil,
         blocks: [PackBlock] = [], extras: PackExtras = PackExtras(),
         expectedBytes: Int, expectedDuration: TimeInterval = 0, replacing: Bool = false, sendTo: JobTarget? = nil,
         quality: AudioQuality = .saved, pace: SpeechPace = .saved) {
        self.sendTo = sendTo; self.quality = quality; self.pace = pace
        self.extras = extras; self.blocks = blocks; self.title = title; self.source = source; self.target = target; self.cover = cover; self.menu = menu; self.voice = voice
        self.expectedBytes = expectedBytes; self.expectedDuration = expectedDuration; self.replacing = replacing
    }

    /// Ce qu'il faut pour retrouver le travail au prochain lancement.
    struct Saved: Codable {
        let title: String, source: JobSource, target: JobTarget, cover: Data?, menu: MenuDisplay, blocks: [PackBlock], extras: PackExtras
        let voice: String?, pace: SpeechPace, quality: Int, expectedBytes: Int, expectedDuration: TimeInterval
        let replacing: Bool, sendTo: JobTarget?, state: JobState, builtPack: URL?
        let draft: String?, feed: URL?, folder: UUID?, levels: Bool?, cut: SoundClip?
    }
    var saved: Saved {
        Saved(title: title, source: source, target: target, cover: cover, menu: menu, blocks: blocks, extras: extras, voice: voice, pace: pace,
              quality: quality.rawValue, expectedBytes: expectedBytes, expectedDuration: expectedDuration, replacing: replacing, sendTo: sendTo,
              state: state, builtPack: builtPack, draft: draft, feed: feed, folder: folder, levels: levels, cut: cut)
    }
    convenience init(_ s: Saved) {
        self.init(title: s.title, source: s.source, target: s.target, cover: s.cover, menu: s.menu, voice: s.voice, blocks: s.blocks, extras: s.extras,
                  expectedBytes: s.expectedBytes, expectedDuration: s.expectedDuration, replacing: s.replacing, sendTo: s.sendTo,
                  quality: AudioQuality(rawValue: s.quality) ?? .saved, pace: s.pace)
        builtPack = s.builtPack
        draft = s.draft
        feed = s.feed
        folder = s.folder
        levels = s.levels ?? false
        cut = s.cut
        // Rien ne repart tout seul au lancement : la boîte n'est peut-être pas là.
        state = s.state == .running || s.state == .waiting ? .cancelled("Interrompu à la fermeture de Moonii.") : s.state
    }

    /// Fichiers du dossier d'édition dont ce travail a besoin.
    var editedFiles: [URL] {
        var own: [URL] = []
        switch source {
        case .files(let items): own = items.flatMap(\.files)
        case .podcast(let episodes): own = episodes.compactMap { $0.announcement?.audio }
        case .pack, .story, .box: break
        }
        // La page gardée peut utiliser des images d'origine que le pack n'a pas reprises.
        if let draft {
            let page: PackDraft = if case .podcast = source { PodcastDraft() } else { FilesDraft() }
            page.apply(Data(draft.utf8))
            own += page.usedFiles
        }
        return own + blocks.flatMap { [$0.look?.image, $0.look?.audio, $0.question?.image, $0.question?.audio, $0.announcement?.audio] }.compactMap { $0 }
            + extras.files
    }

    /// Fichier de pack dont ce travail a besoin.
    var packFile: URL? { if case .pack(let url) = source { url } else { builtPack } }

    /// Titre et destination, pour les pages d'activité.
    var heading: String {
        switch target {
        case .box(_, let model): "\(title), vers \(model)"
        case .file: "\(title), en fichier " + Machine.onThis
        case .library:
            if case .box = source { title } else if case .story = source { "\(title), vers l'audiothèque" } else if case .box(_, let model)? = sendTo { "\(title), puis transfert vers \(model)" } else { title }
        }
    }
    var copyEstimate: TimeInterval { Double(expectedBytes) / Speeds.copy }

    func prepareRun() {
        control = TransferControl()
        var steps: [(JobStage, TimeInterval)] = []
        if builtPack == nil {
            switch source {
            case .podcast(let episodes):
                steps = [(.download, expectedDuration * 16_000 / Speeds.download), (.convert, expectedDuration / Speeds.convert),
                         (.voice, Double(episodes.count + 1) * 0.8)]
            case .files(let files):
                steps = [(.convert, expectedDuration / Speeds.convert), (.voice, Double(files.count + 1) * 0.8)]
                let remote = files.filter(\.isRemote).reduce(0) { $0 + $1.duration }
                if remote > 0 { steps.insert((.download, remote * 16_000 / Speeds.download), at: 0) }
            case .pack: break
            case .story, .box: steps = [(.save, copyEstimate / 3)]
            }
        }
        if case .box = target { steps = [(.prepare, 3), (.copy, copyEstimate), (.verify, copyEstimate / 4)] }
        monitor = JobMonitor(control: control, estimates: steps)
    }
}

/// Vitesses mesurées lors des derniers transferts, pour des estimations réalistes.
enum Speeds {
    private static func value(_ key: String, _ fallback: Double) -> Double {
        let v = UserDefaults.standard.double(forKey: key)
        return v > 0 ? v : fallback
    }
    /// Octets par seconde vers la boîte. 340 Ko/s : ordre de grandeur donné par Lunii.QT (80 Mo en 4 min).
    static var copy: Double { value("vitesse.copie", 340_000) }
    static var download: Double { value("vitesse.telechargement", 5_000_000) }
    /// Secondes d'audio converties par seconde.
    static var convert: Double { value("vitesse.conversion", 80) }

    static func learn(_ key: String, amount: Double, seconds: TimeInterval) {
        guard seconds > 3, amount > 0 else { return }
        UserDefaults.standard.set(amount / seconds, forKey: key)
    }
}

/// État d'avancement partagé entre le fil de travail et l'interface.
final class JobMonitor: @unchecked Sendable {
    struct StepView: Identifiable {
        let id: Int
        let title: String
        let time: String
        let done, current: Bool
    }
    struct Snapshot {
        var paused = false
        var remaining = "", elapsed = "", stage = "", left = "", right = "", file = ""
        var fraction = 0.0, fileFraction = 0.0, overall = 0.0
        var steps: [StepView] = []
    }

    private let lock = NSLock()
    private let control: TransferControl
    private let began = Date()
    private var clock: JobClock
    private var meter = RateMeter()
    private var file = ""
    private var fileFraction = 0.0
    private var left = ""
    private var bytes: (done: Int, total: Int)?
    private var furthest = 0.0

    init(control: TransferControl, estimates: [(JobStage, TimeInterval)]) {
        self.control = control
        clock = JobClock(estimates: estimates)
    }

    private var now: TimeInterval { Date().timeIntervalSince(began) - control.pausedDuration }

    func start(_ stage: JobStage) {
        lock.lock(); defer { lock.unlock() }
        clock.start(stage, at: now)
        meter = RateMeter(); bytes = nil; file = ""; left = ""; fileFraction = 0
    }
    func finish() { lock.lock(); defer { lock.unlock() }; clock.finish(at: now) }
    func estimate(_ stage: JobStage, _ value: TimeInterval) { lock.lock(); defer { lock.unlock() }; clock.setEstimate(stage, value) }

    func update(_ fraction: Double, file: String, fileFraction: Double? = nil, left: String = "") {
        lock.lock(); defer { lock.unlock() }
        clock.update(fraction)
        self.file = file
        self.fileFraction = fileFraction ?? fraction
        self.left = left
    }
    func transfer(done: Int, total: Int) {
        lock.lock(); defer { lock.unlock() }
        bytes = (done, total)
        meter.add(bytes: done, at: now)
    }
    func duration(_ stage: JobStage) -> TimeInterval {
        lock.lock(); defer { lock.unlock() }
        return clock.steps.first { $0.stage == stage }.flatMap { clock.duration($0, at: now) } ?? 0
    }
    var elapsed: TimeInterval { lock.lock(); defer { lock.unlock() }; return now }

    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        let time = now
        var s = Snapshot()
        s.paused = control.isPaused
        s.elapsed = Format.duration(time)
        var measured: TimeInterval?
        if let bytes, let rate = meter.rate {
            measured = Double(bytes.total - bytes.done) / rate
            s.right = s.paused ? "0 Ko/s" : Format.rate(rate)
        }
        let remaining = clock.remaining(at: time, override: measured)
        s.remaining = Format.duration(remaining)
        // Toutes les étapes réunies, chacune selon sa durée. Une estimation revue ne fait jamais reculer la barre.
        let finished = !clock.steps.isEmpty && clock.steps.allSatisfy { $0.finished != nil }
        let share = time + remaining > 0 ? time / (time + remaining) : 0
        furthest = finished ? 1 : max(furthest, min(0.99, share))
        s.overall = furthest
        if let step = clock.current {
            s.stage = step.stage.title
            s.fraction = step.fraction
            if s.right.isEmpty { s.right = "encore " + Format.duration(clock.currentRemaining(at: time, override: measured)) }
        }
        s.left = bytes.map { Format.bytes($0.done) + " sur " + Format.bytes($0.total) } ?? left
        s.file = file
        s.fileFraction = fileFraction
        s.steps = clock.steps.map { step in
            StepView(id: step.stage.rawValue, title: step.stage.title,
                     time: clock.duration(step, at: time).map(Format.duration) ?? "",
                     done: step.finished != nil, current: step.started != nil && step.finished == nil)
        }
        return s
    }
}
