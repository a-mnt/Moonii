import CSound
import Foundation

/// Partie d'un fichier à garder. `from` et `to` : un chapitre du fichier. `head` et `tail` : ce qui est coupé au début et à la fin.
public struct SoundClip: Codable, Equatable, Hashable, Sendable {
    public var from: TimeInterval
    public var to: TimeInterval?
    public var head: TimeInterval
    public var tail: TimeInterval
    public init(from: TimeInterval = 0, to: TimeInterval? = nil, head: TimeInterval = 0, tail: TimeInterval = 0) {
        self.from = from; self.to = to; self.head = head; self.tail = tail
    }
    public var isEmpty: Bool { from <= 0 && to == nil && head <= 0 && tail <= 0 }

    /// Bornes dans un fichier de cette durée, nil s'il ne reste presque rien.
    public func range(in length: TimeInterval) -> (start: TimeInterval, end: TimeInterval)? {
        let start = max(0, from) + max(0, head), end = min(to ?? length, length) - max(0, tail)
        return end - start >= 1 ? (start, end) : nil
    }
}

/// Son décodé, lu dans l'ordre et par morceaux.
public protocol PCMSource {
    var rate: Double { get }
    /// Durée en secondes.
    var length: TimeInterval { get }
    /// Appelle `each` avec un plan par canal, à partir de `start`, jusqu'à ce qu'il renvoie false.
    func read(from start: TimeInterval, _ each: ([UnsafePointer<Float>], Int) throws -> Bool) throws
}

/// Volume homogène et coupes.
public enum Loudness {
    /// Volume visé, en LUFS, sur le son mono de la boîte.
    public static let target = -17.0
    /// Sommet autorisé : -1,5 dB, pour garder une marge après compression MP3.
    static let ceiling = pow(10, -1.5 / 20)
    /// Au-delà, on amplifierait surtout du souffle.
    static let most = 15.0

    /// Lit une partie du son en mono.
    private static func mono(_ source: PCMSource, _ start: TimeInterval, _ end: TimeInterval, _ control: TransferControl,
                             _ progress: (Double) -> Void, _ each: (UnsafeMutablePointer<Float>, Int) throws -> Void) throws {
        var left = max(1, Int(((end - start) * source.rate).rounded()))
        let total = left
        var line = [Float]()
        try source.read(from: start) { planes, frames in
            try control.checkpoint()
            let count = min(frames, left)
            if line.count < count { line = [Float](repeating: 0, count: count) }
            try line.withUnsafeMutableBufferPointer { out in
                guard let base = out.baseAddress, count > 0 else { return }
                if planes.count > 1 {
                    let a = planes[0], b = planes[1]
                    for i in 0..<count { base[i] = (a[i] + b[i]) / 2 }
                } else { base.update(from: planes[0], count: count) }
                try each(base, count)
            }
            left -= count
            progress(1 - Double(left) / Double(total))
            return left > 0
        }
    }

    /// Correction à appliquer, en décibels. Zéro quand l'écart ne s'entend pas.
    public static func correction(_ source: PCMSource, clip: SoundClip = SoundClip(), control: TransferControl, progress: (Double) -> Void = { _ in }) throws -> Double {
        guard let part = clip.range(in: source.length) ?? (clip.isEmpty ? (0, source.length) : nil), let meter = moonii_meter_new(source.rate) else { return 0 }
        defer { moonii_meter_free(meter) }
        var peak: Float = 0
        try mono(source, part.0, part.1, control, progress) { samples, count in
            moonii_meter_add(meter, samples, Int32(count))
            for i in 0..<count where abs(samples[i]) > peak { peak = abs(samples[i]) }
        }
        let loudness = moonii_meter_loudness(meter)
        guard loudness > -70 else { return 0 }
        let gain = min(most, target - loudness)
        // Déjà poussé jusqu'au plafond, sans doute par Moonii : recommencer n'y gagnerait rien et abîmerait le son.
        if gain > 0, gain < 3, Double(peak) > ceiling * 0.9 { return 0 }
        return abs(gain) < 1 ? 0 : gain
    }

    /// Écrit la partie gardée en MP3, avec la correction donnée.
    public static func convert(_ source: PCMSource, clip: SoundClip = SoundClip(), gain: Double, to target: URL, kbps: Int,
                               control: TransferControl, progress: (Double) -> Void) throws {
        guard let part = clip.range(in: source.length) ?? (clip.isEmpty ? (0, source.length) : nil) else {
            throw MooniiError("la coupe ne laisse presque rien de cette histoire.")
        }
        guard let limiter = moonii_gain_new(source.rate, pow(10, gain / 20), ceiling) else { throw MooniiError("Mémoire insuffisante.") }
        defer { moonii_gain_free(limiter) }
        let encoder = try MP3Encoder(to: target, sampleRate: Int(source.rate), channels: 1, kbps: kbps)
        // Fondus courts aux endroits coupés, pour éviter un claquement.
        let total = Int(((part.1 - part.0) * source.rate).rounded())
        let rise = part.0 > 0.01 ? Int(source.rate * 0.03) : 0, fall = part.1 < source.length - 0.05 ? Int(source.rate * 0.4) : 0
        var out = [Float](repeating: 0, count: Int(moonii_gain_delay(limiter)) + 65_536), done = 0
        try mono(source, part.0, part.1, control, progress) { samples, count in
            if done < rise { for i in 0..<min(count, rise - done) { samples[i] *= Float(done + i) / Float(rise) } }
            if fall > 0, done + count > total - fall {
                for i in max(0, total - fall - done)..<count { samples[i] *= max(0, Float(total - done - i)) / Float(fall) }
            }
            done += count
            if out.count < count { out = [Float](repeating: 0, count: count) }
            // Sans correction, le limiteur reste neutre et ne coûte presque rien.
            let made = Int(moonii_gain_run(limiter, samples, Int32(count), &out))
            try out.withUnsafeBufferPointer { try encoder.encode([$0.baseAddress!], frames: made) }
        }
        let made = Int(moonii_gain_flush(limiter, &out))
        try out.withUnsafeBufferPointer { try encoder.encode([$0.baseAddress!], frames: made) }
        try encoder.finish()
        progress(1)
    }
}
