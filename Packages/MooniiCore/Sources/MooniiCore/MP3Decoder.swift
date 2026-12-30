import CLame
import Foundation

/// Décodage de secours, quand macOS n'arrive pas au bout d'un MP3 pourtant sain.
public enum MP3Decoder {
    /// Les tables du décodeur sont communes : une seule préparation à la fois.
    private static let setup = NSLock()

    /// Convertit un MP3 en MP3 mono 44,1 kHz sans passer par macOS. Lève une erreur si une partie notable est illisible.
    public static func convert(_ source: URL, to target: URL, kbps: Int, control: TransferControl, progress: (Double) -> Void) throws {
        var encoder: MP3Encoder?
        try decode(Array(try Data(contentsOf: source)), control: control, progress: progress) { planes, frames, rate in
            if encoder == nil { encoder = try MP3Encoder(to: target, sampleRate: rate, channels: planes.count, kbps: kbps) }
            try encoder?.encode(planes, frames: frames)
            return true
        }
        try encoder?.finish()
        progress(1)
    }

    /// Lit un MP3 morceau par morceau, jusqu'à ce que `each` renvoie false.
    static func decode(_ bytes: [UInt8], control: TransferControl, progress: (Double) -> Void = { _ in },
                       _ each: ([UnsafePointer<Float>], Int, Int) throws -> Bool) throws {
        let range = MP3File.audioRange(bytes)
        setup.lock()
        let started = hip_decode_init()
        setup.unlock()
        guard let hip = started else { throw MooniiError("Le décodeur MP3 n'a pas pu démarrer.") }
        defer { hip_decode_exit(hip) }
        hip_set_errorf(hip, nil); hip_set_debugf(hip, nil); hip_set_msgf(hip, nil)

        var left = [Int16](repeating: 0, count: 4608), right = left
        var plane = [Float](repeating: 0, count: 4608), other = plane
        var header = mp3data_struct()
        var position = range.lowerBound, used = 0, heard = 0.0
        while position < range.upperBound {
            try control.checkpoint()
            let size = min(4096, range.upperBound - position)
            var input = Array(bytes[position..<position + size]), length = size, idle = 0
            position += size
            while true {
                let count = Int(hip_decode1_headers(hip, &input, length, &left, &right, &header))
                length = 0
                // Trame abîmée : le décodeur se recale sur la suivante.
                if count < 0 { break }
                // Un premier zéro peut n'être qu'un en-tête lu : sans insister, la fin du fichier resterait dans le décodeur.
                if count == 0 { idle += 1; if idle > 1 { break }; continue }
                idle = 0
                let stereo = header.stereo == 2
                for i in 0..<count { plane[i] = Float(left[i]) / 32768; other[i] = Float(right[i]) / 32768 }
                let more = try plane.withUnsafeBufferPointer { a in
                    try other.withUnsafeBufferPointer { b in
                        try each(stereo ? [a.baseAddress!, b.baseAddress!] : [a.baseAddress!], count, Int(header.samplerate))
                    }
                }
                guard more else { return }
                heard += Double(count) / Double(max(1, header.samplerate)) * Double(header.bitrate) * 125
            }
            used += size
            progress(Double(used) / Double(max(1, range.count)))
        }
        // Octets réellement décodés : il ne doit presque rien manquer.
        guard heard > 0, heard >= Double(range.count) * 0.95 else { throw MooniiError("Ce fichier MP3 est trop abîmé pour être lu.") }
    }
}

/// MP3 lu par le décodeur de LAME.
public final class MP3Source: PCMSource {
    private let bytes: [UInt8], control: TransferControl
    public let rate: Double, length: TimeInterval

    public init(_ url: URL, control: TransferControl) throws {
        bytes = Array(try Data(contentsOf: url))
        self.control = control
        var frames = 0, found = 0
        try MP3Decoder.decode(bytes, control: control) { _, count, rate in frames += count; found = rate; return true }
        rate = Double(found)
        length = Double(frames) / Double(max(1, found))
    }

    public func read(from start: TimeInterval, _ each: ([UnsafePointer<Float>], Int) throws -> Bool) throws {
        var skip = Int((start * rate).rounded())
        try MP3Decoder.decode(bytes, control: control) { planes, count, _ in
            if skip >= count { skip -= count; return true }
            let offset = skip
            skip = 0
            return try each(planes.map { $0 + offset }, count - offset)
        }
    }
}

/// Noms de fichiers dont les accents ont été perdus lors d'une copie entre systèmes (« d‚but » pour « début »).
public enum FileName {
    private static let accents: [Character: Character] = [
        "‚": "é", "Š": "è", "ˆ": "ê", "‡": "ç", "ƒ": "â", "Œ": "î", "‹": "ï", "‰": "ë", "\u{90}": "É",
        "…": "à", "“": "ô", "–": "û", "—": "ù",
    ]
    public static func repaired(_ name: String) -> String {
        // Ces signes collés à une lettre des deux côtés n'existent pas en français : ils trahissent le problème.
        guard name.range(of: #"\p{L}[‚‡ˆƒ]\p{L}|^[‚‡]\p{L}|\p{L}‚(?=[ .]|$)"#, options: .regularExpression) != nil else { return name }
        let letters = Array(name)
        return String(letters.enumerated().map { i, c -> Character in
            guard let fixed = accents[c] else { return c }
            // Tirets, guillemets et points de suspension sont légitimes hors d'un mot.
            if "…“–—".contains(c) {
                guard i > 0, letters[i - 1].isLetter, i + 1 < letters.count || c == "…" , i + 1 >= letters.count || letters[i + 1].isLetter else { return c }
            }
            return fixed
        })
    }
}
