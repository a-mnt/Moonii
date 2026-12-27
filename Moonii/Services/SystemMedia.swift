import AppKit
import AVFoundation
import ImageIO
import MooniiCore

/// Images, son et voix avec les outils de macOS.
struct SystemMedia: PackMedia {
    /// Débit des MP3 convertis, en kbit/s.
    var kbps = AudioQuality.standard.kbps
    /// Vitesse de lecture des annonces, en mots par minute.
    var pace = SpeechPace.normal

    // MARK: Images

    private static func decode(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw MooniiError("Une image de ce pack est illisible.")
        }
        return image
    }

    private static func canvas(_ width: Int, _ height: Int) throws -> CGContext {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw MooniiError("Une image n'a pas pu être dessinée.")
        }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    private static func png(_ context: CGContext) throws -> Data {
        guard let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw MooniiError("Une image n'a pas pu être enregistrée.")
        }
        return data
    }

    func image(_ data: Data, _ size: ImageSize) throws -> RGBImage {
        let source = try Self.decode(data)
        var width = 320, height = 240
        if size == .thumbnail {
            let scale = min(1, 104 / Double(max(source.width, source.height)))
            width = max(1, Int((Double(source.width) * scale).rounded()))
            height = max(1, Int((Double(source.height) * scale).rounded()))
        }
        let context = try Self.canvas(width, height)
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let raw = context.data?.assumingMemoryBound(to: UInt8.self) else { throw MooniiError("Une image n'a pas pu être lue.") }
        var pixels = [UInt8]()
        pixels.reserveCapacity(width * height * 3)
        for i in 0..<width * height { pixels.append(raw[i * 4]); pixels.append(raw[i * 4 + 1]); pixels.append(raw[i * 4 + 2]) }
        return RGBImage(width: width, height: height, pixels: pixels)
    }

    /// Dessine du texte centré, à la plus grande taille qui tient dans `box`.
    private static func draw(_ text: String, in box: CGRect, from largest: CGFloat, _ context: CGContext) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineSpacing = 4
        var size = largest
        var string = NSAttributedString(string: text)
        var bounds = CGRect.zero
        while true {
            let font = NSFont(name: "Arial-BoldMT", size: size) ?? NSFont.boldSystemFont(ofSize: size)
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white, .paragraphStyle: style]
            string = NSAttributedString(string: text, attributes: attributes)
            bounds = string.boundingRect(with: CGSize(width: box.width, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            let widest = text.split(separator: " ").map { NSAttributedString(string: String($0), attributes: attributes).size().width }.max() ?? 0
            if size <= 9 || (bounds.height <= box.height && widest <= box.width) { break }
            size -= 1
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let height = min(box.height, bounds.height)
        string.draw(with: CGRect(x: box.minX, y: box.midY - height / 2, width: box.width, height: height),
                    options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        NSGraphicsContext.restoreGraphicsState()
    }

    func titleScreen(_ text: String) throws -> Data {
        let context = try Self.canvas(320, 240)
        Self.draw(text, in: CGRect(x: 12, y: 14, width: 296, height: 212), from: 40, context)
        return try Self.png(context)
    }

    private static func coverContext(_ cover: Data) throws -> CGContext {
        let context = try canvas(320, 240)
        let image = try decode(cover)
        let square = CGRect(x: 40, y: 0, width: 240, height: 240)
        let scale = max(240 / CGFloat(image.width), 240 / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.saveGState()
        context.clip(to: square)
        context.draw(image, in: CGRect(x: square.midX - size.width / 2, y: square.midY - size.height / 2, width: size.width, height: size.height))
        context.restoreGState()
        return context
    }

    func coverScreen(cover: Data?, title: String) throws -> Data {
        guard let cover, let context = try? Self.coverContext(cover) else { return try titleScreen(title) }
        return try Self.png(context)
    }

    func numberScreen(cover: Data?, title: String, label: String) throws -> Data {
        var context = try Self.canvas(320, 240)
        if let cover, let drawn = try? Self.coverContext(cover) { context = drawn }
        let frame = CGRect(x: 56, y: 42, width: 208, height: 156)
        let path = CGPath(roundedRect: frame, cornerWidth: 24, cornerHeight: 24, transform: nil)
        context.addPath(path)
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fillPath()
        context.addPath(path)
        context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.setLineWidth(5)
        context.strokePath()
        Self.draw(label, in: frame.insetBy(dx: 14, dy: 20), from: 76, context)
        return try Self.png(context)
    }

    func thumbnail(cover: Data?, title: String) throws -> Data {
        guard let cover, let image = try? Self.decode(cover) else { return try titleScreen(title) }
        let scale = min(1, 768 / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        let context = try Self.canvas(width, height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return try Self.png(context)
    }

    // MARK: Son

    /// Durée d'un fichier audio. Lève une erreur s'il est illisible.
    static func duration(_ url: URL) throws -> TimeInterval {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0 else {
            throw MooniiError("« \(url.deletingPathExtension().lastPathComponent) » n'est pas un fichier audio lisible.")
        }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    func audio(from source: URL, to target: URL, control: TransferControl, progress: (Double) -> Void) throws {
        do { try native(from: source, to: target, control: control, progress: progress) } catch let error where !(error is CancellationError) {
            // macOS bute parfois sur la fin d'un MP3 sain (OSStatus -39) : on le reprend en entier avec le décodeur de LAME.
            guard source.pathExtension.lowercased() == "mp3" else { throw error }
            let bytes = Array(try Data(contentsOf: source)), seconds = (try? Self.duration(source)) ?? 0
            let rate = MP3File.bitrate(target: kbps, sourceBytes: MP3File.audioRange(bytes).count, seconds: seconds)
            try MP3Decoder.convert(source, to: target, kbps: rate, control: control, progress: progress)
        }
    }

    private func native(from source: URL, to target: URL, control: TransferControl, progress: (Double) -> Void) throws {
        let file = try AVAudioFile(forReading: source)
        let format = file.processingFormat
        guard file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_768) else {
            throw MooniiError("Ce fichier audio est vide ou illisible.")
        }
        let channels = min(2, Int(format.channelCount))
        var rate = kbps
        if source.pathExtension.lowercased() == "mp3" {
            let bytes = Array(try Data(contentsOf: source)), sound = MP3File.audioRange(bytes)
            let seconds = Double(file.length) / format.sampleRate
            // Déjà au bon format et assez léger : recopié tel quel, sans perte.
            if MP3File.isDeviceReady(bytes), Double(sound.count) * 8 / 1000 <= seconds * Double(kbps) * 1.02 {
                try Data(bytes[sound]).write(to: target)
                return progress(1)
            }
            rate = MP3File.bitrate(target: kbps, sourceBytes: sound.count, seconds: seconds)
        }
        let encoder = try MP3Encoder(to: target, sampleRate: Int(format.sampleRate), channels: channels, kbps: rate)
        while file.framePosition < file.length {
            try control.checkpoint()
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let data = buffer.floatChannelData else { break }
            try encoder.encode((0..<channels).map { UnsafePointer(data[$0]) }, frames: Int(buffer.frameLength))
            progress(min(1, Double(file.framePosition) / Double(file.length)))
        }
        try encoder.finish()
        progress(1)
    }

    // MARK: Voix

    func announce(_ text: String, voice: String, to target: URL) throws -> Bool {
        let spoken = target.deletingPathExtension().appendingPathExtension("aiff")
        defer { try? FileManager.default.removeItem(at: spoken) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = Voices.selection(voice) + pace.arguments + ["-o", spoken.path, "--", text]
        say.standardError = FileHandle.nullDevice
        try say.run()
        say.waitUntilExit()
        guard say.terminationStatus == 0 else { return false }
        try audio(from: spoken, to: target, control: TransferControl()) { _ in }
        return true
    }
}

/// Vitesse des annonces vocales.
enum SpeechPace: String, Codable, CaseIterable, Identifiable, Sendable {
    case slow = "Lente", normal = "Normale", fast = "Rapide"
    var id: String { rawValue }
    /// Sans précision, macOS garde la vitesse propre à la voix.
    var arguments: [String] {
        switch self {
        case .slow: ["-r", "135"]
        case .normal: []
        case .fast: ["-r", "210"]
        }
    }
    static var saved: SpeechPace {
        get { UserDefaults.standard.string(forKey: "vitesse.voix").flatMap(SpeechPace.init) ?? .normal }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "vitesse.voix") }
    }
}

/// Voix françaises installées sur ce Mac.
@MainActor
final class Voices {
    static let shared = Voices()
    /// Voix choisie dans les réglages de macOS. C'est le seul accès aux voix de Siri, absentes de la liste.
    nonisolated static let system = ""

    nonisolated static func selection(_ voice: String) -> [String] { voice == system ? [] : ["-v", voice] }

    let names: [String]
    private var player: Process?

    private init() {
        let say = Process(), pipe = Pipe()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "?"]
        say.standardOutput = pipe
        try? say.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        // macOS cite parfois deux fois la même voix, par exemple en version compacte et améliorée.
        var known = Set<String>()
        names = text.split(separator: "\n").compactMap { line -> String? in
            guard let range = line.range(of: #"\s+fr_[A-Z]{2}\s+#"#, options: .regularExpression) else { return nil }
            return String(line[..<range.lowerBound])
        }.filter { known.insert($0).inserted }
    }

    /// Dernier choix, s'il existe encore sur ce Mac. nil : petit son, sans voix.
    var preferred: String? {
        guard let saved = UserDefaults.standard.string(forKey: "voix") else { return names.first { $0.hasPrefix("Thomas") } ?? names.first }
        if saved == "aucune" { return nil }
        return saved == Self.system || names.contains(saved) ? saved : names.first
    }
    func remember(_ voice: String?) { UserDefaults.standard.set(voice ?? "aucune", forKey: "voix") }

    func quiet() {
        player?.terminate()
        player = nil
    }

    func preview(_ text: String, voice: String, pace: SpeechPace = .saved) {
        quiet()
        AudioPlayer.shared.stop()
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = Voices.selection(voice) + pace.arguments + ["--", text]
        try? say.run()
        player = say
    }
}
