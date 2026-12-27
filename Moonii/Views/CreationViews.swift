import AppKit
import MooniiCore
import SwiftUI
import UniformTypeIdentifiers

/// Colonne de droite commune : aperçu de l'écran, réglages, résumé et lancement.
struct CreationPanel<Extra: View>: View {
    @Environment(AppModel.self) private var model
    @Bindable var draft: PackDraft
    let count: Int
    let unit: String
    let duration: TimeInterval
    let firstTitle: String
    /// Image d'origine de la première histoire, quand elle est gardée.
    var firstImage: URL?
    let start: () -> Void
    @ViewBuilder let extra: Extra
    @State private var preview: NSImage?

    private var startLabel: String {
        switch draft.resolved(model.connected) {
        case .box: "Créer et transférer"
        case .library: "Créer le pack"
        case .file: "Créer le pack…"
        }
    }
    private var bytes: Int { Int(duration * model.quality.bytesPerSecond) }
    private struct PreviewKey: Equatable { let title, name: String; let menu: MenuDisplay; let count: Int; let cover: Data?; let image: URL? }

    var body: some View {
        VStack(spacing: 14) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Aperçu sur la boîte").fontWeight(.semibold)
                    Group {
                        if let preview { Image(nsImage: preview).resizable() } else { Color.black }
                    }
                    .frame(width: 200, height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Écran de la boîte : \(firstTitle)")
                    Picker("Menu", selection: $draft.menu) {
                        Text("Titre écrit").tag(MenuDisplay.title)
                        Text("Numéro").tag(MenuDisplay.number)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    HStack {
                        Picker("Voix", selection: $draft.voice) {
                            ForEach(Voices.shared.names, id: \.self) { Text($0).tag(Optional($0)) }
                            Text("Voix du système (Siri)").tag(Optional(Voices.system))
                            Text("Petit son, sans voix").tag(String?.none)
                        }
                        Button("Écouter") { if let voice = draft.voice { Voices.shared.preview(firstTitle, voice: voice, pace: draft.pace) } }
                            .buttonStyle(SoftButton())
                            .disabled(draft.voice == nil)
                    }
                    Picker("Vitesse de lecture", selection: $draft.pace) { ForEach(SpeechPace.allCases) { Text($0.rawValue).tag($0) } }
                        .disabled(draft.voice == nil)
                    HStack {
                        Text("Annonce du pack")
                        Spacer()
                        AnnounceButton(draft: draft, key: PackDraft.packKey, title: draft.name.isEmpty ? "Nom du pack" : draft.name)
                    }
                    Toggle("Enchaîner les histoires", isOn: $draft.chained).toggleStyle(.checkbox)
                        .help("À la fin d'une histoire, la suivante démarre toute seule.")
                    extra
                    Divider()
                    titles
                    blocks
                }
                .padding(16)
                .card()
            }
            .scrollIndicators(.never)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(count) \(unit)\(count > 1 ? "s" : ""), \(Format.duration(duration))").font(.ui(20, .bold))
                    Text("Pack d'environ \(Format.bytes(bytes)), en \(model.quality.kbps) kbit/s").foregroundStyle(Palette.pale)
                }
                HStack {
                    Text("Envoyer vers")
                    Spacer()
                    Picker("Envoyer vers", selection: Binding(get: { draft.resolved(model.connected) }, set: { draft.destination = $0 })) {
                        ForEach(model.connected) { Text($0.name).tag(Destination.box($0.id)) }
                        Text("Audiothèque seulement").tag(Destination.library)
                        Text("Fichier .zip sur le Mac").tag(Destination.file)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if case .box(let serial) = draft.resolved(model.connected) {
                    HStack {
                        Text("Copie estimée")
                        Spacer()
                        Text(Format.duration(Double(bytes) / Speeds.copy)).fontWeight(.bold).monospacedDigit().foregroundStyle(Palette.lampText)
                    }
                    if let room = model.room(on: serial) {
                        HStack {
                            Text(bytes > room ? "Il manque de la place" : "Place restante ensuite")
                            Spacer()
                            Text(Format.bytes(abs(room - bytes))).fontWeight(.bold).monospacedDigit()
                        }
                        .foregroundStyle(bytes > room ? Palette.lampText : .white)
                    }
                }
                Button(startLabel, action: start)
                    .buttonStyle(LampButton(wide: true))
                    .disabled(count == 0)
            }
            .foregroundStyle(.white)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(Palette.panel)
        }
        .frame(width: 330)
        .task(id: PreviewKey(title: firstTitle, name: draft.name, menu: draft.menu, count: count, cover: draft.cover, image: firstImage)) {
            if let firstImage, let data = try? Data(contentsOf: firstImage), let image = NSImage(data: data) { preview = image; return }
            let media = SystemMedia()
            let data = draft.menu == .title ? try? media.titleScreen(firstTitle)
                : try? media.numberScreen(cover: draft.cover, title: draft.name, label: "1/\(max(1, count))")
            preview = data.flatMap(NSImage.init(data:))
        }
    }

    @ViewBuilder
    private var titles: some View {
        Picker("Devant les titres", selection: $draft.prefix) {
            ForEach(PrefixChoice.allCases) { Text($0.rawValue).tag($0) }
        }
        if draft.prefix == .custom {
            TextField("Mot, par exemple Conte", text: $draft.customWord).modifier(FieldStyle())
        }
        if draft.prefix != .none, !draft.marks.isEmpty {
            Toggle("Repartir à 1 dans chaque bloc", isOn: $draft.restarts).toggleStyle(.checkbox)
        }
    }

    @ViewBuilder
    private var blocks: some View {
        HStack {
            Text("Blocs")
            Spacer()
            Menu(draft.marks.isEmpty ? "Aucun" : "\(draft.marks.titles.count) bloc\(draft.marks.titles.count > 1 ? "s" : "")") {
                ForEach([5, 10, 20], id: \.self) { size in Button("Un bloc pour \(size) \(unit)s") { draft.groupBlocks(by: size) } }
                Divider()
                Button("Retirer tous les blocs") { draft.marks.clear() }.disabled(draft.marks.isEmpty)
            }
            .fixedSize()
            .disabled(count == 0)
        }
        Text("Un bloc ajoute un menu sur la boîte : on choisit le bloc, puis l'\(unit). Pour en commencer un, cliquez sur le dossier d'une ligne.")
            .font(.ui(12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }
}

/// Ligne de titre d'un bloc : nom modifiable, nombre d'histoires et actions.
struct BlockHeader: View {
    @Bindable var draft: PackDraft
    let mark: String
    let count: Int
    /// Nom définitif du bloc, même quand le champ est vide.
    private var title: String { draft.marks.sections(draft.order).first { $0.mark == mark }?.title ?? "" }
    /// Déplacement du bloc entier, absent quand l'ordre vient du podcast.
    var shift: ((Int) -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill").font(.ui(12)).foregroundStyle(Palette.ink)
                .frame(width: 28, height: 28)
                .background(Palette.lamp, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            TextField("Nom du bloc", text: Binding(get: { draft.marks.titles[mark] ?? "" }, set: { draft.marks.rename(mark, $0) }))
                .fontWeight(.semibold)
                .modifier(FieldStyle())
            Text(count == 0 ? "vide, ignoré" : counted(count, "fichier")).fixedSize().foregroundStyle(Palette.muted).monospacedDigit()
            AnnounceButton(draft: draft, key: PackDraft.blockKey(title), title: title)
            if let shift {
                RoundIcon(symbol: "arrow.up", label: "Monter le bloc", fill: .white) { shift(-1) }
                RoundIcon(symbol: "arrow.down", label: "Descendre le bloc", fill: .white) { shift(1) }
            }
            RoundIcon(symbol: "folder.badge.minus", label: "Supprimer le bloc, sans ses histoires", fill: .white) {
                draft.marks.dissolve(mark, in: draft.order)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
        .background(Palette.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.top, 8)
    }
}

/// Vide toute la page de création, après confirmation.
struct ClearButton: View {
    @Environment(AppModel.self) private var model
    let draft: PackDraft
    let text: String
    var body: some View {
        RoundIcon(symbol: "trash", label: "Tout effacer…", fill: Palette.dangerSoft, tint: Palette.danger) {
            model.notice = Notice(title: "Tout effacer ?", text: text, action: ("Tout effacer", { draft.clear() }))
        }
    }
}

/// Revient à l'état précédent de la page : lignes, titres, blocs, réglages.
struct UndoButton: View {
    let draft: PackDraft
    var body: some View {
        RoundIcon(symbol: "arrow.uturn.backward", label: "Annuler la dernière modification (⌥⌘Z)") { draft.undo() }
            .keyboardShortcut("z", modifiers: [.command, .option])
            .disabled(draft.undoSteps == 0)
    }
}

/// Enregistre la page peu après chaque modification, et en la quittant.
struct DraftKeeper<Value: Equatable>: ViewModifier {
    let draft: PackDraft
    let state: Value
    func body(content: Content) -> some View {
        content
            .task(id: state) {
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { draft.commit() }
            }
            .onDisappear { draft.commit() }
    }
}

/// Boutons d'une ligne affichés au survol, toujours présents pour VoiceOver.
struct HoverActions<Actions: View>: ViewModifier {
    @ViewBuilder let actions: Actions
    @State private var inside = false
    func body(content: Content) -> some View {
        HStack(spacing: 8) {
            content
            HStack(spacing: 8) { actions }.opacity(inside ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onHover { inside = $0 }
    }
}

/// Bouton d'une ligne pour ouvrir un bloc à cet endroit.
struct StartBlockButton: View {
    @Bindable var draft: PackDraft
    let id: String
    var body: some View {
        RoundIcon(symbol: "folder.badge.plus", label: "Commencer un bloc ici") { draft.marks.start(at: id, in: draft.order) }
            .disabled(draft.marks.titles[id] != nil)
    }
}

/// Bouton d'écoute d'une ligne.
struct ListenButton: View {
    let id: String
    let title: String
    /// Cherché au clic seulement.
    let url: () -> URL
    let length: TimeInterval?
    private var player: AudioPlayer { AudioPlayer.shared }

    var body: some View {
        let mine = player.current == id, playing = mine && player.playing
        RoundIcon(symbol: playing ? "pause.fill" : "play.fill", label: playing ? "Pause" : "Écouter",
                  fill: mine ? Palette.lamp : Palette.soft) {
            player.toggle(id, title: title, url: url(), length: length)
        }
    }
}

/// Bandeau d'écoute au bas d'une liste : curseur pour avancer dans la piste, et arrêt.
struct ListenBar: View {
    private var player: AudioPlayer { AudioPlayer.shared }

    /// « 3:07 ».
    private func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds)), rest = s % 60
        return "\(s / 60):" + (rest < 10 ? "0" : "") + "\(rest)"
    }

    var body: some View {
        if player.current != nil {
            HStack(spacing: 10) {
                RoundIcon(symbol: player.playing ? "pause.fill" : "play.fill", label: player.playing ? "Pause" : "Écouter", fill: Palette.lamp) { player.resume() }
                    .disabled(player.problem != nil)
                Text(player.title).fontWeight(.semibold).lineLimit(1).truncationMode(.tail).frame(maxWidth: 200, alignment: .leading)
                if let problem = player.problem {
                    Text(problem).foregroundStyle(Palette.danger)
                    Spacer(minLength: 0)
                } else {
                    Slider(value: Binding(get: { min(player.position, max(1, player.length)) }, set: { player.drag(to: $0) }),
                           in: 0...max(1, player.length)) { player.seek(holding: $0) }
                        .tint(Palette.lamp)
                        .accessibilityLabel("Position dans la piste")
                    Text(player.loading ? "Chargement…" : clock(player.position) + " / " + clock(player.length))
                        .foregroundStyle(Palette.muted).monospacedDigit().fixedSize()
                }
                RoundIcon(symbol: "xmark", label: "Arrêter l'écoute", fill: .white) { player.stop() }
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
            .background(Palette.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

/// Coupe l'écoute quand la piste quitte la liste ou qu'on change de page.
struct ListenScope: ViewModifier {
    let ids: [String]
    func body(content: Content) -> some View {
        content
            .onChange(of: ids) { _, ids in
                if let current = AudioPlayer.shared.current, !ids.contains(current) { AudioPlayer.shared.stop() }
            }
            .onDisappear { AudioPlayer.shared.stop() }
    }
}

struct FieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.border))
    }
}

/// « 1 fichier », « 12 fichiers ».
func counted(_ count: Int, _ word: String) -> String { "\(count) \(word)\(count > 1 ? "s" : "")" }

struct PodcastView: View {
    @Environment(AppModel.self) private var model
    @Bindable var draft: PodcastDraft

    private var summary: String {
        guard let podcast = draft.podcast else { return "Apple Podcasts ou flux RSS" }
        return "\(draft.selection.count) sur " + counted(podcast.episodes.count, "épisode")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Pack depuis un podcast", subtitle: summary, symbol: "dot.radiowaves.left.and.right") {
                TextField("Collez le lien de l'émission", text: $draft.link)
                    .modifier(FieldStyle())
                    .accessibilityLabel("Lien du podcast")
                    .onSubmit { draft.load() }
                if !draft.recents.isEmpty {
                    Menu("Récents") {
                        ForEach(draft.recents.keys.sorted(), id: \.self) { title in
                            Button(title) { draft.link = draft.recents[title] ?? ""; draft.load() }
                        }
                        Divider()
                        Menu("Oublier") {
                            ForEach(draft.recents.keys.sorted(), id: \.self) { title in Button(title) { draft.forget(title) } }
                        }
                    }
                    .fixedSize()
                }
                Button("Charger") { draft.load() }.buttonStyle(SoftButton()).disabled(draft.link.isEmpty || draft.loading)
                UndoButton(draft: draft)
                ClearButton(draft: draft, text: "Le lien, le choix des épisodes, les blocs, le nom et la pochette seront effacés de cette page. Vos podcasts récents et vos packs déjà créés sont gardés.")
                    .disabled(draft.isEmpty || draft.loading)
            }
            HStack(alignment: .top, spacing: 14) {
                episodes
                CreationPanel(draft: draft, count: draft.selection.count, unit: "épisode", duration: draft.duration,
                              firstTitle: draft.selection.first.flatMap { draft.plan().titles[$0.id] } ?? "Titre de l'épisode", start: start) {
                    Picker("Ordre", selection: $draft.sorting) {
                        ForEach(PodcastDraft.Order.allCases) { Text($0.rawValue).tag($0) }
                    }
                }
            }
        }
        .modifier(ListenScope(ids: draft.order))
        .modifier(DraftKeeper(draft: draft, state: draft.state))
    }

    private func start() {
        let plan = draft.plan()
        model.create(draft, source: .podcast(draft.selection.map { $0.titled(plan.titles[$0.id] ?? $0.title, announcement: draft.announcement($0.id)) }), blocks: plan.blocks,
                     extras: PackExtras(chained: draft.chained, announcement: draft.announcement(PackDraft.packKey)),
                     duration: draft.duration)
    }

    private var episodes: some View {
        VStack(spacing: 0) {
            if let podcast = draft.podcast {
                HStack(spacing: 14) {
                    CoverView(image: draft.cover.flatMap(NSImage.init(data:)), size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("Nom du pack", text: $draft.name).textFieldStyle(.plain).font(.ui(17, .bold))
                        Text(counted(podcast.episodes.count, "épisode") + ", " + counted(draft.selection.count, "coché")).foregroundStyle(Palette.muted)
                    }
                    let all = draft.chosen.count == podcast.episodes.count
                    Button(all ? "Tout décocher" : "Tout cocher") { draft.chosen = all ? [] : Set(podcast.episodes.map(\.id)) }.buttonStyle(SoftButton())
                }
                .padding(16)
                let plan = draft.plan()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(draft.episodes.enumerated()), id: \.element.id) { index, episode in
                            VStack(spacing: 0) {
                                if draft.marks.titles[episode.id] != nil {
                                    BlockHeader(draft: draft, mark: episode.id, count: plan.counts[episode.id] ?? 0)
                                }
                                line(index + 1, episode, plan.titles[episode.id] ?? episode.title)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                }
                if AudioPlayer.shared.current != nil { ListenBar().padding(8) }
            } else {
                VStack(spacing: 10) {
                    if draft.loading {
                        ProgressView()
                        Text("Lecture du catalogue…").foregroundStyle(Palette.muted)
                    } else {
                        Image(systemName: "dot.radiowaves.left.and.right").font(.ui(40)).foregroundStyle(Palette.ground).accessibilityHidden(true)
                        Text("Collez le lien d'une émission pour voir ses épisodes").font(.ui(17, .bold))
                        Text("Dans Apple Podcasts : Partager, puis Copier le lien.").foregroundStyle(Palette.muted)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let problem = draft.problem {
                Text(problem).foregroundStyle(Palette.danger).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    .background(Palette.dangerSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).padding(12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }

    /// Le fichier déjà téléchargé s'il existe, sinon l'écoute se fait en direct.
    private func listenURL(_ episode: PodcastEpisode) -> URL {
        let file = Storage.episodeFile(episode.url)
        return FileManager.default.fileExists(atPath: file.path) ? file : episode.url
    }

    private func line(_ number: Int, _ episode: PodcastEpisode, _ title: String) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { draft.chosen.contains(episode.id) },
                                 set: { if $0 { draft.chosen.insert(episode.id) } else { draft.chosen.remove(episode.id) } })) {
                HStack(spacing: 12) {
                    Text("\(number)").foregroundStyle(Palette.muted).monospacedDigit().frame(width: 30, alignment: .leading)
                    Text(title).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 8)
                    Text(episode.duration.map { Format.duration(($0 / 60).rounded() * 60).replacingOccurrences(of: " min 00", with: " min") } ?? "")
                        .foregroundStyle(Palette.muted).monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .toggleStyle(.checkbox)
            AnnounceButton(draft: draft, key: episode.id, title: title)
            ListenButton(id: episode.id, title: title, url: { listenURL(episode) }, length: episode.duration)
            StartBlockButton(draft: draft, id: episode.id)
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        .help(title)
    }
}

struct FilesView: View {
    @Environment(AppModel.self) private var model
    @Bindable var draft: FilesDraft
    @State private var targeted = false
    /// Lignes cochées, pour agir sur plusieurs fichiers à la fois.
    @State private var marked = Set<String>()

    private var summary: String {
        if draft.items.isEmpty { return "Fichiers audio ou dossier du Mac" }
        let files = counted(draft.items.count, "fichier")
        return draft.marks.isEmpty ? files : files + ", " + counted(draft.marks.titles.count, "bloc")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: draft.editing == nil ? "Pack depuis mes MP3" : "Modifier un pack", subtitle: summary,
                       symbol: draft.editing == nil ? "music.note" : "pencil") {
                UndoButton(draft: draft)
                ClearButton(draft: draft, text: "Les histoires, les blocs, le nom et la pochette seront effacés de cette page. Vos fichiers audio et vos packs déjà créés sont gardés.")
                    .disabled(draft.isEmpty)
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 16) {
                    identity
                    if !draft.items.isEmpty { items }
                    if !picked.isEmpty { groupActions }
                    ListenBar()
                    dropZone
                }
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .card()
                CreationPanel(draft: draft, count: draft.items.count, unit: "histoire", duration: draft.duration,
                              firstTitle: draft.items.first.flatMap { draft.plan().titles[$0.id.uuidString] } ?? "Titre de l'histoire",
                              firstImage: draft.result().items.first?.look?.image, start: start) { options }
            }
        }
        .modifier(ListenScope(ids: draft.order))
        .modifier(DraftKeeper(draft: draft, state: draft.state))
    }

    private func start() {
        let result = draft.result()
        model.create(draft, source: .files(result.items), blocks: result.blocks, extras: result.extras, duration: draft.duration)
    }

    @ViewBuilder
    private var options: some View {
        if draft.hasLooks {
            Toggle("Garder les images et annonces d'origine", isOn: $draft.keepsLooks).toggleStyle(.checkbox)
            Text("Le menu et la voix ne servent alors qu'aux histoires et blocs ajoutés ou renommés.")
                .font(.ui(12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func add(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task {
            let refused = await draft.add(urls)
            if !refused.isEmpty {
                model.notice = Notice(title: "Fichiers ignorés", text: "macOS ne sait pas lire : " + refused.prefix(8).joined(separator: ", "))
            }
        }
    }

    private var identity: some View {
        HStack(spacing: 16) {
            CoverView(image: draft.cover.flatMap(NSImage.init(data:)), size: 92)
            VStack(alignment: .leading, spacing: 8) {
                Text("Nom du pack").fontWeight(.semibold)
                TextField("Nom affiché et lu par la boîte", text: $draft.name).font(.ui(15)).modifier(FieldStyle())
                Button("Changer la pochette…") {
                    if let url = Panels.open("Choisissez une image pour la pochette.", types: [.image]).first,
                       let data = try? Data(contentsOf: url), NSImage(data: data) != nil { draft.cover = data }
                }.buttonStyle(SoftButton())
            }
        }
    }

    private var picked: Set<String> { marked.intersection(draft.order) }

    /// Actions sur les fichiers cochés.
    private var groupActions: some View {
        HStack(spacing: 10) {
            Text(counted(picked.count, "fichier")).fontWeight(.semibold)
            Spacer()
            Button("Nouveau bloc") { draft.edit { marks, order in marks.gather(picked, in: &order) }; marked = [] }
            Button("Retirer") { draft.edit { marks, order in for id in picked { marks.remove(id, from: &order) } }; marked = [] }
            Button("Tout cocher") { marked = Set(draft.order) }
            Button("Décocher") { marked = [] }
        }
        .buttonStyle(SoftButton(fill: .white))
        .padding(.leading, 14).padding(.trailing, 8)
        .frame(height: 48)
        .background(Palette.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var items: some View {
        let plan = draft.plan()
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach($draft.items) { entry in fileLine(entry, plan) }
            }
        }
    }

    private func fileLine(_ entry: Binding<LocalAudio>, _ plan: PackDraft.Plan) -> some View {
        let id = entry.wrappedValue.id.uuidString
        return VStack(spacing: 0) {
            if draft.marks.titles[id] != nil {
                BlockHeader(draft: draft, mark: id, count: plan.counts[id] ?? 0, shift: { offset in
                    draft.edit { marks, order in marks.shiftBlock(id, by: offset, in: &order) }
                })
            }
            fileRow(entry, plan.labels[id])
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let moved = ids.first, moved != id else { return false }
            // Une ligne cochée emmène les autres avec elle.
            let all = picked.contains(moved) ? picked : [moved]
            draft.edit { marks, order in marks.place(all, before: id, in: &order) }
            return true
        }
    }

    private func fileRow(_ entry: Binding<LocalAudio>, _ label: String?) -> some View {
        let item = entry.wrappedValue, id = item.id.uuidString
        let title = [label, item.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " : ")
        return HStack(spacing: 8) {
            Toggle("Choisir " + title, isOn: Binding(get: { marked.contains(id) }, set: { if $0 { marked.insert(id) } else { marked.remove(id) } }))
                .toggleStyle(.checkbox).labelsHidden()
            Image(systemName: "line.3.horizontal").foregroundStyle(Palette.muted).draggable(id).help("Glisser pour changer l'ordre")
            if let label { Text(label).foregroundStyle(Palette.muted).monospacedDigit().fixedSize() }
            TextField("Titre", text: entry.title).modifier(FieldStyle())
            Text(Format.duration(item.duration)).foregroundStyle(Palette.muted).monospacedDigit().lineLimit(1).frame(width: 72, alignment: .trailing)
            ListenButton(id: id, title: title, url: { item.url }, length: item.duration)
            AnnounceButton(draft: draft, key: id, title: title)
        }
        .modifier(HoverActions {
            StartBlockButton(draft: draft, id: id)
            RoundIcon(symbol: "arrow.up", label: "Monter") { draft.edit { marks, order in marks.shift(id, by: -1, in: &order) } }
            RoundIcon(symbol: "arrow.down", label: "Descendre") { draft.edit { marks, order in marks.shift(id, by: 1, in: &order) } }
            RoundIcon(symbol: "xmark", label: "Retirer") { draft.edit { marks, order in marks.remove(id, from: &order) } }
        })
        .frame(height: 48)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private var dropZone: some View {
        VStack(spacing: 10) {
            Text("Déposez vos fichiers audio ou un dossier ici").font(.ui(15, .semibold))
            Text("Plusieurs dossiers, ou des sous-dossiers, deviennent des blocs.").foregroundStyle(Palette.muted)
            Button("Choisir des fichiers…") { add(Panels.open("Choisissez des fichiers audio ou un dossier.", types: [.audio], folders: true, multiple: true)) }.buttonStyle(SoftButton(fill: Palette.strong, text: .white))
        }
        .frame(maxWidth: .infinity, minHeight: 120, maxHeight: draft.items.isEmpty ? .infinity : 120)
        .background(targeted ? Palette.soft : Color(hex: 0xF0F8F7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.ground, style: StrokeStyle(lineWidth: 2, dash: [6, 5])))
        .dropDestination(for: URL.self) { urls, _ in add(urls); return true } isTargeted: { targeted = $0 }
    }
}
