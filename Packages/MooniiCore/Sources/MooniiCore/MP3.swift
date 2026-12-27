import CLame
import Foundation

public enum MP3File {
    /// Octets audio seuls, sans étiquettes ID3 ni APE.
    public static func audioRange(_ d: [UInt8]) -> Range<Int> {
        var start = 0, end = d.count
        while start + 10 <= end, d[start] == 0x49, d[start + 1] == 0x44, d[start + 2] == 0x33 {
            let size = d[start + 6..<start + 10].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
            start = min(end, start + 10 + size + (d[start + 5] & 0x10 != 0 ? 10 : 0))
        }
        if end - start >= 128, d[end - 128] == 0x54, d[end - 127] == 0x41, d[end - 126] == 0x47 { end -= 128 }
        if end - start >= 32, Array(d[end - 32..<end - 24]) == Array("APETAGEX".utf8) {
            let size = d.le32(end - 20) + (d[end - 9] & 0x80 != 0 ? 32 : 0)
            if size <= end - start { end -= size }
        }
        return start..<end
    }

    public struct Info: Equatable { public var sampleRate: Int; public var mono: Bool }

    /// Lit la première trame MPEG Layer III suivie d'une seconde trame cohérente.
    public static func info(_ d: [UInt8]) -> Info? {
        let range = audioRange(d)
        var i = range.lowerBound
        let limit = min(range.upperBound - 4, i + 65_536)
        while i < limit {
            if let a = frame(d, i), i + a.length + 4 > range.upperBound || frame(d, i + a.length)?.info.sampleRate == a.info.sampleRate {
                return a.info
            }
            i += 1
        }
        return nil
    }

    private static func frame(_ d: [UInt8], _ i: Int) -> (info: Info, length: Int)? {
        guard i + 4 <= d.count, d[i] == 0xFF, d[i + 1] & 0xE0 == 0xE0 else { return nil }
        let version = Int(d[i + 1] >> 3 & 3), layer = d[i + 1] >> 1 & 3
        let rateIndex = Int(d[i + 2] >> 2 & 3), bitIndex = Int(d[i + 2] >> 4)
        guard version != 1, layer == 1, rateIndex < 3, bitIndex > 0, bitIndex < 15 else { return nil }
        let base = [44100, 48000, 32000][rateIndex]
        let rate = version == 3 ? base : version == 2 ? base / 2 : base / 4
        let v1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
        let v2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
        let kbps = version == 3 ? v1[bitIndex] : v2[bitIndex]
        let length = (version == 3 ? 144 : 72) * kbps * 1000 / rate + Int(d[i + 2] >> 1 & 1)
        return (Info(sampleRate: rate, mono: d[i + 3] >> 6 == 3), length)
    }

    /// Débit de conversion : le niveau demandé, sans jamais dépasser celui du fichier d'origine.
    public static func bitrate(target: Int, sourceBytes: Int, seconds: Double) -> Int {
        guard seconds > 0, sourceBytes > 0 else { return target }
        let source = Double(sourceBytes) * 8 / 1000 / seconds
        let steps = [32, 40, 48, 56, 64, 80, 96, 112, 128]
        return min(target, steps.first { Double($0) >= source * 0.98 } ?? target)
    }

    /// Même règle que Lunii.QT : MP3 mono à 44,1 kHz au moins.
    public static func isDeviceReady(_ d: [UInt8]) -> Bool {
        guard let i = info(d) else { return false }
        return i.mono && i.sampleRate >= 44100
    }
}

/// Encode du PCM flottant en MP3 mono 44,1 kHz, sans étiquette ni en-tête Xing.
public final class MP3Encoder {
    private let flags: lame_t
    private let output: FileHandle
    private var buffer = [UInt8]()
    private let channels: Int

    public init(to url: URL, sampleRate: Int, channels: Int, kbps: Int = 96) throws {
        guard let flags = lame_init() else { throw MooniiError("L'encodeur MP3 n'a pas pu démarrer.") }
        self.flags = flags
        self.channels = channels
        _ = FileManager.default.createFile(atPath: url.path, contents: nil)
        output = try FileHandle(forWritingTo: url)
        lame_set_in_samplerate(flags, Int32(sampleRate))
        lame_set_out_samplerate(flags, 44100)
        lame_set_num_channels(flags, Int32(min(channels, 2)))
        lame_set_mode(flags, MONO)
        lame_set_brate(flags, Int32(kbps))
        lame_set_VBR(flags, vbr_off)
        lame_set_bWriteVbrTag(flags, 0)
        lame_set_write_id3tag_automatic(flags, 0)
        guard lame_init_params(flags) >= 0 else { throw MooniiError("Format audio refusé par l'encodeur MP3.") }
    }

    deinit { lame_close(flags); try? output.close() }

    /// Un tableau de `frames` échantillons par canal, valeurs entre -1 et 1.
    public func encode(_ planes: [UnsafePointer<Float>], frames: Int) throws {
        guard frames > 0, let left = planes.first else { return }
        let needed = frames * 6 + 16_384
        if buffer.count < needed { buffer = [UInt8](repeating: 0, count: needed) }
        let written = lame_encode_buffer_ieee_float(flags, left, planes.count > 1 ? planes[1] : left,
                                                    Int32(frames), &buffer, Int32(buffer.count))
        guard written >= 0 else { throw MooniiError("L'encodage MP3 a échoué (code \(written)).") }
        if written > 0 { try output.write(contentsOf: Data(buffer[0..<Int(written)])) }
    }

    public func finish() throws {
        if buffer.count < 16_384 { buffer = [UInt8](repeating: 0, count: 16_384) }
        let written = lame_encode_flush(flags, &buffer, Int32(buffer.count))
        if written > 0 { try output.write(contentsOf: Data(buffer[0..<Int(written)])) }
        try output.synchronize()
    }

    /// Petit son joué à la place de l'annonce vocale.
    public static func ding(to url: URL, frequency: Double) throws {
        let rate = 44100.0, count = Int(rate * 0.65)
        let samples = (0..<count).map { i -> Float in
            let t = Double(i) / rate
            let envelope = min(1, t / 0.015) * (t < 0.05 ? 1 : max(0, 1 - (t - 0.05) / 0.6))
            return Float(sin(2 * .pi * frequency * t) * envelope * 0.125)
        }
        let encoder = try MP3Encoder(to: url, sampleRate: 44100, channels: 1)
        try samples.withUnsafeBufferPointer { try encoder.encode([$0.baseAddress!], frames: count) }
        try encoder.finish()
    }
}
