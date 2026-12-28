import AVFoundation
import MooniiCore
import Observation

/// Sur iPad, le système doit savoir si l'app écoute ou enregistre. Sans cela, le bouton Silence couperait l'écoute.
@MainActor
enum Sound {
    static func record(_ on: Bool) throws {
        #if !canImport(AppKit)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(on ? .playAndRecord : .playback, mode: .default, options: on ? [.defaultToSpeaker] : [])
        if on { try session.setActive(true) }
        #endif
    }
}

/// Enregistrement d'une annonce au micro.
@MainActor @Observable
final class Recorder {
    static let shared = Recorder()
    /// Annonce en cours d'enregistrement.
    private(set) var current: String?
    private(set) var problem: String?
    @ObservationIgnored private var recorder: AVAudioRecorder?

    func start(_ id: String) async {
        cancel()
        problem = nil
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            problem = Machine.isTouch ? "Autorisez Moonii dans Réglages, Confidentialité et sécurité, Microphone."
                : "Autorisez Moonii dans Réglages Système, Confidentialité et sécurité, Microphone."
            return
        }
        AudioPlayer.shared.stop()
        Voices.shared.quiet()
        let folder = Storage.editing.appendingPathComponent("annonce-" + UUID().uuidString)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                                       AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue]
        do {
            try Sound.record(true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let new = try AVAudioRecorder(url: folder.appendingPathComponent("annonce.m4a"), settings: settings)
            // Une annonce est courte : l'arrêt au bout d'une minute évite un oubli.
            guard new.record(forDuration: 60) else { throw MooniiError("Le micro ne répond pas.") }
            recorder = new
            current = id
        } catch {
            problem = error.localizedDescription
            try? Sound.record(false)
        }
    }

    /// Termine et rend le fichier, ou nil s'il est trop court pour être utile.
    func stop() -> URL? {
        guard let recorder else { return nil }
        let url = recorder.url
        recorder.stop()
        self.recorder = nil
        current = nil
        try? Sound.record(false)
        guard let seconds = try? SystemMedia.duration(url), seconds > 0.3 else {
            problem = "L'enregistrement est trop court. Recommencez."
            return nil
        }
        return url
    }

    func cancel() {
        guard let recorder else { return }
        recorder.stop()
        try? FileManager.default.removeItem(at: recorder.url.deletingLastPathComponent())
        self.recorder = nil
        current = nil
        try? Sound.record(false)
    }
}
