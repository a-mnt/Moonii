import MooniiCore
import SwiftUI

/// Tous les packs créés ou importés dans Moonii, prêts à être copiés sur une boîte.
struct AudiothequeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.slim) private var slim
    @State private var search = ""
    @State private var chosen = Set<URL>()
    @State private var targeted = false

    private enum Sort: String, CaseIterable, Identifiable {
        case date = "Plus récents", title = "Titre", size = "Taille"
        var id: String { rawValue }
    }
    @State private var sort = Sort.date

    private enum Display: String { case list = "liste", tiles = "tuiles" }
    @AppStorage("audiotheque.affichage") private var display = Display.list

    private var folder: PackFolder? { model.openFolder.flatMap { id in model.folders.first { $0.id == id } } }
    /// Dossiers affichés : à la racine, hors recherche.
    private var folders: [PackFolder] {
        folder == nil && search.isEmpty ? model.folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : []
    }

    /// Le dossier ouvert, ou les packs sans dossier. Une recherche porte sur toute l'audiothèque.
    private var packs: [PackInfo] {
        let found: [PackInfo]
        if !search.isEmpty { found = model.packs.filter { model.title($0).localizedStandardContains(search) } } else if let folder {
            found = model.contents(of: folder)
        } else {
            let filed = Set(model.folders.flatMap(\.files))
            found = model.packs.filter { !filed.contains($0.id.lastPathComponent) }
        }
        switch sort {
        case .date: return found
        case .title: return found.sorted { model.title($0).localizedStandardCompare(model.title($1)) == .orderedAscending }
        case .size: return found.sorted { $0.bytes > $1.bytes }
        }
    }
    private var picked: [PackInfo] { model.packs.filter { chosen.contains($0.id) } }
    private var summary: String {
        if model.addingPacks { return "Import en cours…" }
        if model.openingPack { return "Ouverture du pack…" }
        return model.packs.isEmpty ? "Vos packs créés et importés"
            : counted(model.packs.count, "pack") + ", " + Format.bytes(model.packs.reduce(0) { $0 + $1.bytes })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Audiothèque", subtitle: summary, symbol: "books.vertical") {
                if model.addingPacks || model.openingPack { ProgressView().controlSize(.small) }
                TextField("Rechercher", text: $search).modifier(FieldStyle()).frame(maxWidth: slim ? .infinity : 180).fillsLine()
                Button("Importer des packs…") {
                    Panels.open("Choisissez un ou plusieurs packs \(Machine.packFormats).", types: Panels.packs, multiple: true) { model.addPacks($0) }
                }
                .buttonStyle(LampButton())
                .disabled(model.addingPacks)
            }
            tools
            VStack(spacing: 0) {
                if model.packs.isEmpty, folders.isEmpty, folder == nil {
                    empty("Votre audiothèque est vide", "Créez un pack, ou déposez ici des packs \(Machine.packFormats) déjà réalisés.")
                } else if packs.isEmpty, !search.isEmpty {
                    empty("Aucun résultat", "Aucun titre ne contient « \(search) ».")
                } else if packs.isEmpty, folders.isEmpty {
                    empty("Ce dossier est vide", "Importez des packs ici, ou utilisez « Ranger dans » sur un pack de l'audiothèque.")
                } else if display == .tiles {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: slim ? 140 : 165), spacing: 14, alignment: .top)], spacing: 14) {
                            ForEach(folders) { tile($0) }
                            ForEach(packs) { tile($0) }
                        }
                        .padding(slim ? 12 : 18)
                    }
                } else {
                    if !slim { columns }
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(folders) { line($0) }
                            ForEach(packs) { line($0) }
                        }
                    }
                }
            }
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .card()
            .overlay {
                if targeted { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.lamp, lineWidth: 4) }
            }
            if !picked.isEmpty { actions }
        }
        .acceptsFiles(targeted: $targeted) { model.addPacks($0) }
        .onChange(of: model.openFolder) { _, _ in chosen = [] }
        .task { model.loadPacks() }
    }

    // MARK: Dossiers et affichage

    private var tools: some View {
        Row {
            if let folder {
                Button { model.openFolder = nil } label: { Label("Audiothèque", systemImage: "chevron.left") }.buttonStyle(SoftButton(fill: .white))
                Label(folder.name, systemImage: "folder.fill").font(.ui(15, .bold)).foregroundStyle(.white).lineLimit(1)
            }
            Spacer(minLength: 0)
            // Sur fond blanc comme les boutons voisins : le style du système se perd sur le vert.
            Menu {
                Picker("Trier", selection: $sort) { ForEach(Sort.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.inline)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 11, weight: .semibold))
                    Text(sort.rawValue)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.muted)
                }
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(SoftButton(fill: .white)).fixedSize()
            .help("Trier les packs").accessibilityLabel("Trier : " + sort.rawValue)
            HStack(spacing: 0) {
                displayButton(.list, "list.bullet", "Liste")
                displayButton(.tiles, "square.grid.2x2", "Tuiles")
            }
            .background(.white, in: Capsule())
            if let folder {
                if !packs.isEmpty { Button("Tout cocher") { chosen = Set(packs.map(\.id)) }.buttonStyle(SoftButton(fill: .white)) }
                RoundIcon(symbol: "pencil", label: "Renommer le dossier", fill: .white) { model.namingFolder = FolderNaming(folder: folder) }
                RoundIcon(symbol: "folder.badge.minus", label: "Supprimer le dossier, sans ses packs", fill: .white) { model.remove(folder) }
            } else {
                Button("Nouveau dossier…") { model.namingFolder = FolderNaming() }.buttonStyle(SoftButton(fill: .white))
            }
        }
    }

    private func displayButton(_ value: Display, _ symbol: String, _ label: String) -> some View {
        Button { display = value } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(display == value ? Color.white : Palette.ink)
                .frame(width: Metrics.button + 8, height: Metrics.button)
                .background(display == value ? Palette.strong : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(label).accessibilityLabel(label)
        .accessibilityAddTraits(display == value ? .isSelected : [])
    }

    private func summary(_ folder: PackFolder) -> String {
        let inside = model.contents(of: folder)
        return inside.isEmpty ? "Vide" : counted(inside.count, "pack") + ", " + Format.bytes(inside.reduce(0) { $0 + $1.bytes })
    }

    /// Ouvre au clic, et reçoit les packs qu'on y glisse.
    private func opening<Content: View>(_ folder: PackFolder, @ViewBuilder _ content: () -> Content) -> some View {
        Button { model.openFolder = folder.id } label: { content().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityLabel("Dossier \(folder.name), " + summary(folder))
            .dropDestination(for: String.self) { names, _ in
                // Un pack coché emmène les autres packs cochés.
                let ticked = picked.map(\.id.lastPathComponent)
                let moved = names.flatMap { ticked.contains($0) ? ticked : [$0] }.filter { name in model.packs.contains { $0.id.lastPathComponent == name } }
                guard !moved.isEmpty else { return false }
                model.move(moved, to: folder.id)
                chosen = []
                return true
            } isTargeted: { _ in }
            .contextMenu {
                Button("Ouvrir") { model.openFolder = folder.id }
                Button("Renommer…") { model.namingFolder = FolderNaming(folder: folder) }
                Divider()
                Button("Supprimer le dossier…", role: .destructive) { model.remove(folder) }
            }
    }

    /// Pochettes des premiers packs qui en ont une.
    private func images(_ folder: PackFolder) -> [PlatformImage] {
        Array(model.contents(of: folder).lazy.compactMap { model.cover($0) }.prefix(4))
    }

    private func line(_ folder: PackFolder) -> some View {
        opening(folder) {
            HStack(spacing: 12) {
                FolderIcon(images: images(folder)).frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(folder.name).fontWeight(.semibold).lineLimit(1)
                    Text(summary(folder)).font(.ui(12)).foregroundStyle(Palette.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, slim ? 12 : 18)
            .frame(height: slim ? 72 : 56)
            .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        }
    }

    private func tile(_ folder: PackFolder) -> some View {
        opening(folder) {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear.aspectRatio(1, contentMode: .fit).overlay { FolderIcon(images: images(folder)) }
                names(folder.name, summary(folder), symbol: "folder.fill")
            }
        }
    }

    private func names(_ title: String, _ text: String, symbol: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.ui(12)).foregroundStyle(Palette.muted) }
                Text(title).fontWeight(.semibold).lineLimit(2)
            }
            Text(text).font(.ui(12)).foregroundStyle(Palette.muted).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ticked(_ pack: PackInfo) -> Binding<Bool> {
        Binding(get: { chosen.contains(pack.id) }, set: { if $0 { chosen.insert(pack.id) } else { chosen.remove(pack.id) } })
    }

    private func tile(_ pack: PackInfo) -> some View {
        let on = chosen.contains(pack.id)
        return VStack(alignment: .leading, spacing: 8) {
            Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                if let image = model.cover(pack) { Image(platform: image).resizable().aspectRatio(contentMode: .fill) } else {
                    ZStack {
                        Palette.soft
                        Image(systemName: "book.closed").font(.system(size: 44)).foregroundStyle(Palette.muted)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Palette.lamp : Palette.line, lineWidth: on ? 4 : 1) }
            .contentShape(Rectangle())
            .onTapGesture { ticked(pack).wrappedValue.toggle() }
            .accessibilityHidden(true)
            .overlay(alignment: .topLeading) {
                Toggle("Choisir " + model.title(pack), isOn: ticked(pack)).checkbox(bare: true)
                    .padding(5).background(.white, in: RoundedRectangle(cornerRadius: 9, style: .continuous)).padding(8)
            }
            HStack(alignment: .top, spacing: 6) {
                names(model.title(pack), tileDetails(pack))
                MoreMenu { menu(pack) }
            }
            copyButton(pack, wide: true)
        }
        .draggable(pack.id.lastPathComponent)
        .contextMenu { menu(pack) }
    }

    private func tileDetails(_ pack: PackInfo) -> String {
        ([pack.limit != nil ? "Sauvegarde" : pack.episodeCount > 0 ? counted(pack.episodeCount, "histoire") : Format.bytes(pack.bytes)]
            + model.connected.filter { model.isOnBox(pack.story, $0) }.map { "sur " + $0.name }).joined(separator: ", ")
    }

    @ViewBuilder
    private func places(_ packs: [PackInfo]) -> some View {
        let homes = Set(packs.map { model.folder(of: $0)?.id })
        ForEach(model.folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { folder in
            Button(folder.name) { file(packs, in: folder.id) }.disabled(homes == [folder.id])
        }
        if !model.folders.isEmpty { Divider() }
        Button("Nouveau dossier…") { model.namingFolder = FolderNaming(packs: packs); chosen = [] }
        if homes != [nil] { Button("Sortir du dossier") { file(packs, in: nil) } }
    }
    private func file(_ packs: [PackInfo], in folder: UUID?) {
        model.move(packs, to: folder)
        chosen = []
    }

    private func empty(_ title: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.ui(20, .bold))
            Text(text).foregroundStyle(Palette.muted)
        }
        .multilineTextAlignment(.center)
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static let origin: CGFloat = 90, size: CGFloat = 70, date: CGFloat = 100, buttons: CGFloat = Metrics.iconRow

    private var columns: some View {
        HStack(spacing: 10) {
            Text("Pack").frame(maxWidth: .infinity, alignment: .leading)
            Text("Origine").frame(width: Self.origin, alignment: .leading)
            Text("Taille").frame(width: Self.size, alignment: .leading)
            Text("Ajouté le").frame(width: Self.date, alignment: .leading)
            Text("Actions").frame(width: Self.buttons, alignment: .leading)
        }
        .font(.ui(11, .semibold))
        .foregroundStyle(Palette.muted)
        .padding(.horizontal, 18)
        .frame(height: 34)
    }

    private func details(_ pack: PackInfo) -> String {
        var parts: [String] = []
        if slim { parts += [Format.bytes(pack.bytes), pack.created.formatted(date: .abbreviated, time: .omitted)] }
        if let limit = pack.limit { parts.append(limit.title) }
        if pack.episodeCount > 0 { parts.append(counted(pack.episodeCount, "histoire")) }
        let waiting = Follows.shared.waiting(pack.story)
        if waiting > 0 { parts.append(waiting == 1 ? "un nouvel épisode à ajouter" : "\(waiting) nouveaux épisodes à ajouter") }
        if !search.isEmpty, let folder = model.folder(of: pack) { parts.append("dossier " + folder.name) }
        for box in model.connected where model.isOnBox(pack.story, box) { parts.append("sur " + box.name) }
        return parts.joined(separator: ", ")
    }

    private func line(_ pack: PackInfo) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: ticked(pack)) {
                HStack(spacing: 12) {
                    CoverView(image: model.cover(pack))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.title(pack)).fontWeight(.semibold).lineLimit(slim ? 2 : 1)
                        let text = details(pack)
                        if !text.isEmpty { Text(text).font(.ui(12)).foregroundStyle(Palette.muted).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .checkbox()
            .frame(maxWidth: .infinity, alignment: .leading)
            if !slim {
                Text(model.origin(pack).title).lineLimit(1).frame(width: Self.origin, alignment: .leading)
                Text(Format.bytes(pack.bytes)).monospacedDigit().lineLimit(1).frame(width: Self.size, alignment: .leading)
                Text(pack.created.formatted(date: .abbreviated, time: .omitted)).lineLimit(1).frame(width: Self.date, alignment: .leading)
            }
            HStack(spacing: 5) {
                copyButton(pack)
                if slim { MoreMenu { menu(pack) } } else {
                // Sans ces deux boutons, les suivants gardent leur place d'une ligne à l'autre.
                Group {
                    RoundIcon(symbol: "play.fill", label: "Essayer comme sur la boîte") { model.trying = pack }
                    RoundIcon(symbol: "pencil", label: "Modifier") { model.edit(pack) }.disabled(model.openingPack)
                }
                .disabled(!pack.editable).opacity(pack.editable ? 1 : 0).accessibilityHidden(!pack.editable)
                RoundIcon(symbol: Files.symbol, label: Files.label) { Files.show(pack.id) }
                RoundIcon(symbol: "trash", label: "Supprimer…", fill: Palette.dangerSoft, tint: Palette.danger) { model.confirmTrash([pack]) }
                }
            }
            .frame(width: slim ? nil : Self.buttons, alignment: .leading)
        }
        .padding(.horizontal, slim ? 12 : 18)
        .frame(height: slim ? 72 : 56)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        .contentShape(Rectangle())
        .draggable(pack.id.lastPathComponent)
        .contextMenu { menu(pack) }
    }

    /// `wide` : avec son nom, pour les tuiles.
    @ViewBuilder
    private func copyButton(_ pack: PackInfo, wide: Bool = false) -> some View {
        let hosts = model.hosts(pack)
        if hosts.count > 1 {
            Menu {
                ForEach(hosts) { box in Button("Copier sur \(box.name)") { model.send([pack], to: box) } }
            } label: {
                if wide { Text("Copier vers…") } else { Image(systemName: "arrow.down.to.line") }
            }
            .menuIndicator(.hidden).buttonStyle(.plain)
            .frame(width: wide ? nil : Metrics.icon, height: Metrics.icon)
            .frame(maxWidth: wide ? .infinity : nil)
            .background(Palette.lamp, in: Capsule()).help("Copier sur une boîte")
        } else if wide {
            if let box = hosts.first {
                Button { model.send([pack], to: box) } label: { Text("Copier sur \(box.name)").lineLimit(1).frame(maxWidth: .infinity) }.buttonStyle(LampButton())
            }
        } else {
            RoundIcon(symbol: "arrow.down.to.line", label: hosts.first.map { "Copier sur \($0.name)" } ?? (pack.limit.map { $0.title + ". Branchez cette boîte." } ?? "Branchez une boîte pour copier ce pack"),
                      fill: Palette.lamp) { if let box = hosts.first { model.send([pack], to: box) } }
                .disabled(hosts.isEmpty)
        }
    }

    @ViewBuilder
    private func menu(_ pack: PackInfo) -> some View {
        if pack.editable {
            Button("Essayer") { model.trying = pack }
            Button("Modifier") { model.edit(pack) }.disabled(model.openingPack)
            if Follows.shared.source(pack.story) != nil { Button("Ajouter les nouveaux épisodes…") { model.update(pack) }.disabled(model.openingPack) }
        }
        Menu("Ranger dans") { places([pack]) }
        Button(Files.label) { Files.show(pack.id) }
        Button("Renommer…") { model.renaming = Renaming(id: pack.story, title: model.title(pack)) }
        Divider()
        Button("Supprimer…", role: .destructive) { model.confirmTrash([pack]) }
    }

    private var actions: some View {
        Row {
            Text(counted(picked.count, "pack") + ", " + Format.bytes(picked.reduce(0) { $0 + $1.bytes })).fontWeight(.semibold)
            Spacer(minLength: 0)
            Button("Tout décocher") { chosen = [] }.buttonStyle(SoftButton())
            Menu("Ranger dans") { places(picked) }.fixedSize()
            Button("Supprimer…") { model.confirmTrash(picked) }.buttonStyle(SoftButton(fill: Palette.dangerSoft, text: Palette.danger))
            if model.connected.count > 1 {
                Menu("Copier vers") {
                    ForEach(model.connected) { box in Button("\(box.name) \(box.id)") { send(to: box) } }
                }
                .fixedSize()
            } else {
                Button(model.connected.first.map { "Copier sur \($0.name)" } ?? "Branchez une boîte") { if let box = model.connected.first { send(to: box) } }
                    .buttonStyle(LampButton())
                    .disabled(model.connected.isEmpty)
            }
        }
        .actionBar()
    }

    private func send(to box: Box) {
        model.send(picked, to: box)
        chosen = []
    }
}

/// Icône d'un dossier, composée des pochettes de ses histoires : une seule en grand, deux côte à côte, ou une mosaïque.
/// Sans aucune pochette, un dossier jaune.
private struct FolderIcon: View {
    let images: [PlatformImage]

    var body: some View {
        GeometryReader { space in
            let side = min(space.size.width, space.size.height), gap = max(1, side * 0.02), half = (side - gap) / 2
            Group {
                switch images.count {
                case 0:
                    ZStack {
                        Palette.lamp
                        Image(systemName: "folder.fill").font(.system(size: side * 0.42)).foregroundStyle(Palette.ink)
                    }
                case 1: piece(0, side, side)
                case 2:
                    HStack(spacing: gap) {
                        piece(0, half, side)
                        piece(1, half, side)
                    }
                default:
                    VStack(spacing: gap) {
                        HStack(spacing: gap) {
                            piece(0, half, half)
                            piece(1, half, half)
                        }
                        HStack(spacing: gap) {
                            piece(2, images.count == 3 ? side : half, half)
                            if images.count > 3 { piece(3, half, half) }
                        }
                    }
                }
            }
            .frame(width: side, height: side)
            .background(.white)
            .clipShape(RoundedRectangle(cornerRadius: max(9, side * 0.09), style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                // Petite marque jaune : sans elle, un dossier d'un seul pack ressemblerait à ce pack.
                if !images.isEmpty {
                    let badge = max(16, side * 0.2)
                    Image(systemName: "folder.fill").font(.system(size: badge * 0.52)).foregroundStyle(Palette.ink)
                        .frame(width: badge, height: badge).background(Palette.lamp, in: Circle())
                        .padding(side * 0.04)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func piece(_ index: Int, _ width: CGFloat, _ height: CGFloat) -> some View {
        Image(platform: images[index]).resizable().aspectRatio(contentMode: .fill).frame(width: width, height: height).clipped()
    }
}
