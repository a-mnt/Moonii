#if canImport(AppKit)
import AppKit
#endif
import MooniiCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    @Environment(\.slim) private var slim
    @State private var episodes: Int?
    @State private var backups: Int?

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "Moonii \(info?["CFBundleShortVersionString"] as? String ?? "?"), version du code \(info?["CFBundleVersion"] as? String ?? "?")"
    }

    private func measure() {
        Task {
            let sizes = await Task.detached { (Storage.size(Storage.episodes), Storage.size(Storage.backups)) }.value
            (episodes, backups) = sizes
        }
    }

    private func panel<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.ui(17, .bold)).foregroundStyle(Palette.ink)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .card()
    }

    private func place(_ title: String, _ size: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(size).monospacedDigit().foregroundStyle(Palette.muted)
            Button(label, action: run).buttonStyle(SoftButton())
        }
    }

    var body: some View {
        @Bindable var model = model
        #if canImport(AppKit)
        @Bindable var updater = Updater.shared
        #endif
        ScrollView {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Paramètres", subtitle: version, symbol: "gearshape") { EmptyView() }
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Niveau de conversion").font(.ui(17, .bold)).foregroundStyle(Palette.ink)
                    Spacer()
                    if !slim { Text("Pour 1 h d'histoires").frame(width: 200, alignment: .trailing) }
                }
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
                ForEach(AudioQuality.allCases) { line($0) }
                Text("Ce réglage s'applique aux prochains packs créés depuis un podcast ou vos MP3, et aux fichiers à convertir des packs importés. Un MP3 déjà plus léger que le niveau choisi n'est jamais alourdi.")
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.top, 14)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            (slim ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(alignment: .top, spacing: 14))) {
                panel("Espace occupé " + Machine.on) {
                    place("Packs de l'audiothèque", Format.bytes(model.packs.reduce(0) { $0 + $1.bytes }), Machine.isTouch ? "Voir" : "Ouvrir") {
                        #if canImport(AppKit)
                        NSWorkspace.shared.open(Storage.packs)
                        #else
                        model.route = .library
                        #endif
                    }
                    place("Épisodes déjà téléchargés", episodes.map(Format.bytes) ?? "…", "Vider") { model.clearEpisodeCache(); measure() }
                        .disabled(model.creations.running != nil || episodes == 0)
                    #if canImport(AppKit)
                    place("Sauvegardes des listes des boîtes", backups.map(Format.bytes) ?? "…", "Ouvrir") { NSWorkspace.shared.open(Storage.backups) }
                    #else
                    place("Sauvegardes des listes des boîtes", backups.map(Format.bytes) ?? "…", "Partager…") { Files.show(Storage.backups) }
                    #endif
                }
                panel("Taille du texte") {
                    Picker("Taille du texte", selection: $model.textScale) { ForEach(TextScale.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden()
                    Text("S'applique à toutes les pages de Moonii.").foregroundStyle(Palette.muted)
                }
            }
            panel("Titres des histoires officielles") {
                HStack {
                    Text("Une boîte ne garde pas le nom de ses histoires. Moonii demande la liste publique des titres au service de Lunii quand une histoire est inconnue, sans rien envoyer sur votre boîte.")
                        .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    Button(model.fetchingTitles ? "Recherche…" : "Actualiser") { model.refreshCatalog() }.buttonStyle(SoftButton()).disabled(model.fetchingTitles)
                }
            }
            #if canImport(AppKit)
            panel("Mises à jour") {
                HStack {
                    Toggle("Vérifier chaque jour au lancement", isOn: $updater.automatic).checkbox()
                    Spacer()
                    Button(updater.checking ? "Vérification…" : "Vérifier maintenant") { Task { await updater.check() } }
                        .buttonStyle(SoftButton()).disabled(updater.checking)
                }
                Text("Moonii demande seulement à GitHub le numéro de la dernière version. Vous choisissez ensuite de la télécharger ou non.")
                    .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            #endif
            Spacer(minLength: 0)
        }
        }
        .scrollIndicators(.never)
        .task { measure() }
    }

    private func line(_ quality: AudioQuality) -> some View {
        let selected = model.quality == quality
        let hour = Int(quality.bytesPerSecond * 3600)
        return Button { model.quality = quality } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.ui(17)).foregroundStyle(Palette.strong)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(quality.title), \(quality.kbps) kbit/s").fontWeight(.semibold)
                    Text(quality.details).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Format.bytes(hour)).fontWeight(.semibold)
                    Text((slim ? "" : "copie d'environ ") + Format.duration(Double(hour) / Speeds.copy)).foregroundStyle(Palette.muted)
                }
                .monospacedDigit()
            }
            .padding(.horizontal, slim ? 6 : 14)
            .padding(.vertical, 8)
            .frame(minHeight: 58)
            .background(selected ? Palette.soft : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
