#if canImport(AppKit)
import AppKit
#endif
import MooniiCore
import SwiftUI

struct BoxView: View {
    @Environment(AppModel.self) private var model
    let box: Box
    @Environment(\.slim) private var slim
    @State private var selection = Set<UUID>()
    @State private var targeted = false
    #if !canImport(AppKit)
    /// Sélection de plusieurs lignes au doigt.
    @State private var picking = false
    #endif

    private var rows: [StoryRow] { model.rows[box.id] ?? [] }
    private var unnamed: Int { rows.filter { $0.title == StoryRow.unknown }.count }
    private var selected: [StoryRow] { rows.filter { selection.contains($0.id) } }

    var body: some View {
        switch box.kind {
        case .flam, .lunii: stories
        case .unreadable(let reason): message("Boîte illisible", reason)
        }
    }

    private func message(_ title: String, _ text: String) -> some View {
        VStack(spacing: 10) {
            Text(title).font(.ui(24, .bold))
            Text(text).font(.ui(15)).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                .textSelection(.enabled)
            HStack(spacing: 10) {
                #if canImport(AppKit)
                if box.denied, let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                    Button("Ouvrir les réglages") { NSWorkspace.shared.open(settings) }.buttonStyle(LampButton())
                }
                #else
                Button("Choisir la boîte…") { Panels.box { model.scan(manual: $0) } }.buttonStyle(LampButton())
                #endif
                Button("Réessayer") { model.scan() }.buttonStyle(SoftButton())
                Button("Tester la connexion") { model.startTest(box) }.buttonStyle(SoftButton())
            }
            .padding(.top, 8)
        }
        .padding(40)
        .frame(maxWidth: 560)
        .card()
    }

    private var stories: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            VStack(spacing: 0) {
                if !slim { columns }
                if rows.isEmpty {
                    Text("Aucune histoire sur cette boîte. Créez un pack, ou déposez-en un ici.")
                        .font(.ui(15)).foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    list
                }
                if unnamed > 0 {
                    Text(model.fetchingTitles ? "Recherche des titres officiels…"
                         : (unnamed == 1 ? "Une histoire n'a pas de titre connu. " : "\(unnamed) histoires n'ont pas de titre connu. ")
                             + (Machine.isTouch ? "Gardez le doigt dessus" : "Faites un clic droit dessus") + ", puis « Renommer… ».")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.top, 12)
                }
                Text((Machine.isTouch ? "Gardez le doigt sur une ligne pour la déplacer ou voir ses actions. " : "Glissez les lignes pour changer l'ordre. ")
                     + "Déposez un \(Machine.packFormats) dans la fenêtre pour l'importer.")
                    .font(.ui(12)).foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.vertical, 12)
            }
            .card()
            .overlay {
                if targeted { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.lamp, lineWidth: 4) }
            }
            // Une seule histoire : les boutons de sa ligne suffisent.
            if selected.count > 1 { groupActions }
        }
        .acceptsFiles(targeted: $targeted) { model.importPacks($0, to: box) }
    }

    private var header: some View {
        PageHeader(title: box.name, subtitle: "\(rows.count) histoire\(rows.count > 1 ? "s" : ""), firmware \(box.device?.firmware ?? "?")",
                   symbol: box.symbol) {
            if let space = model.capacity[box.id], space.total > 0 {
                VStack(spacing: 6) {
                    HStack {
                        Text("\(Format.bytes(space.free)) libres")
                        Spacer(minLength: 4)
                        Text("sur \(Format.bytes(space.total))").foregroundStyle(Palette.muted)
                    }
                    .font(.ui(12))
                    .lineLimit(1)
                    Bar(value: 1 - Double(space.free) / Double(space.total), fill: Palette.ground, track: Palette.soft)
                }
                .frame(minWidth: 130, maxWidth: 210)
            }
            #if !canImport(AppKit)
            // Un menu : en portrait, tous les boutons ne tiendraient pas.
            if picking {
                Button("OK") { picking = false; selection = [] }.buttonStyle(SoftButton())
            } else {
                Menu {
                    Button("Sélectionner plusieurs histoires", systemImage: "checkmark.circle") { picking = true }.disabled(rows.isEmpty)
                    care
                    Button("Débrancher la boîte", systemImage: "cable.connector.slash") { model.eject(box) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
                        .frame(width: Metrics.icon, height: Metrics.icon).background(Palette.soft, in: Circle())
                }
                .accessibilityLabel("Autres actions")
            }
            #else
            Menu { care } label: { Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)) }
                .menuIndicator(.hidden).buttonStyle(.plain)
                .frame(width: Metrics.icon, height: Metrics.icon).background(Palette.soft, in: Circle())
                .help("Sauvegarder ou tester la boîte").accessibilityLabel("Autres actions")
            Button("Éjecter") { model.eject(box) }.buttonStyle(SoftButton())
            #endif
            Button("Importer un pack…") { model.choosingPack = box }.buttonStyle(LampButton())
        }
    }

    @ViewBuilder
    private var care: some View {
        Button("Sauvegarder toute la boîte…", systemImage: "externaldrive.badge.checkmark") { model.backupBox(box) }.disabled(rows.isEmpty)
        Button("Tester la connexion…", systemImage: "stethoscope") { model.startTest(box) }
    }

    private var columns: some View {
        HStack(spacing: 10) {
            Text("Histoire").frame(maxWidth: .infinity, alignment: .leading)
            Text("Origine").frame(width: StoryLine.origin, alignment: .leading)
            Text("Taille").frame(width: StoryLine.size, alignment: .leading)
            Text("État").frame(width: StoryLine.state, alignment: .leading)
            Text("Actions").frame(width: StoryLine.actions, alignment: .leading)
        }
        .font(.ui(11, .semibold))
        .foregroundStyle(Palette.muted)
        .padding(.horizontal, 20)
        .frame(height: 34)
    }

    /// Une histoire masquée reste parmi les masquées : la boîte tient deux listes séparées.
    private func canMove(_ row: StoryRow, by offset: Int) -> Bool {
        guard let i = rows.firstIndex(where: { $0.id == row.id }), rows.indices.contains(i + offset) else { return false }
        return rows[i + offset].story.hidden == row.story.hidden
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(rows) { row in
                StoryLine(row: row, cover: model.cover(story: row.id),
                          canRise: canMove(row, by: -1), canSink: canMove(row, by: 1),
                          rise: { model.shift(box, [row.id], by: -1) }, sink: { model.shift(box, [row.id], by: 1) },
                          night: { model.setNightMode(box, [row.id], !row.story.nightMode) },
                          save: { model.saveToMac(box, [row.id]) }, saved: model.packs.contains { $0.story == row.id },
                          remove: { model.confirmRemoval(box, [row.id]) })
                    .tag(row.id)
            }
            .onMove { from, to in
                var order = rows
                order.move(fromOffsets: from, toOffset: to)
                model.reorder(box, order)
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: UUID.self) { ids in
            if !ids.isEmpty { menu(ids) }
        }
        #if canImport(AppKit)
        .onDeleteCommand { if !selection.isEmpty { model.confirmRemoval(box, selection) } }
        #else
        .environment(\.editMode, .constant(picking ? .active : .inactive))
        #endif
    }

    @ViewBuilder
    private func menu(_ ids: Set<UUID>) -> some View {
        let chosen = rows.filter { ids.contains($0.id) }
        Button("Monter") { model.shift(box, ids, by: -1) }
        Button("Descendre") { model.shift(box, ids, by: 1) }
        Divider()
        nightButton(chosen)
        hideButton(chosen)
        Divider()
        Button("Copier " + Machine.on) { model.saveToMac(box, ids) }
        if let one = chosen.first, chosen.count == 1 { Button("Renommer…") { model.renaming = Renaming(id: one.id, title: one.title) } }
        Divider()
        Button("Supprimer…", role: .destructive) { model.confirmRemoval(box, ids) }
    }

    @ViewBuilder
    private func nightButton(_ chosen: [StoryRow]) -> some View {
        let able = chosen.filter { $0.story.isLuniiFormat }
        let on = !able.isEmpty && able.allSatisfy { $0.story.nightMode }
        Button(on ? "Retirer du mode nuit" : "Mode nuit") { model.setNightMode(box, Set(able.map(\.id)), !on) }.disabled(able.isEmpty)
    }

    private func hideButton(_ chosen: [StoryRow]) -> some View {
        let hidden = chosen.allSatisfy { $0.story.hidden }
        return Button(hidden ? "Afficher" : "Masquer") { model.setHidden(box, Set(chosen.map(\.id)), !hidden) }
    }

    /// Actions sur plusieurs histoires sélectionnées à la fois.
    private var groupActions: some View {
        Row {
            Text("\(selected.count) histoires").fontWeight(.semibold).lineLimit(1)
            Spacer(minLength: 0)
            #if canImport(AppKit)
            Button("Monter") { model.shift(box, selection, by: -1) }
            Button("Descendre") { model.shift(box, selection, by: 1) }
            #endif
            nightButton(selected)
            hideButton(selected)
            Button("Copier " + Machine.on) { model.saveToMac(box, selection) }
            Button("Supprimer…") { model.confirmRemoval(box, selection) }.buttonStyle(SoftButton(fill: Palette.dangerSoft, text: Palette.danger))
        }
        .buttonStyle(SoftButton())
        .actionBar()
    }
}

private struct StoryLine: View {
    static let origin: CGFloat = 90, size: CGFloat = 70, state: CGFloat = 122, actions: CGFloat = Metrics.iconRow

    let row: StoryRow
    let cover: PlatformImage?
    let canRise, canSink: Bool
    let rise, sink, night, save: () -> Void
    /// Une copie est déjà dans l'audiothèque.
    let saved: Bool
    let remove: () -> Void
    @Environment(\.slim) private var slim
    @Environment(\.backgroundProminence) private var prominence
    /// Ligne sélectionnée dans la fenêtre active : fond foncé, texte blanc.
    private var selected: Bool { prominence == .increased }

    private var state: String {
        if !row.story.exists { return "Fichiers manquants" }
        if row.story.hidden { return "Masquée" }
        if let added = row.added, Date().timeIntervalSince(added) < 600 { return "Ajoutée à l'instant" }
        return row.story.nightMode ? "Mode nuit" : ""
    }

    var body: some View { if slim { small } else { full } }

    /// Sur petit écran : les colonnes deviennent une deuxième ligne, et les actions un menu.
    private var small: some View {
        HStack(spacing: 10) {
            CoverView(image: cover, size: 46, faded: row.story.hidden)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).fontWeight(.semibold).lineLimit(2)
                Text([row.origin.title, row.size.map(Format.bytes) ?? "", state].filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(.ui(12)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MoreMenu { actions }
        }
        .foregroundStyle(row.story.hidden ? Palette.muted : Palette.ink)
        .frame(minHeight: 58)
    }

    private var full: some View {
        let quiet = selected ? Color.white : Palette.muted
        return HStack(spacing: 10) {
            HStack(spacing: 12) {
                CoverView(image: cover, faded: row.story.hidden)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).fontWeight(.semibold).lineLimit(1)
                    if row.episodes > 0 {
                        Text("\(row.episodes) \(row.origin == .podcast ? "épisode" : "histoire")\(row.episodes > 1 ? "s" : "")")
                            .font(.ui(12)).foregroundStyle(quiet)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.origin.title).lineLimit(1).frame(width: Self.origin, alignment: .leading)
            Text(row.size.map(Format.bytes) ?? "…").monospacedDigit().lineLimit(1).frame(width: Self.size, alignment: .leading)
            Text(state).lineLimit(1).frame(width: Self.state, alignment: .leading)
            buttons
        }
        .foregroundStyle(selected ? Color.white : row.story.hidden ? Palette.muted : Palette.ink)
        .frame(height: 52)
    }

    private var buttons: some View {
        HStack(spacing: 5) { actions }.frame(width: Self.actions, alignment: .leading)
    }

    @ViewBuilder
    private var actions: some View {
        RoundIcon(symbol: "arrow.up", label: "Monter", action: rise).disabled(!canRise)
        RoundIcon(symbol: "arrow.down", label: "Descendre", action: sink).disabled(!canSink)
        RoundIcon(symbol: row.story.nightMode ? "moon.fill" : "moon",
                  label: !row.story.isLuniiFormat ? "Mode nuit indisponible pour cette histoire"
                      : row.story.nightMode ? "Mode nuit activé, \(Machine.isTouch ? "toucher" : "cliquer") pour le retirer" : "Mode nuit",
                  fill: row.story.nightMode ? Palette.lamp : Palette.soft, action: night)
            .disabled(!row.story.isLuniiFormat)
        RoundIcon(symbol: saved ? "checkmark.circle" : "square.and.arrow.down", label: saved ? "Déjà dans l'audiothèque" : "Copier " + Machine.on, action: save)
            .disabled(saved || !row.story.exists)
        RoundIcon(symbol: "trash", label: "Supprimer…", fill: Palette.dangerSoft, tint: Palette.danger, action: remove)
    }
}
