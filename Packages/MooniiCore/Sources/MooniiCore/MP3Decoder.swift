import CLame
import Foundation

/// Décodage de secours, quand macOS n'arrive pas au bout d'un MP3 pourtant sain.
public enum MP3Decoder {
    /// Les tables du décodeur sont communes : une seule préparation à la fois.
    private static let setup = NSLock()

    /// Convertit un MP3 en MP3 mono 44,1 kHz sans passer par macOS. Lève une erreur si une partie notable est illisible.
    public static func convert(_ source: URL, to target: URL, kbps: Int, control: TransferControl, progress: (Double) -> Void) throws {
        let bytes = Array(try Data(contentsOf: source)), range = MP3File.audioRange(bytes)
        setup.lock()
        let started = hip_decode_init()
        setup.unlock()
        guard let hip = started else { throw MooniiError("Le décodeur MP3 n'a pas pu démarrer.") }
        defer { hip_decode_exit(hip) }
        hip_set_errorf(hip, nil); hip_set_debugf(hip, nil); hip_set_msgf(hip, nil)

        var encoder: MP3Encoder?
        var left = [Int16](repeating: 0, count: 4608), right = left
        var plane = [Float](repeating: 0, count: 4608), other = plane
        var header = mp3data_struct()
        var position = range.lowerBound, used = 0, heard = 0.0
        while position < range.upperBound {
            try control.checkpoint()
            let size = min(4096, range.upperBound - position)
            var input = Array(bytes[position..<position + size]), length = size
            position += size
            while true {
                let count = Int(hip_decode1_headers(hip, &input, length, &left, &right, &header))
                length = 0
                // Trame abîmée : le décodeur se recale sur la suivante.
                if count < 0 { break }
                if count == 0 { break }
                let stereo = header.stereo == 2
                if encoder == nil { encoder = try MP3Encoder(to: target, sampleRate: Int(header.samplerate), channels: stereo ? 2 : 1, kbps: kbps) }
                for i in 0..<count { plane[i] = Float(left[i]) / 32768; other[i] = Float(right[i]) / 32768 }
                try plane.withUnsafeBufferPointer { a in
                    try other.withUnsafeBufferPointer { b in
                        try encoder?.encode(stereo ? [a.baseAddress!, b.baseAddress!] : [a.baseAddress!], frames: count)
                    }
                }
                heard += Double(count) / Double(max(1, header.samplerate)) * Double(header.bitrate) * 125
            }
            used += size
            progress(Double(used) / Double(max(1, range.count)))
        }
        // Octets réellement décodés : il ne doit presque rien manquer.
        guard let encoder, heard >= Double(range.count) * 0.95 else { throw MooniiError("Ce fichier MP3 est trop abîmé pour être lu.") }
        try encoder.finish()
        progress(1)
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
