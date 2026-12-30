import AVFoundation
import MooniiCore
import Observation

/// Lecteur d'écoute des pages de création : une seule piste à la fois.
@MainActor @Observable
final class AudioPlayer {
    static let shared = AudioPlayer()

    /// Ligne en cours d'écoute, même en pause.
    private(set) var current: String?
    private(set) var title = ""
    private(set) var playing = false
    private(set) var loading = false
    private(set) var problem: String?
    private(set) var position: TimeInterval = 0
    private(set) var length: TimeInterval = 0
    /// Vrai pendant que le curseur est tenu : la lecture ne le déplace plus.
    private var seeking = false
    private var player: AVPlayer?
    private var watch: Task<Void, Never>?
    /// Partie du fichier à écouter. Le curseur compte à partir de son début.
    private var clip = SoundClip()
    private var from: TimeInterval { clip.from + clip.head }

    /// Lance la piste, ou bascule entre pause et lecture si c'est déjà la sienne.
    func toggle(_ id: String, title: String, url: URL, length: TimeInterval?, clip: SoundClip? = nil) {
        guard current == id, problem == nil else { return start(id, title: title, url: url, length: length, clip: clip ?? SoundClip()) }
        resume()
    }

    /// Bascule entre pause et lecture.
    func resume() {
        guard let player else { return }
        if playing { player.pause() } else {
            Voices.shared.quiet()
            player.play()
        }
        playing.toggle()
        if !playing { loading = false }
    }

    private func start(_ id: String, title: String, url: URL, length: TimeInterval?, clip: SoundClip) {
        stop()
        Voices.shared.quiet()
        let player = AVPlayer(url: url)
        self.player = player
        current = id
        self.title = title
        self.length = length ?? 0
        self.clip = clip
        playing = true
        loading = !url.isFileURL
        if from > 0 { player.seek(to: CMTime(seconds: from, preferredTimescale: 600)) }
        player.play()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self else { return }
                self.refresh()
            }
        }
    }

    func stop() {
        watch?.cancel()
        watch = nil
        player?.pause()
        player = nil
        current = nil
        title = ""
        playing = false
        loading = false
        problem = nil
        seeking = false
        position = 0
        length = 0
        clip = SoundClip()
    }

    /// Écoute à partir de cet endroit.
    func jump(to seconds: TimeInterval) {
        position = max(0, seconds)
        seek(holding: false)
        if !playing { resume() }
    }

    /// Déplacement du curseur : le son ne saute qu'au relâchement.
    func drag(to seconds: TimeInterval) { position = seconds }
    func seek(holding: Bool) {
        seeking = true
        guard !holding, let player else { return }
        player.seek(to: CMTime(seconds: from + position, preferredTimescale: 600)) { [weak self] _ in
            Task { @MainActor in self?.seeking = false }
        }
    }

    private func refresh() {
        guard let player, let item = player.currentItem, problem == nil else { return }
        if item.status == .failed {
            player.pause()
            playing = false
            loading = false
            problem = "Cette piste ne peut pas être lue."
            return
        }
        let total = item.duration.seconds
        let end = total.isFinite && total > 0 ? clip.range(in: total)?.end ?? total : nil
        if let end, length != end - from { length = max(0, end - from) }
        let now = player.currentTime().seconds
        if !seeking, now.isFinite { position = max(0, now - from) }
        guard playing else { return }
        loading = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        // Fin de la partie gardée, avant celle du fichier.
        if let end, end < total - 0.3, now >= end, !seeking {
            player.pause()
            playing = false
            player.seek(to: CMTime(seconds: from, preferredTimescale: 600))
            position = 0
            return
        }
        // Arrêt sans demande de notre part : fin de la piste, ou pause au clavier.
        if item.status == .readyToPlay, player.timeControlStatus == .paused, !seeking {
            playing = false
            if total.isFinite, now >= total - 0.5 {
                player.seek(to: CMTime(seconds: from, preferredTimescale: 600))
                position = 0
            }
        }
    }
}
