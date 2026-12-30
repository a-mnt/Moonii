import MooniiCore
import SwiftUI
#if !canImport(AppKit)
import UIKit
#endif

struct RootView: View {
    @Environment(AppModel.self) private var model

    /// Après la fermeture de l'alerte : l'action peut elle-même en ouvrir une autre.
    private func later(_ run: @escaping () -> Void) { DispatchQueue.main.async { run() } }

    var body: some View {
        @Bindable var model = model
        layout {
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
        #if canImport(AppKit)
        .background { Palette.ground.movesWindow() }
        .background(WindowButtons())
        .ignoresSafeArea()
        .task { await Updater.shared.checkAtLaunch() }
        .task { await UsbMonitor.shared.watch(model) }
        #else
        .background { Palette.ground.ignoresSafeArea() }
        .task { await model.watchBoxes() }
        #endif
        .task { model.scan() }
        .sheet(item: $model.choosingPack) { box in PackPicker(box: box).environment(model) }
        .sheet(item: $model.testing) { box in DiagnosticView(box: box).environment(model) }
        .task { await Follows.shared.watch() }
        .sheet(item: $model.trying) { pack in TryView(pack: pack).environment(model) }
        .sheet(item: $model.renaming) { item in RenameView(item: item).environment(model) }
        .sheet(item: $model.namingFolder) { item in FolderNameView(item: item).environment(model) }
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

extension RootView {
    #if canImport(AppKit)
    private func layout<Page: View>(@ViewBuilder _ page: () -> Page) -> some View {
        HStack(spacing: 12) {
            Sidebar()
            page()
        }
    }
    #else
    /// iPad en paysage : comme sur Mac. En portrait : la barre latérale passe derrière un bouton. iPhone : des onglets en bas.
    private func layout<Page: View>(@ViewBuilder _ page: () -> Page) -> some View { PadFrame(page: page()) }
    #endif
}

#if !canImport(AppKit)
private struct PadFrame<Page: View>: View {
    @Environment(AppModel.self) private var model
    let page: Page
    @State private var open = false
    @State private var typing = false

    var body: some View {
        GeometryReader { space in
            if Machine.isPhone || space.size.width < 716 { small.environment(\.slim, true) } else if space.size.width >= 1000 {
                HStack(spacing: 12) {
                    Sidebar()
                    page
                }
            } else { medium }
        }
        .onChange(of: model.route) { _, _ in open = false }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }

    // MARK: iPad en portrait

    private var medium: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Button { open = true } label: { Label("Menu", systemImage: "sidebar.left") }.buttonStyle(SoftButton(fill: .white))
                    Spacer(minLength: 0)
                    if let job = model.queue.running ?? model.creations.running {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text("\(Int(job.monitor.snapshot().overall * 100)) %").fontWeight(.semibold).monospacedDigit().foregroundStyle(.white)
                        }
                    }
                }
                .padding(.leading, 76) // place des boutons de fenêtre d'iPadOS
                page
            }
            if open {
                Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { open = false }.accessibilityLabel("Fermer le menu").accessibilityAddTraits(.isButton)
                Sidebar().background(.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
    }

    // MARK: iPhone et petites fenêtres

    private enum Tab: CaseIterable, Identifiable {
        case box, library, create, activity, settings
        var id: Self { self }
        var title: String {
            switch self {
            case .box: "Boîte"
            case .library: "Audiothèque"
            case .create: "Créer"
            case .activity: "Activité"
            case .settings: "Réglages"
            }
        }
        var symbol: String {
            switch self {
            case .box: "externaldrive.connected.to.line.below"
            case .library: "books.vertical"
            case .create: "plus.circle"
            case .activity: "arrow.down.to.line"
            case .settings: "gearshape"
            }
        }
    }

    private var tab: Tab {
        switch model.route {
        case .welcome, .box: .box
        case .library: .library
        case .podcast, .mp3: .create
        case .creations, .transfers: .activity
        case .settings: .settings
        }
    }

    private func show(_ tab: Tab) {
        guard tab != self.tab else { return }
        switch tab {
        case .box: model.route = model.boxes.first.map { .box($0.id) } ?? .welcome
        case .library: model.route = .library
        case .create: model.route = .podcast
        case .activity: model.route = model.queue.running == nil && model.creations.running != nil ? .creations : .transfers
        case .settings: model.route = .settings
        }
    }

    private var small: some View {
        VStack(spacing: 10) {
            choices
            page
            if !typing { bar }
        }
    }

    /// Deuxième niveau, quand un onglet a plusieurs pages.
    @ViewBuilder
    private var choices: some View {
        @Bindable var model = model
        switch tab {
        case .create:
            Picker("Créer un pack", selection: $model.route) {
                Text(Follows.shared.freshCount == 0 ? "Depuis un podcast" : "Podcast (\(Follows.shared.freshCount))").tag(Route.podcast)
                Text("Depuis mes MP3").tag(Route.mp3)
            }
            .pickerStyle(.segmented).labelsHidden()
        case .activity:
            Picker("Activité", selection: $model.route) {
                Text("Transferts").tag(Route.transfers)
                Text("Créations").tag(Route.creations)
            }
            .pickerStyle(.segmented).labelsHidden()
        case .box where !model.boxes.isEmpty:
            HStack(spacing: 8) {
                if model.boxes.count > 1 {
                    Picker("Boîte", selection: $model.route) { ForEach(model.boxes) { Text($0.name).tag(Route.box($0.id)) } }
                        .pickerStyle(.segmented).labelsHidden()
                } else { Spacer(minLength: 0) }
                Button("Autre boîte…") { Panels.box { model.scan(manual: $0) } }.buttonStyle(SoftButton(fill: .white))
            }
        default: EmptyView()
        }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases) { item in
                let selected = item == tab
                Button { show(item) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.symbol).font(.system(size: 19, weight: .semibold))
                            .overlay(alignment: .topTrailing) {
                                if item == .activity, model.queue.running != nil || model.creations.running != nil {
                                    Circle().fill(Palette.lamp).frame(width: 9, height: 9).offset(x: 6, y: -3)
                                }
                            }
                        Text(item.title).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(selected ? Color.white : Palette.ink)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(selected ? Palette.strong : Color.clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(5)
        .glassEffect(.regular.tint(Color.white.opacity(0.9)), in: .rect(cornerRadius: 22))
    }
}
#endif

struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("Boîtes branchées") {
                #if canImport(AppKit)
                if let trouble = UsbMonitor.shared.trouble { troubled(trouble) }
                #endif
                if model.boxes.isEmpty {
                    row("Aucune pour l'instant", "cable.connector.slash", .welcome)
                }
                ForEach(model.boxes) { box in
                    row(box.name, box.symbol, .box(box.id), count: model.rows[box.id]?.count)
                }
                #if !canImport(AppKit)
                // Une deuxième boîte doit elle aussi être montrée une fois.
                if !model.boxes.isEmpty {
                    Button { Panels.box { model.scan(manual: $0) } } label: {
                        Label("Autre boîte…", systemImage: "plus").foregroundStyle(Palette.muted).padding(.horizontal, 12).frame(height: 36)
                    }
                    .buttonStyle(.plain)
                }
                #endif
            }
            section("Mes histoires") {
                row("Audiothèque", "books.vertical", .library, count: model.packs.isEmpty ? nil : model.packs.count)
            }
            section("Créer un pack") {
                row("Depuis un podcast", "dot.radiowaves.left.and.right", .podcast, count: Follows.shared.freshCount == 0 ? nil : Follows.shared.freshCount)
                row("Depuis mes MP3", "music.note", .mp3)
            }
            section("Activité") {
                row("Créations", "wand.and.stars", .creations, count: active(model.creations), busy: true)
                row("Transferts", "arrow.down.to.line", .transfers, count: active(model.queue), busy: true)
            }
            Spacer(minLength: 0)
            row("Paramètres", "gearshape", .settings)
            VStack(spacing: 8) {
                #if canImport(AppKit)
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
                #endif
                if let job = model.creations.running, model.route != .creations { MiniProgress(job: job, label: "Création", route: .creations) }
                if let job = model.queue.running, model.route != .transfers { MiniProgress(job: job, label: "Transfert", route: .transfers) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, Metrics.sidebarTop)
        .padding(.bottom, 12)
        .frame(width: 236)
        .frame(maxHeight: .infinity)
        .glassEffect(.regular.tint(Color.white.opacity(0.9)), in: .rect(cornerRadius: 20))
    }

    #if canImport(AppKit)
    /// Boîte vue en USB, mais que macOS n'arrive pas à ouvrir.
    private func troubled(_ trouble: UsbMonitor.Trouble) -> some View {
        Button { model.notice = Notice(title: trouble.title, text: trouble.text) } label: {
            HStack(spacing: 10) {
                Glyph(name: trouble.box == .flam ? "flam" : "lunii", size: 30).foregroundStyle(Palette.danger)
                Text(trouble.short).fontWeight(.semibold).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.danger)
            }
            .padding(.horizontal, 10)
            .frame(height: Metrics.sidebar)
            .background(Palette.dangerSoft, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Que faire ?")
    }
    #endif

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

    /// `busy` : pastille jaune, réservée au travail en cours. Sinon, le nombre seul.
    private func row(_ title: String, _ symbol: String, _ route: Route, count: Int? = nil, busy: Bool = false) -> some View {
        let selected = model.route == route
        return Button { model.route = route } label: {
            HStack(spacing: 10) {
                Glyph(name: symbol, size: Glyph.isBox(symbol) ? 30 : 20).foregroundStyle(selected ? Palette.lamp : Palette.ground)
                Text(title).fontWeight(selected ? .semibold : .regular)
                Spacer(minLength: 0)
                if let count {
                    Text("\(count)").font(.ui(11, .semibold)).monospacedDigit()
                        .foregroundStyle(busy ? Palette.ink : selected ? Color.white : Palette.muted)
                        .padding(.horizontal, 7)
                        .frame(minWidth: 22, minHeight: 18)
                        .background(busy ? Palette.lamp : Color.clear, in: Capsule())
                }
            }
            .foregroundStyle(selected ? Color.white : Palette.ink)
            .padding(.horizontal, 10)
            .frame(height: Metrics.sidebar)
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
    @Environment(\.slim) private var slim
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 22) {
            HStack(spacing: 14) {
                Glyph(name: "flam", size: slim ? 84 : 130)
                Glyph(name: "lunii", size: slim ? 104 : 160)
                Image(systemName: "cable.connector").font(.ui(slim ? 28 : 40))
            }
            .foregroundStyle(Palette.ground)
            .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Branchez votre boîte à histoires").font(.ui(28, .bold)).accessibilityAddTraits(.isHeader)
                Text(Machine.isTouch ? "Branchez-la à la prise USB-C \(Machine.of). La première fois, touchez « Choisir la boîte », puis LUNII ou FLAM dans la liste des emplacements, et enfin « Ouvrir ». Moonii s'en souviendra."
                    : "Utilisez le câble USB de votre Flam ou de votre Lunii. Elle apparaîtra ici toute seule.")
                    .font(.ui(15)).foregroundStyle(Palette.muted)
            }
            .multilineTextAlignment(.center)
            #if canImport(AppKit)
            if let trouble = UsbMonitor.shared.trouble {
                VStack(alignment: .leading, spacing: 8) {
                    Label(trouble.title, systemImage: "exclamationmark.triangle.fill").font(.ui(15, .bold)).foregroundStyle(Palette.danger)
                    Text(trouble.text).fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.dangerSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            #endif
            (slim ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))) {
                #if canImport(AppKit)
                Button("Préparer un pack en attendant") { model.route = .podcast }.buttonStyle(LampButton())
                Button("Choisir la boîte à la main…") { Panels.box { model.scan(manual: $0) } }.buttonStyle(SoftButton())
                #else
                Button("Choisir la boîte…") { Panels.box { model.scan(manual: $0) } }.buttonStyle(LampButton())
                Button("Préparer un pack en attendant") { model.route = .podcast }.buttonStyle(SoftButton())
                #endif
            }
        }
        .padding(slim ? 22 : 44)
        .frame(maxWidth: 640)
        .card()
    }
}
