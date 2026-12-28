import MooniiCore
import SwiftUI

/// Annonce lue par la boîte pour une ligne, un bloc ou le pack : titre, texte choisi ou enregistrement.
struct AnnounceButton: View {
    @Bindable var draft: PackDraft
    let key: String
    /// Ce qui est lu sans réglage particulier.
    let title: String
    var size: CGFloat = Metrics.icon
    @State private var shown = false

    private var custom: Bool { draft.announcement(key) != nil }

    var body: some View {
        RoundIcon(symbol: custom ? "quote.bubble.fill" : "quote.bubble", label: custom ? "Annonce personnalisée" : "Changer l'annonce lue",
                  fill: custom ? Palette.lamp : Palette.soft, size: size) { shown = true }
            .popover(isPresented: $shown) { AnnounceEditor(draft: draft, key: key, title: title) }
    }
}

private struct AnnounceEditor: View {
    @Bindable var draft: PackDraft
    let key: String
    let title: String
    private var recorder: Recorder { Recorder.shared }

    private var text: Binding<String> {
        Binding(get: { draft.announcements[key]?.text ?? "" }, set: { value in
            var now = draft.announcements[key] ?? Announcement()
            now.text = value.isEmpty ? nil : value
            draft.announcements[key] = now.isEmpty ? nil : now
        })
    }
    private var audio: URL? { draft.announcements[key]?.audio }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Annonce de « \(title) »").fontWeight(.semibold).lineLimit(2)
            if let audio {
                HStack(spacing: 10) {
                    ListenButton(id: "annonce" + key, title: "Annonce", url: { audio }, length: nil)
                    Text("Votre enregistrement sera utilisé.")
                    Spacer(minLength: 0)
                    Button("Supprimer") {
                        AudioPlayer.shared.stop()
                        var now = draft.announcements[key] ?? Announcement()
                        now.audio = nil
                        draft.announcements[key] = now.isEmpty ? nil : now
                    }.buttonStyle(SoftButton())
                }
            } else {
                Text("Texte à lire à la place du titre, par exemple pour corriger une prononciation.").foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                TextField(title, text: text).modifier(FieldStyle())
                HStack(spacing: 10) {
                    Button("Écouter") {
                        if let voice = draft.voice { Voices.shared.preview(draft.announcement(key)?.text ?? title, voice: voice, pace: draft.pace) }
                    }
                    .buttonStyle(SoftButton())
                    .disabled(draft.voice == nil || recorder.current != nil)
                    if recorder.current == key {
                        Button("Arrêter l'enregistrement") {
                            if let url = recorder.stop() {
                                var now = draft.announcements[key] ?? Announcement()
                                now.audio = url
                                draft.announcements[key] = now
                            }
                        }.buttonStyle(LampButton())
                    } else {
                        Button("Enregistrer ma voix") { Task { await recorder.start(key) } }.buttonStyle(SoftButton())
                    }
                }
                if draft.voice == nil {
                    Text("Aucune voix n'est choisie : le texte ne sera pas lu. Un enregistrement, si.").foregroundStyle(Palette.muted)
                }
            }
            if let problem = recorder.problem { Text(problem).foregroundStyle(Palette.danger).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(Machine.isPhone ? 24 : 16)
        .frame(width: Machine.isPhone ? nil : 400, alignment: .leading)
        .frame(maxWidth: Machine.isPhone ? .infinity : nil, maxHeight: Machine.isPhone ? .infinity : nil, alignment: .topLeading)
        .halfSheet()
        .font(.ui(13))
        .foregroundStyle(Palette.ink)
        .tint(Palette.strong)
        .onDisappear { if recorder.current == key { recorder.cancel() } }
    }
}
