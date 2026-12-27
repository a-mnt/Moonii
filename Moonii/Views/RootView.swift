import MooniiCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    /// Après la fermeture de l'alerte : l'action peut elle-même en ouvrir une autre.
    private func later(_ run: @escaping () -> Void) { DispatchQueue.main.async { run() } }

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 12) {
            Sidebar()
            Group {
                switch model.route {
                case .welcome: WelcomeView()
                case .box(let id):
                    if let box = model.boxes.first(where: { $0.id == id }) { BoxView(box: box).id(id) } else { WelcomeView() }
                case .podcast: PodcastView(draft: model.podcast)
                case .mp3: FilesView(draft: model.files)
                case .creations: ActivityView(queue: model.creations).id("creations")
                case .transfers: ActivityView(queue: model.queue).id("transferts")
                case .library: AudiothequeView()
                case .settings: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(12)
        .font(.ui(13))
        .foregroundStyle(Palette.ink)
        .tint(Palette.strong)
        .background { Palette.ground.gesture(WindowDragGesture()) }
        .background(WindowButtons())
        .ignoresSafeArea()
        .task { model.scan() }
        .task { await Updater.shared.checkAtLaunch() }
        .sheet(item: $model.choosingPack) { box in PackPicker(box: box).environment(model) }
        .sheet(item: $model.trying) { pack in TryView(pack: pack).environment(model) }
        .sheet(item: $model.renaming) { item in RenameView(item: item).environment(model) }
        .id(model.textScale)
        .alert(model.notice?.title ?? "", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } }),
               presenting: model.notice) { notice in
            if let action = notice.action {
                if let other = notice.other { Button(other.label) { later(other.run) } }
                Button(action.label, role: notice.destructive ? .destructive : nil) { later(action.run) }
                Button(notice.dismiss, role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { notice in Text(notice.text) }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("Boîtes branchées") {
                if model.boxes.isEmpty {
                    row("Aucune pour l'instant", "cable.connector.slash", .welcome)
                }
                ForEach(model.boxes) { box in
                    row(box.name, box.symbol, .box(box.id), count: model.rows[box.id]?.count)
                }
            }
            section("Mes histoires") {
                row("Audiothèque", "books.vertical", .library, count: model.packs.isEmpty ? nil : model.packs.count)
            }
            section("Créer un pack") {
                row("Depuis un podcast", "dot.radiowaves.left.and.right", .podcast)
                row("Depuis mes MP3", "music.note", .mp3)
            }
            section("Activité") {
                row("Créations", "wand.and.stars", .creations, count: active(model.creations))
                row("Transferts", "arrow.down.to.line", .transfers, count: active(model.queue))
            }
            Spacer(minLength: 0)
            row("Paramètres", "gearshape", .settings)
            VStack(spacing: 8) {
                if let release = Updater.shared.available {
                    Button { Updater.shared.show(release) } label: {
                        Label("Moonii \(release.version) est disponible", systemImage: "arrow.down.circle.fill")
                            .fontWeight(.semibold).lineLimit(1)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Palette.lamp, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                if let job = model.creations.running, model.route != .creations { MiniProgress(job: job, label: "Création", route: .creations) }
                if let job = model.queue.running, model.route != .transfers { MiniProgress(job: job, label: "Transfert", route: .transfers) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 56) // place des boutons de fenêtre
        .padding(.bottom, 12)
        .frame(width: 236)
        .frame(maxHeight: .infinity)
        .glassEffect(.regular.tint(Color.white.opacity(0.9)), in: .rect(cornerRadius: 20))
    }

    /// Travaux en cours et en attente.
    private func active(_ queue: TransferQueue) -> Int? {
        let count = queue.waiting.count + (queue.running == nil ? 0 : 1)
        return count == 0 ? nil : count
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.ui(11, .semibold)).foregroundStyle(Palette.muted).padding(.horizontal, 10)
            content()
        }
    }

    private func row(_ title: String, _ symbol: String, _ route: Route, count: Int? = nil) -> some View {
        let selected = model.route == route
        return Button { model.route = route } label: {
            HStack(spacing: 10) {
                Glyph(name: symbol, size: Glyph.isBox(symbol) ? 30 : 20).foregroundStyle(selected ? Palette.lamp : Palette.ground)
                Text(title).fontWeight(selected ? .semibold : .regular)
                Spacer(minLength: 0)
                if let count {
                    Text("\(count)").font(.ui(11, .semibold)).monospacedDigit()
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 7)
                        .frame(minWidth: 22, minHeight: 18)
                        .background(Palette.lamp, in: Capsule())
                }
            }
            .foregroundStyle(selected ? Color.white : Palette.ink)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(selected ? Palette.strong : Color.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Progression réduite, visible depuis tous les écrans.
struct MiniProgress: View {
    @Environment(AppModel.self) private var model
    let job: TransferJob
    let label: String
    let route: Route

    var body: some View {
        Button { model.route = route } label: {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let s = job.monitor.snapshot()
                VStack(alignment: .leading, spacing: 6) {
                    Text(label).font(.ui(11, .semibold)).foregroundStyle(Palette.lampText)
                    Text(job.title).fontWeight(.semibold).lineLimit(1)
                    Bar(value: s.overall)
                    HStack {
                        Text("\(Int(s.overall * 100)) %")
                        Spacer()
                        Text(s.paused ? "en pause" : "reste " + s.remaining)
                    }
                    .font(.ui(12)).monospacedDigit().foregroundStyle(Palette.pale)
                }
                .foregroundStyle(.white)
                .padding(10)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .buttonStyle(.plain)
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 22) {
            HStack(spacing: 14) {
                Glyph(name: "flam", size: 130)
                Glyph(name: "lunii", size: 160)
                Image(systemName: "cable.connector").font(.ui(40))
            }
            .foregroundStyle(Palette.ground)
            .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Branchez votre boîte à histoires").font(.ui(28, .bold)).accessibilityAddTraits(.isHeader)
                Text("Utilisez le câble USB de votre Flam ou de votre Lunii. Elle apparaîtra ici toute seule.")
                    .font(.ui(15)).foregroundStyle(Palette.muted)
            }
            .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button("Préparer un pack en attendant") { model.route = .podcast }.buttonStyle(LampButton())
                Button("Choisir la boîte à la main…") {
                    if let url = Panels.open("Choisissez le volume de la boîte.", types: [], folders: true).first { model.scan(manual: url) }
                }.buttonStyle(SoftButton())
            }
        }
        .padding(44)
        .frame(maxWidth: 640)
        .card()
    }
}
