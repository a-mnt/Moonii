import MooniiCore
import SwiftUI

enum CutText {
    /// « 1:05 ».
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded())), rest = s % 60
        return "\(s / 60):" + (rest < 10 ? "0" : "") + "\(rest)"
    }
    static func of(_ cut: SoundClip) -> String {
        var parts: [String] = []
        if cut.head > 0 { parts.append(clock(cut.head) + " en moins au début") }
        if cut.tail > 0 { parts.append(clock(cut.tail) + " en moins à la fin") }
        return parts.isEmpty ? "rien n'est coupé" : parts.joined(separator: ", ")
    }
}

/// Ouvre la coupe d'une seule ligne.
struct CutButton: View {
    let draft: PackDraft
    let id: String
    var body: some View {
        RoundIcon(symbol: "scissors", label: draft.cut(id).isEmpty ? "Couper le début et la fin" : "Coupe : " + CutText.of(draft.cut(id)),
                  fill: draft.cuts[id] == nil ? Palette.soft : Palette.lamp) { draft.trimming = Trimming(line: id) }
    }
}

/// Règle la coupe à l'oreille, pour toutes les histoires ou une seule.
struct TrimSheet: View {
    @Bindable var draft: PackDraft
    let line: String?
    @Environment(\.dismiss) private var dismiss
    /// Histoire écoutée.
    @State private var heard = ""
    private var player: AudioPlayer { AudioPlayer.shared }
    private static let listening = "coupe"

    private var track: Track? { draft.tracks.first { $0.id == heard } ?? draft.tracks.first }
    private var cut: SoundClip { line.map { draft.cut($0) } ?? draft.cut }
    private func set(_ change: (inout SoundClip) -> Void) {
        var now = cut
        change(&now)
        now.head = max(0, now.head.rounded())
        now.tail = max(0, now.tail.rounded())
        if let line { draft.cuts[line] = now } else { draft.cut = now }
    }
    private var length: TimeInterval { player.current == Self.listening && player.length > 0 ? player.length : track?.length ?? 0 }

    private func play(at seconds: TimeInterval) {
        guard let track else { return }
        if player.current != Self.listening { player.toggle(Self.listening, title: track.title, url: track.url, length: track.length, clip: track.chapter) }
        player.jump(to: seconds)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Couper le début et la fin").font(.ui(20, .bold)).accessibilityAddTraits(.isHeader)
            if line == nil {
                Text("La même durée est retirée à toutes les histoires, par exemple un générique ou une publicité. Les ciseaux d'une ligne permettent de régler une histoire à part.")
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                Picker("Écouter", selection: $heard) { ForEach(draft.tracks.prefix(200)) { Text($0.title).lineLimit(1).tag($0.id) } }.titled("Écouter")
            } else if let track {
                Text(track.title).fontWeight(.semibold).lineLimit(2)
            }
            listener
            side("Début", cut.head, "Commencer ici", { set { $0.head = player.position } }, "Écouter le début", { play(at: cut.head) }) { head in set { $0.head = head } }
            side("Fin", cut.tail, "Finir ici", { set { $0.tail = max(0, length - player.position) } }, "Écouter la fin", { play(at: length - cut.tail - 6) }) { tail in set { $0.tail = tail } }
            if length > 0 {
                let rest = length - cut.head - cut.tail
                Text(rest < 1 ? "Il ne resterait rien de cette histoire." : "Il restera \(Format.duration(rest)) sur \(Format.duration(length)).")
                    .foregroundStyle(rest < 1 ? Palette.danger : Palette.muted)
            }
            if Machine.isPhone { Spacer(minLength: 0) }
            HStack {
                if line != nil, draft.cuts[line ?? ""] != nil {
                    Button("Comme les autres histoires") { draft.cuts[line ?? ""] = nil }.buttonStyle(SoftButton(fill: .white))
                } else {
                    Button("Ne rien couper") { set { $0 = SoundClip() } }.buttonStyle(SoftButton(fill: .white)).disabled(cut.isEmpty)
                }
                Spacer()
                Button("OK") { dismiss() }.buttonStyle(LampButton()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .sheetSize(480)
        .font(.ui(13))
        .foregroundStyle(Palette.ink)
        .background(Palette.soft)
        .preferredColorScheme(.light)
        .onAppear {
            player.stop()
            heard = line ?? draft.tracks.first?.id ?? ""
        }
        .onChange(of: heard) { _, _ in player.stop() }
        .onDisappear { player.stop() }
    }

    private var listener: some View {
        let mine = player.current == Self.listening
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                RoundIcon(symbol: mine && player.playing ? "pause.fill" : "play.fill", label: mine && player.playing ? "Pause" : "Écouter", fill: Palette.lamp) {
                    if mine, player.problem == nil { player.resume() } else { play(at: 0) }
                }
                Slider(value: Binding(get: { min(player.position, max(1, length)) }, set: { player.drag(to: $0) }), in: 0...max(1, length)) { player.seek(holding: $0) }
                    .tint(Palette.lamp)
                    .disabled(!mine)
                    .accessibilityLabel("Position dans la piste")
                Text(mine && player.loading ? "Chargement…" : CutText.clock(player.position) + " / " + CutText.clock(length)).monospacedDigit().fixedSize().foregroundStyle(Palette.muted)
            }
            if mine, let problem = player.problem { Text(problem).foregroundStyle(Palette.danger) }
        }
        .padding(12)
        .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func side(_ title: String, _ value: TimeInterval, _ here: String, _ mark: @escaping () -> Void, _ listen: String, _ hear: @escaping () -> Void,
                      _ change: @escaping (TimeInterval) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Stepper(value: Binding(get: { value }, set: change), in: 0...7200, step: 1) {
                HStack {
                    Text(title).fontWeight(.semibold)
                    Spacer()
                    Text(value > 0 ? "\(CutText.clock(value)) en moins" : "rien de coupé").monospacedDigit().foregroundStyle(value > 0 ? Palette.ink : Palette.muted)
                }
            }
            FlowLayout {
                Button(here, action: mark).buttonStyle(SoftButton()).disabled(player.current != Self.listening)
                Button(listen, action: hear).buttonStyle(SoftButton()).disabled(track == nil)
            }
        }
        .padding(12)
        .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
