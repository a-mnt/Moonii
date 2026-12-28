import AVFoundation
import MooniiCore
import SwiftUI

/// Lecture d'un pack étape par étape, avec les mêmes boutons que la boîte.
@MainActor @Observable
final class TryPlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var step: PackWalk.Step?
    private(set) var problem: String?
    private(set) var playing = false
    private(set) var position: TimeInterval = 0
    private(set) var length: TimeInterval = 0
    @ObservationIgnored private var walk: PackWalk?
    @ObservationIgnored private var sound: AVAudioPlayer?

    func open(_ url: URL) {
        AudioPlayer.shared.stop()
        do {
            walk = try PackWalk(url)
            show()
        } catch { problem = error.localizedDescription }
    }

    func perform(_ action: (PackWalk) -> Void) {
        guard let walk else { return }
        action(walk)
        show()
    }

    private func show() {
        sound?.stop()
        sound = nil
        playing = false
        position = 0
        length = 0
        guard let next = walk?.step else { return }
        step = next
        guard let data = next.sound else { return }
        let hint: AVFileType = next.soundType.lowercased() == "wav" ? .wav : .mp3
        guard let player = (try? AVAudioPlayer(data: data)) ?? (try? AVAudioPlayer(data: data, fileTypeHint: hint.rawValue)) else { return }
        player.delegate = self
        sound = player
        length = player.duration
        playing = player.play()
    }

    func togglePlay() {
        guard let sound else { return }
        if playing { sound.pause() } else { sound.play() }
        playing.toggle()
    }
    /// Avance vers la fin du son, pour vérifier l'enchaînement sans tout écouter.
    func nearEnd() {
        guard let sound else { return }
        sound.currentTime = max(0, sound.duration - 4)
        if !playing { togglePlay() }
    }
    func refresh() { position = sound?.currentTime ?? 0 }
    func stop() { sound?.stop(); sound = nil; playing = false }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let ended = ObjectIdentifier(player)
        Task { @MainActor in
            guard let sound = self.sound, ObjectIdentifier(sound) == ended else { return }
            self.playing = false
            if self.step?.autoplay == true { self.perform { $0.finished() } }
        }
    }
}

struct TryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let pack: PackInfo
    @State private var player = TryPlayer()

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Essayer « \(model.title(pack)) »").font(.ui(20, .bold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                    Text("Les écrans et les annonces, comme sur la boîte.").foregroundStyle(Palette.muted)
                }
                Spacer()
                Button("Fermer") { dismiss() }.buttonStyle(SoftButton(fill: .white)).keyboardShortcut(.cancelAction)
            }
            if let problem = player.problem {
                Text(problem).foregroundStyle(Palette.danger).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                box
                controls
            }
        }
        .padding(22)
        .sheetSize(560, 600)
        .font(.ui(13))
        .foregroundStyle(Palette.ink)
        .tint(Palette.strong)
        .background(Palette.soft)
        .preferredColorScheme(.light)
        .task {
            player.open(pack.id)
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                player.refresh()
            }
        }
        .onDisappear { player.stop() }
    }

    private var box: some View {
        VStack(spacing: 10) {
            ZStack {
                Color.black
                if let image = player.step?.image.flatMap(PlatformImage.init(data:)) { Image(platform: image).resizable() } else {
                    Image(systemName: "speaker.wave.2.fill").font(.ui(44)).foregroundStyle(Palette.lamp)
                }
            }
            .frame(width: Machine.isPhone ? 280 : 320, height: Machine.isPhone ? 210 : 240)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityLabel("Écran : " + (player.step?.name ?? ""))
            Text(player.step?.name ?? "").fontWeight(.semibold).lineLimit(1).foregroundStyle(.white)
            Text(details).foregroundStyle(Palette.pale).monospacedDigit()
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var details: String {
        guard let step = player.step else { return "" }
        let place = step.count > 1 ? "\(step.position) sur \(step.count), " : ""
        return place + Format.duration(player.position) + " / " + Format.duration(player.length)
    }

    private var controls: some View {
        let step = player.step
        return VStack(spacing: 12) {
            HStack(spacing: 14) {
                RoundIcon(symbol: "house.fill", label: "Maison : revenir en arrière", fill: .white, size: 44) { player.perform { $0.home() } }
                    .disabled(step?.home != true)
                RoundIcon(symbol: "chevron.left", label: "Tourner la molette vers la gauche", fill: .white, size: 44) { player.perform { $0.turn(-1) } }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled(step?.wheel != true)
                RoundIcon(symbol: "checkmark", label: "OK : choisir", fill: Palette.lamp, size: 56) { player.perform { $0.ok() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(step?.ok != true)
                RoundIcon(symbol: "chevron.right", label: "Tourner la molette vers la droite", fill: .white, size: 44) { player.perform { $0.turn(1) } }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled(step?.wheel != true)
                RoundIcon(symbol: player.playing ? "pause.fill" : "play.fill", label: player.playing ? "Pause" : "Lecture", fill: .white, size: 44) { player.togglePlay() }
            }
            HStack(spacing: 10) {
                Button("Revenir à la pochette") { player.perform { $0.restart() } }
                Button("Aller à la fin du son") { player.nearEnd() }.disabled(player.length < 6)
            }
            .buttonStyle(SoftButton(fill: .white))
        }
    }
}

/// Nom d'une histoire sur le Mac.
struct RenameView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: Renaming
    @State private var name = ""

    private func save() { model.rename(item.id, name); dismiss() }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Renommer").font(.ui(20, .bold)).accessibilityAddTraits(.isHeader)
            TextField("Nom", text: $name).modifier(FieldStyle()).onSubmit(save)
            Text("Ce nom sert seulement dans Moonii. L'écran et l'annonce de la boîte ne changent pas : pour les refaire, utilisez Modifier dans l'audiothèque. Laissez vide pour retrouver le nom d'origine.")
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(SoftButton(fill: .white)).keyboardShortcut(.cancelAction)
                Button("Renommer", action: save).buttonStyle(LampButton()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .sheetSize(440)
        .font(.ui(13))
        .foregroundStyle(Palette.ink)
        .background(Palette.soft)
        .preferredColorScheme(.light)
        .onAppear { name = item.title }
    }
}

/// Nom d'un dossier de l'audiothèque.
struct FolderNameView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: FolderNaming
    @State private var name = ""

    private var blank: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private func save() {
        guard !blank else { return }
        model.name(item, name)
        dismiss()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(item.folder == nil ? "Nouveau dossier" : "Renommer le dossier").font(.ui(20, .bold)).accessibilityAddTraits(.isHeader)
            TextField("Nom du dossier", text: $name).modifier(FieldStyle()).onSubmit(save)
            Text(item.packs.isEmpty ? "Les dossiers rangent l'audiothèque de Moonii. Ils n'apparaissent pas sur la boîte."
                 : (item.packs.count == 1 ? "« \(model.title(item.packs[0])) » y sera rangé." : "\(item.packs.count) packs y seront rangés."))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(SoftButton(fill: .white)).keyboardShortcut(.cancelAction)
                Button(item.folder == nil ? "Créer" : "Renommer", action: save).buttonStyle(LampButton()).keyboardShortcut(.defaultAction).disabled(blank)
            }
        }
        .padding(22)
        .sheetSize(440)
        .font(.ui(13))
        .foregroundStyle(Palette.ink)
        .background(Palette.soft)
        .preferredColorScheme(.light)
        .onAppear { name = item.folder?.name ?? "" }
    }
}
