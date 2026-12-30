import MooniiCore
import SwiftUI
import UniformTypeIdentifiers

/// Colonne de droite commune : aperçu de l'écran, réglages, résumé et lancement.
struct CreationPanel<Extra: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.slim) private var slim
    @Bindable var draft: PackDraft
    let count: Int
    let unit: String
    let duration: TimeInterval
    let firstTitle: String
    let start: () -> Void
    @ViewBuilder let extra: Extra
    /// Rang de l'écran affiché dans l'aperçu.
    @State private var shown = 0
    @State private var naming = false
    @State private var styleName = ""

    private var startLabel: String {
        switch draft.resolved(model.connected) {
        case .box: "Créer et transférer"
        case .library: "Créer le pack"
        case .file: "Créer le pack…"
        }
    }
    private var bytes: Int { Int(duration * model.quality.bytesPerSecond) }

    var body: some View {
        VStack(spacing: 14) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    preview
                    Picker("Menu", selection: $draft.menu) {
                        Text("Titre écrit").tag(MenuDisplay.title)
                        Text("Numéro").tag(MenuDisplay.number)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    look
                    Divider()
                    sound
                    Divider()
                    HStack {
                        Picker("Voix", selection: $draft.voice) {
                            ForEach(Voices.shared.names, id: \.self) { Text($0).tag(Optional($0)) }
                            Text(Machine.isTouch ? "Voix française par défaut" : "Voix du système (Siri)").tag(Optional(Voices.system))
                            Text("Petit son, sans voix").tag(String?.none)
                        }
                        .titled("Voix")
                        Button("Écouter") { if let voice = draft.voice { Voices.shared.preview(firstTitle, voice: voice, pace: draft.pace) } }
                            .buttonStyle(SoftButton())
                            .disabled(draft.voice == nil)
                    }
                    Picker("Vitesse de lecture", selection: $draft.pace) { ForEach(SpeechPace.allCases) { Text($0.rawValue).tag($0) } }
                        .titled("Vitesse")
                        .disabled(draft.voice == nil)
                    HStack {
                        Text("Annonce du pack")
                        Spacer()
                        AnnounceButton(draft: draft, key: PackDraft.packKey, title: draft.name.isEmpty ? "Nom du pack" : draft.name)
                    }
                    Toggle("Enchaîner les histoires", isOn: $draft.chained).checkbox()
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
                        #if canImport(AppKit)
                        Text("Fichier .zip sur le Mac").tag(Destination.file)
                        #endif
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                HStack {
                    Text("Ranger dans")
                    Spacer()
                    Menu(model.folders.first { $0.id == draft.folder }?.name ?? "Audiothèque") {
                        Button("Audiothèque, sans dossier") { draft.folder = nil }
                        ForEach(model.folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { folder in
                            Button(folder.name) { draft.folder = folder.id }
                        }
                        Divider()
                        Button("Nouveau dossier…") { model.namingFolder = FolderNaming(then: { draft.folder = $0 }) }
                    }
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
        .frame(width: slim ? nil : Machine.isTouch ? 340 : 330)
        .frame(maxWidth: slim ? .infinity : nil)
    }

    /// Écran affiché, avec des flèches pour parcourir le menu.
    private var preview: some View {
        let screens = draft.screens, index = min(shown, max(0, screens.count - 1))
        let screen = screens.isEmpty ? MenuScreen(id: "", title: firstTitle, label: "1/1", image: nil) : screens[index]
        return VStack(spacing: 8) {
            HStack {
                Text("Aperçu sur la boîte").fontWeight(.semibold)
                Spacer()
                if screens.count > 1 { Text("\(index + 1) sur \(screens.count)").foregroundStyle(Palette.muted).monospacedDigit() }
            }
            HStack(spacing: 8) {
                if screens.count > 1 {
                    RoundIcon(symbol: "chevron.left", label: "Écran précédent") { shown = max(0, index - 1) }.disabled(index == 0)
                }
                ScreenPreview(draft: draft, screen: screen, width: 200)
                if screens.count > 1 {
                    RoundIcon(symbol: "chevron.right", label: "Écran suivant") { shown = index + 1 }.disabled(index + 1 >= screens.count)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Volume et coupes.
    @ViewBuilder
    private var sound: some View {
        Toggle("Même volume pour toutes les histoires", isOn: $draft.levels).checkbox()
            .help("Mesure chaque son, annonces comprises, et corrige ceux qui sont trop faibles ou trop forts.")
        Button { draft.trimming = Trimming(line: nil) } label: { Label("Couper le début et la fin…", systemImage: "scissors") }
            .buttonStyle(SoftButton())
            .disabled(count == 0)
        if !draft.cut.isEmpty { Text("Toutes les histoires : " + CutText.of(draft.cut) + ".").font(.ui(12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true) }
        let own = draft.cuts.keys.filter { draft.kept[$0] != nil }.count
        if own > 0 { Text(counted(own, "histoire") + " avec \(own > 1 ? "leur" : "sa") propre coupe.").font(.ui(12)).foregroundStyle(Palette.muted) }
    }

    /// Styles gardés sous un nom.
    private var styles: some View {
        HStack {
            Text("Style")
            Spacer()
            Menu(Looks.shared.current(draft.style)?.name ?? "Personnalisé") {
                ForEach(Looks.ready) { look in Button(look.name) { draft.apply(look) } }
                if !Looks.shared.list.isEmpty {
                    Divider()
                    ForEach(Looks.shared.list) { look in Button(look.name) { draft.apply(look) } }
                }
                Divider()
                Button("Enregistrer ce style…") { styleName = ""; naming = true }
                if !Looks.shared.list.isEmpty {
                    Menu("Supprimer") { ForEach(Looks.shared.list) { look in Button(look.name) { Looks.shared.remove(look) } } }
                }
            }
            .fixedSize()
        }
        .alert("Enregistrer ce style", isPresented: $naming) {
            TextField("Par exemple Histoires du soir", text: $styleName)
            Button("Enregistrer") { Looks.shared.save(styleName, from: draft.style) }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text(draft.style.own.isEmpty ? "La police et les couleurs seront gardées sous ce nom." : "La police sera gardée, et de nouvelles couleurs seront tirées au hasard pour chaque titre.")
        }
    }

    /// Police et couleurs des titres.
    @ViewBuilder
    private var look: some View {
        styles
        Picker("Police", selection: $draft.style.font) {
            ForEach(TitleFonts.all, id: \.name) { Text($0.label).tag($0.name) }
        }
        .titled("Police")
        HStack(spacing: 14) {
            ColorPicker("Texte", selection: Color.stored($draft.style.colors.text), supportsOpacity: false)
            ColorPicker("Fond", selection: Color.stored($draft.style.colors.back), supportsOpacity: false)
        }
        if draft.style.colors.contrast < 3 { Text("Ces deux couleurs sont trop proches pour être lisibles.").foregroundStyle(Palette.danger) }
        FlowLayout {
            Button { draft.shuffleColors() } label: { Label("Couleurs au hasard", systemImage: "dice") }
                .buttonStyle(SoftButton())
                .disabled(count == 0)
                .help("Propose des couleurs différentes pour chaque titre. Cliquez encore pour une autre proposition.")
            if !draft.style.own.isEmpty { Button("Retirer") { draft.style.own = [:] }.buttonStyle(SoftButton()).help("Tous les titres reprennent les couleurs du pack") }
        }
        Text("La palette d'une ligne change ses couleurs. Elles sont envoyées à la Flam. La Lunii reçoit des niveaux de gris.")
            .font(.ui(12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var titles: some View {
        Picker("Devant les titres", selection: $draft.prefix) {
            ForEach(PrefixChoice.allCases) { Text($0.rawValue).tag($0) }
        }
        .titled("Devant les titres")
        if draft.prefix == .custom {
            TextField("Mot, par exemple Conte", text: $draft.customWord).modifier(FieldStyle())
        }
        if draft.prefix != .none, !draft.marks.isEmpty {
            Toggle("Repartir à 1 dans chaque bloc", isOn: $draft.restarts).checkbox()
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
        Text("Un bloc ajoute un menu sur la boîte : on choisit le bloc, puis l'\(unit). Pour en commencer un, \(Machine.isTouch ? "touchez" : "cliquez sur") le dossier d'une ligne.")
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
    @Environment(\.slim) private var slim

    var body: some View {
        if slim {
            VStack(spacing: 6) {
                HStack(spacing: 8) { name }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    actions
                }
            }
            .padding(10)
            .background(Palette.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.top, 8)
        } else {
            HStack(spacing: 10) {
                name
                actions
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
            .background(Palette.soft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.top, 8)
        }
    }

    @ViewBuilder
    private var name: some View {
        Image(systemName: "folder.fill").font(.ui(12)).foregroundStyle(Palette.ink)
            .frame(width: Metrics.icon, height: Metrics.icon)
            .background(Palette.lamp, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        TextField("Nom du bloc", text: Binding(get: { draft.marks.titles[mark] ?? "" }, set: { draft.rename(mark, $0) }))
            .fontWeight(.semibold)
            .modifier(FieldStyle())
    }

    @ViewBuilder
    private var actions: some View {
        Text(count == 0 ? "vide, ignoré" : counted(count, "fichier")).fixedSize().foregroundStyle(Palette.muted).monospacedDigit()
        ColorButton(draft: draft, key: PackDraft.blockKey(title), title: title).disabled(count == 0)
        AnnounceButton(draft: draft, key: PackDraft.blockKey(title), title: title)
        if let shift {
            RoundIcon(symbol: "arrow.up", label: "Monter le bloc", fill: .white) { shift(-1) }
            RoundIcon(symbol: "arrow.down", label: "Descendre le bloc", fill: .white) { shift(1) }
        }
        RoundIcon(symbol: "folder.badge.minus", label: "Supprimer le bloc, sans ses histoires", fill: .white) {
            draft.marks.dissolve(mark, in: draft.order)
        }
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

/// Sur une page vide, rappelle où est passé le dernier pack lancé.
struct LastCreation: View {
    @Environment(AppModel.self) private var model
    let draft: PackDraft
    let podcasts: Bool

    private var job: TransferJob? {
        model.creations.jobs.last { job in
            guard job.draft != nil else { return false }
            if case .podcast = job.source { return podcasts }
            return !podcasts
        }
    }
    private func text(_ job: TransferJob) -> String {
        switch job.state {
        case .waiting: "« \(job.title) » attend son tour."
        case .running: "« \(job.title) » est en cours de création."
        case .done, .alreadyThere: "« \(job.title) » est créé."
        case .failed, .cancelled: "« \(job.title) » n'a pas été créé."
        }
    }

    var body: some View {
        if draft.isEmpty, let job {
            Row {
                Text(text(job) + " La page est prête pour un nouveau pack.").fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if job.state != .running { Button("Reprendre") { model.resume(job) }.buttonStyle(SoftButton()) }
                Button("Voir les créations") { model.route = .creations }.buttonStyle(SoftButton())
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .card()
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

/// Boutons d'une ligne affichés au survol sur Mac, dans un menu sur iPad, toujours présents pour VoiceOver.
struct HoverActions<Actions: View>: ViewModifier {
    @ViewBuilder let actions: Actions
    @State private var inside = false
    func body(content: Content) -> some View {
        HStack(spacing: 8) {
            content
            #if canImport(AppKit)
            HStack(spacing: 8) { actions }.opacity(inside ? 1 : 0)
            #else
            // Pas de survol au doigt : un menu « … » par ligne.
            MoreMenu { actions }
            #endif
        }
        .contentShape(Rectangle())
        #if canImport(AppKit)
        .onHover { inside = $0 }
        #endif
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
    /// Partie à écouter : chapitre et coupes.
    var clip: SoundClip?
    private var player: AudioPlayer { AudioPlayer.shared }

    var body: some View {
        let mine = player.current == id, playing = mine && player.playing
        RoundIcon(symbol: playing ? "pause.fill" : "play.fill", label: playing ? "Pause" : "Écouter",
                  fill: mine ? Palette.lamp : Palette.soft) {
            player.toggle(id, title: title, url: url(), length: length, clip: clip)
        }
    }
}

/// Bandeau d'écoute au bas d'une liste : curseur pour avancer dans la piste, et arrêt.
struct ListenBar: View {
    @Environment(\.slim) private var slim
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
                Text(player.title).fontWeight(.semibold).lineLimit(1).truncationMode(.tail).frame(maxWidth: slim ? 70 : 200, alignment: .leading)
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
            .frame(height: Metrics.field)
            .background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.border))
    }
}

/// « 1 fichier », « 12 fichiers ».
func counted(_ count: Int, _ word: String) -> String { "\(count) \(word)\(count > 1 ? "s" : "")" }

struct PodcastView: View {
    @Environment(AppModel.self) private var model
    private var follows: Follows { Follows.shared }
    @Bindable var draft: PodcastDraft
    @Environment(\.slim) private var slim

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
                    .fillsLine()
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
            LastCreation(draft: draft, podcasts: true)
            CreationSplit(mainTitle: "Épisodes") { episodes } panel: {
                CreationPanel(draft: draft, count: draft.selection.count, unit: "épisode", duration: draft.duration,
                              firstTitle: draft.selection.first.flatMap { draft.plan().titles[$0.id] } ?? "Titre de l'épisode", start: start) {
                    Picker("Ordre", selection: $draft.sorting) {
                        ForEach(PodcastDraft.Order.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .titled("Ordre")
                }
            }
        }
        .modifier(ListenScope(ids: draft.order))
        .modifier(DraftKeeper(draft: draft, state: draft.state))
        .sheet(item: $draft.coloring) { ColorSheet(draft: draft, key: $0.id, title: $0.title).environment(model) }
        .sheet(item: $draft.trimming) { TrimSheet(draft: draft, line: $0.line) }
    }

    private func start() {
        let plan = draft.plan()
        model.create(draft, source: .podcast(draft.selection.map { $0.titled(plan.titles[$0.id] ?? $0.title, announcement: draft.announcement($0.id), clip: draft.clip($0.id)) }), blocks: plan.blocks,
                     extras: PackExtras(chained: draft.chained, announcement: draft.announcement(PackDraft.packKey), style: draft.builtStyle),
                     duration: draft.duration)
    }

    private var episodes: some View {
        VStack(spacing: 0) {
            if let podcast = draft.podcast {
                HStack(spacing: 14) {
                    CoverView(image: draft.cover.flatMap(PlatformImage.init(data:)), size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("Nom du pack", text: $draft.name).textFieldStyle(.plain).font(.ui(17, .bold))
                        Text(counted(podcast.episodes.count, "épisode") + ", " + counted(draft.selection.count, "coché")).foregroundStyle(Palette.muted)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 16)
                picks(podcast).padding(.horizontal, 16).padding(.vertical, 12)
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
            } else if !draft.loading, !follows.list.isEmpty {
                followed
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

    // MARK: Suivi

    /// Choix rapides, et suivi de l'émission.
    private func picks(_ podcast: Podcast) -> some View {
        let packed = follows.packed(podcast.feed), fresh = follows.followed(podcast.feed)?.fresh ?? []
        let left = podcast.episodes.filter { !packed.contains($0.id) }
        let all = draft.chosen.count == podcast.episodes.count, on = follows.followed(podcast.feed) != nil
        return FlowLayout {
            Button(all ? "Tout décocher" : "Tout cocher") { draft.chosen = all ? [] : Set(podcast.episodes.map(\.id)) }.buttonStyle(SoftButton())
            if !fresh.isEmpty { Button(fresh.count == 1 ? "Le nouveau" : "Les \(fresh.count) nouveaux") { draft.chosen = Set(fresh) }.buttonStyle(SoftButton()) }
            if !packed.isEmpty, !left.isEmpty {
                Button("Pas encore dans un pack (\(left.count))") { draft.chosen = Set(left.map(\.id)) }.buttonStyle(SoftButton())
            }
            Button { follows.toggle(podcast) } label: { Label(on ? "Suivi" : "Suivre", systemImage: on ? "bell.fill" : "bell") }
                .buttonStyle(SoftButton())
                .help(on ? "Ne plus signaler les nouveaux épisodes" : "Signaler les nouveaux épisodes tant qu'ils ne sont pas dans un pack")
        }
    }

    /// Page vide : les podcasts suivis.
    private var followed: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Podcasts suivis").font(.ui(17, .bold))
                    Spacer()
                    if follows.checking { ProgressView().controlSize(.small) } else {
                        Button("Vérifier") { Task { await follows.check() } }.buttonStyle(SoftButton())
                    }
                }
                .padding(.bottom, 10)
                ForEach(follows.list.sorted { ($0.fresh.isEmpty ? 1 : 0, $0.title) < ($1.fresh.isEmpty ? 1 : 0, $1.title) }) { podcast in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(podcast.title).fontWeight(.semibold).lineLimit(2)
                            Text(podcast.fresh.isEmpty ? "Rien de nouveau" : podcast.fresh.count == 1 ? "Un épisode pas encore dans un pack"
                                 : "\(podcast.fresh.count) épisodes pas encore dans un pack").font(.ui(12)).foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 0)
                        Button("Ouvrir") { draft.link = podcast.feed.absoluteString; draft.load() }.buttonStyle(SoftButton())
                        MoreMenu {
                            Button("Marquer comme vus") { follows.markSeen(podcast.feed) }.disabled(podcast.fresh.isEmpty)
                            Button("Ne plus suivre", role: .destructive) { follows.unfollow(podcast.feed) }
                        }
                    }
                    .padding(.vertical, 10)
                    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
                }
                Text("Pour un autre podcast, collez son lien en haut de la page.").foregroundStyle(Palette.muted).padding(.top, 14)
            }
            .padding(18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Repère d'un épisode : nouveau, ou déjà mis dans un pack.
    @ViewBuilder
    private func mark(_ episode: PodcastEpisode) -> some View {
        if let feed = draft.podcast?.feed {
            if follows.packed(feed).contains(episode.id) {
                Image(systemName: "books.vertical.fill").font(.ui(11)).foregroundStyle(Palette.muted)
                    .help("Déjà dans un pack").accessibilityLabel("Déjà dans un pack")
            } else if follows.followed(feed)?.fresh.contains(episode.id) == true {
                Text("Nouveau").font(.ui(11, .semibold)).foregroundStyle(Palette.ink).padding(.horizontal, 6).background(Palette.lamp, in: Capsule()).fixedSize()
            }
        }
    }

    private func line(_ number: Int, _ episode: PodcastEpisode, _ title: String) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { draft.chosen.contains(episode.id) },
                                 set: { if $0 { draft.chosen.insert(episode.id) } else { draft.chosen.remove(episode.id) } })) {
                let time = episode.duration.map { Format.duration(($0 / 60).rounded() * 60).replacingOccurrences(of: " min 00", with: " min") } ?? ""
                HStack(spacing: 12) {
                    if slim {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).lineLimit(2)
                            HStack(spacing: 6) {
                                Text(time).font(.ui(12)).foregroundStyle(Palette.muted).monospacedDigit()
                                mark(episode)
                            }
                        }
                        Spacer(minLength: 0)
                    } else {
                        Text("\(number)").foregroundStyle(Palette.muted).monospacedDigit().frame(width: 30, alignment: .leading)
                        Text(title).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 8)
                        mark(episode)
                        Text(time).foregroundStyle(Palette.muted).monospacedDigit()
                    }
                }
                .contentShape(Rectangle())
            }
            .checkbox()
            if !slim { ColorButton(draft: draft, key: episode.id, title: title).disabled(!draft.chosen.contains(episode.id)) }
            AnnounceButton(draft: draft, key: episode.id, title: title)
            ListenButton(id: episode.id, title: title, url: { PodcastDraft.listenURL(episode.url) }, length: episode.duration, clip: draft.clip(episode.id))
            if slim {
                MoreMenu {
                    ColorButton(draft: draft, key: episode.id, title: title).disabled(!draft.chosen.contains(episode.id))
                    CutButton(draft: draft, id: episode.id).disabled(!draft.chosen.contains(episode.id))
                    StartBlockButton(draft: draft, id: episode.id)
                }
            } else {
                CutButton(draft: draft, id: episode.id).disabled(!draft.chosen.contains(episode.id))
                StartBlockButton(draft: draft, id: episode.id)
            }
        }
        .padding(.horizontal, slim ? 6 : 12)
        .frame(height: slim ? 70 : Metrics.line)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        .help(title)
    }
}

struct FilesView: View {
    @Environment(AppModel.self) private var model
    @Bindable var draft: FilesDraft
    @Environment(\.slim) private var slim
    @State private var targeted = false
    /// Lignes cochées, pour agir sur plusieurs fichiers à la fois.
    @State private var marked = Set<String>()

    private var summary: String {
        if draft.items.isEmpty { return "Fichiers audio ou dossier \(Machine.of)" }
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
            LastCreation(draft: draft, podcasts: false)
            CreationSplit(mainTitle: "Histoires") {
                VStack(spacing: slim ? 12 : 16) {
                    identity
                    if !draft.items.isEmpty { items }
                    if !picked.isEmpty { groupActions }
                    ListenBar()
                    dropZone
                }
                .padding(slim ? 12 : 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .card()
            } panel: {
                CreationPanel(draft: draft, count: draft.items.count, unit: "histoire", duration: draft.duration,
                              firstTitle: draft.items.first.flatMap { draft.plan().titles[$0.id.uuidString] } ?? "Titre de l'histoire",
                              start: start) { options }
            }
        }
        .modifier(ListenScope(ids: draft.order))
        .modifier(DraftKeeper(draft: draft, state: draft.state))
        .sheet(item: $draft.coloring) { ColorSheet(draft: draft, key: $0.id, title: $0.title).environment(model) }
        .sheet(item: $draft.trimming) { TrimSheet(draft: draft, line: $0.line) }
    }

    private func start() {
        let result = draft.result()
        model.create(draft, source: .files(result.items), blocks: result.blocks, extras: result.extras, duration: draft.duration)
    }

    @ViewBuilder
    private var options: some View {
        if draft.hasLooks {
            Toggle("Garder les images et annonces d'origine", isOn: $draft.keepsLooks).checkbox()
            Text("Le menu et la voix ne servent alors qu'aux histoires et blocs ajoutés ou renommés.")
                .font(.ui(12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func add(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task {
            let refused = await draft.add(urls)
            if !refused.isEmpty {
                model.notice = Notice(title: "Fichiers ignorés", text: "\(Machine.system) ne sait pas lire : " + refused.prefix(8).joined(separator: ", "))
            } else if let book = draft.books.first {
                let count = draft.books.reduce(0) { $0 + $1.chapters.count }, several = draft.books.count > 1
                model.notice = Notice(title: several ? "\(draft.books.count) livres audio, \(count) chapitres" : "« \(book.title) » contient \(count) chapitres",
                                      text: several ? "Chaque chapitre peut devenir une histoire, dans un bloc par livre." : "Chaque chapitre peut devenir une histoire du pack.",
                                      action: ("Découper en chapitres", { draft.split() }), dismiss: "Garder en entier", destructive: false)
            }
        }
    }

    private var identity: some View {
        HStack(spacing: 16) {
            CoverView(image: draft.cover.flatMap(PlatformImage.init(data:)), size: slim ? 72 : 92)
            VStack(alignment: .leading, spacing: 8) {
                Text("Nom du pack").fontWeight(.semibold)
                TextField("Nom affiché et lu par la boîte", text: $draft.name).font(.ui(15)).modifier(FieldStyle())
                Button("Changer la pochette…") {
                    Panels.open("Choisissez une image pour la pochette.", types: [.image]) { urls in
                        if let url = urls.first, let data = try? Data(contentsOf: url), PlatformImage(data: data) != nil { draft.cover = data }
                    }
                }.buttonStyle(SoftButton())
            }
        }
    }

    private var picked: Set<String> { marked.intersection(draft.order) }

    /// Actions sur les fichiers cochés.
    private var groupActions: some View {
        Row {
            Text(counted(picked.count, "fichier")).fontWeight(.semibold)
            Spacer(minLength: 0)
            Button("Nouveau bloc") { draft.edit { marks, order in marks.gather(picked, in: &order) }; marked = [] }
            Button("Retirer") { draft.edit { marks, order in for id in picked { marks.remove(id, from: &order) } }; marked = [] }
            Button("Tout cocher") { marked = Set(draft.order) }
            Button("Décocher") { marked = [] }
        }
        .buttonStyle(SoftButton(fill: .white))
        .padding(.leading, slim ? 8 : 14).padding(.trailing, 8).padding(.vertical, slim ? 8 : 0)
        .frame(minHeight: 48)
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
        return Group {
            if slim {
                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        mark(id, title)
                        naming(entry, label)
                    }
                    HStack(spacing: 8) {
                        handle(id)
                        Text(Format.duration(draft.kept(id, item.duration))).foregroundStyle(Palette.muted).monospacedDigit().lineLimit(1)
                        Spacer(minLength: 0)
                        sound(item, title)
                        MoreMenu { moves(id) }
                    }
                }
                .padding(.vertical, 10)
            } else {
                HStack(spacing: 8) {
                    mark(id, title)
                    handle(id)
                    naming(entry, label)
                    Text(Format.duration(draft.kept(id, item.duration))).foregroundStyle(Palette.muted).monospacedDigit().lineLimit(1).frame(width: 72, alignment: .trailing)
                    sound(item, title)
                }
                .modifier(HoverActions { moves(id) })
                .frame(height: 48)
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private func mark(_ id: String, _ title: String) -> some View {
        Toggle("Choisir " + title, isOn: Binding(get: { marked.contains(id) }, set: { if $0 { marked.insert(id) } else { marked.remove(id) } }))
            .checkbox(bare: true)
    }
    private func handle(_ id: String) -> some View {
        Image(systemName: "line.3.horizontal").foregroundStyle(Palette.muted).draggable(id).help("Glisser pour changer l'ordre")
    }
    @ViewBuilder
    private func naming(_ entry: Binding<LocalAudio>, _ label: String?) -> some View {
        if let label { Text(label).foregroundStyle(Palette.muted).monospacedDigit().fixedSize() }
        TextField("Titre", text: entry.title).modifier(FieldStyle())
        if entry.wrappedValue.isRemote {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(Palette.ground).help("Nouvel épisode, téléchargé à la création").accessibilityLabel("Nouvel épisode")
        }
    }
    @ViewBuilder
    private func sound(_ item: LocalAudio, _ title: String) -> some View {
        let id = item.id.uuidString
        ListenButton(id: id, title: title, url: { PodcastDraft.listenURL(item.url) }, length: item.duration, clip: draft.clip(id, chapter: item.clip))
        ColorButton(draft: draft, key: id, title: title)
        AnnounceButton(draft: draft, key: id, title: title)
    }
    @ViewBuilder
    private func moves(_ id: String) -> some View {
        CutButton(draft: draft, id: id)
        StartBlockButton(draft: draft, id: id)
        RoundIcon(symbol: "arrow.up", label: "Monter") { draft.edit { marks, order in marks.shift(id, by: -1, in: &order) } }
        RoundIcon(symbol: "arrow.down", label: "Descendre") { draft.edit { marks, order in marks.shift(id, by: 1, in: &order) } }
        RoundIcon(symbol: "xmark", label: "Retirer") { draft.edit { marks, order in marks.remove(id, from: &order) } }
    }

    private var compactDrop: CGFloat { slim && !draft.items.isEmpty ? 60 : 120 }

    private var dropZone: some View {
        VStack(spacing: 10) {
            if !slim || draft.items.isEmpty {
                Text(Machine.isPhone ? "Choisissez vos fichiers audio ou un dossier" : "Déposez vos fichiers audio ou un dossier ici").font(.ui(15, .semibold))
                Text("Plusieurs dossiers, ou des sous-dossiers, deviennent des blocs.").foregroundStyle(Palette.muted)
            }
            Button("Choisir des fichiers…") {
                Panels.open("Choisissez des fichiers audio ou un dossier.", types: [.audio], folders: true, multiple: true, keep: true) { add($0) }
            }.buttonStyle(SoftButton(fill: Palette.strong, text: .white))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: compactDrop, maxHeight: draft.items.isEmpty ? .infinity : compactDrop)
        .background(targeted ? Palette.soft : Color(hex: 0xF0F8F7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.ground, style: StrokeStyle(lineWidth: 2, dash: [6, 5])))
        .acceptsFiles(keep: true, targeted: $targeted) { add($0) }
    }
}
