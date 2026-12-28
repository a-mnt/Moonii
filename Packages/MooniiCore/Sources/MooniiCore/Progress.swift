import Foundation

/// Pause, reprise et annulation d'un travail qui tourne sur un autre fil.
public final class TransferControl: @unchecked Sendable {
    private let condition = NSCondition()
    private var paused = false
    private var cancelled = false
    private var pausedSince: Date?
    private var pausedTotal: TimeInterval = 0

    public init() {}

    public var isPaused: Bool { condition.lock(); defer { condition.unlock() }; return paused }
    public var isCancelled: Bool { condition.lock(); defer { condition.unlock() }; return cancelled }

    public func pause() {
        condition.lock(); defer { condition.unlock() }
        if !paused { paused = true; pausedSince = Date() }
    }
    public func resume() {
        condition.lock(); defer { condition.unlock() }
        if let since = pausedSince { pausedTotal += Date().timeIntervalSince(since) }
        pausedSince = nil; paused = false
        condition.broadcast()
    }
    public func cancel() {
        condition.lock(); defer { condition.unlock() }
        cancelled = true
        condition.broadcast()
    }

    /// Durée passée en pause depuis le début.
    public var pausedDuration: TimeInterval {
        condition.lock(); defer { condition.unlock() }
        return pausedTotal + (pausedSince.map { Date().timeIntervalSince($0) } ?? 0)
    }

    /// À appeler régulièrement : attend pendant une pause, lève `CancellationError` si le travail est annulé.
    public func checkpoint() throws {
        condition.lock(); defer { condition.unlock() }
        while paused && !cancelled { condition.wait() }
        if cancelled { throw CancellationError() }
    }
}

/// Débit mesuré sur les dernières secondes.
public struct RateMeter {
    private var samples: [(time: TimeInterval, bytes: Int)] = []
    private let window: TimeInterval
    public init(window: TimeInterval = 8) { self.window = window }

    public mutating func add(bytes: Int, at time: TimeInterval) {
        samples.append((time, bytes))
        while samples.count > 2, let first = samples.first, time - first.time > window { samples.removeFirst() }
    }
    /// Octets par seconde, ou nil tant que la mesure n'est pas significative.
    public var rate: Double? {
        guard let a = samples.first, let b = samples.last, b.time - a.time >= 0.5, b.bytes > a.bytes else { return nil }
        return Double(b.bytes - a.bytes) / (b.time - a.time)
    }
}

public enum JobStage: Int, CaseIterable, Sendable {
    case download, convert, voice, prepare, copy, save, verify
    public var title: String {
        switch self {
        case .download: "Téléchargement"
        case .convert: "Conversion"
        case .voice: "Annonces vocales"
        case .prepare: "Préparation"
        case .copy: "Copie sur la boîte"
        case .save: "Copie " + Machine.on
        case .verify: "Vérification"
        }
    }
}

/// Avancement d'un travail en plusieurs étapes. Les temps sont exprimés hors pause.
public struct JobClock {
    public struct Step {
        public let stage: JobStage
        public var estimate: TimeInterval
        public var started: TimeInterval?
        public var finished: TimeInterval?
        public var fraction = 0.0
    }
    public private(set) var steps: [Step]

    public init(estimates: [(JobStage, TimeInterval)]) {
        steps = estimates.map { Step(stage: $0.0, estimate: $0.1) }
    }

    public var current: Step? { steps.last { $0.started != nil } }

    public mutating func start(_ stage: JobStage, at time: TimeInterval) {
        for i in steps.indices {
            if steps[i].started != nil, steps[i].finished == nil { steps[i].finished = time; steps[i].fraction = 1 }
            if steps[i].stage == stage { steps[i].started = time; steps[i].finished = nil; steps[i].fraction = 0 }
        }
    }
    public mutating func update(_ fraction: Double) {
        if let i = steps.lastIndex(where: { $0.started != nil && $0.finished == nil }) {
            steps[i].fraction = min(1, max(steps[i].fraction, fraction))
        }
    }
    public mutating func setEstimate(_ stage: JobStage, _ value: TimeInterval) {
        if let i = steps.firstIndex(where: { $0.stage == stage }) { steps[i].estimate = value }
    }
    public mutating func finish(at time: TimeInterval) {
        for i in steps.indices where steps[i].started != nil && steps[i].finished == nil {
            steps[i].finished = time; steps[i].fraction = 1
        }
    }
    public func duration(_ step: Step, at time: TimeInterval) -> TimeInterval? {
        step.started.map { (step.finished ?? time) - $0 }
    }

    /// Temps restant de l'étape en cours. `override` remplace le calcul (débit mesuré de la copie).
    public func currentRemaining(at time: TimeInterval, override: TimeInterval? = nil) -> TimeInterval {
        guard let step = current, step.finished == nil, let started = step.started else { return 0 }
        if let override { return override }
        let elapsed = time - started
        if step.fraction > 0.03, elapsed > 1.5 { return elapsed * (1 - step.fraction) / step.fraction }
        return max(0, step.estimate - elapsed)
    }
    /// Temps restant total : étape en cours, puis estimation des étapes à venir.
    public func remaining(at time: TimeInterval, override: TimeInterval? = nil) -> TimeInterval {
        currentRemaining(at: time, override: override)
            + steps.filter { $0.started == nil }.reduce(0) { $0 + $1.estimate }
    }
}

public enum Format {
    /// « 41 s », « 2 min 09 », « 1 h 05 ».
    public static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        func pad(_ v: Int) -> String { v < 10 ? "0\(v)" : "\(v)" }
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) min \(pad(s % 60))" }
        return "\(s / 3600) h \(pad(s / 60 % 60))"
    }
    /// « 52,4 Mo ».
    public static func bytes(_ count: Int) -> String {
        func decimal(_ v: Double) -> String { String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",") }
        let v = Double(max(0, count))
        if v < 1_000_000 { return "\(Int((v / 1000).rounded())) Ko" }
        if v < 1_000_000_000 { return v < 100_000_000 ? decimal(v / 1e6) + " Mo" : "\(Int((v / 1e6).rounded())) Mo" }
        return decimal(v / 1e9) + " Go"
    }
    public static func rate(_ bytesPerSecond: Double) -> String { bytes(Int(bytesPerSecond)) + "/s" }
}
