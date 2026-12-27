import AppKit
import MooniiCore
import SwiftUI

/// Tous les packs créés ou importés dans Moonii, prêts à être copiés sur une boîte.
struct AudiothequeView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var chosen = Set<URL>()
    @State private var targeted = false

    private enum Sort: String, CaseIterable, Identifiable {
        case date = "Plus récents", title = "Titre", size = "Taille"
        var id: String { rawValue }
    }
    @State private var sort = Sort.date

    private var packs: [PackInfo] {
        let found = search.isEmpty ? model.packs : model.packs.filter { model.title($0).localizedStandardContains(search) }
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
                Picker("Trier", selection: $sort) { ForEach(Sort.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().fixedSize()
                TextField("Rechercher", text: $search).modifier(FieldStyle()).frame(maxWidth: 180)
                Button("Importer des packs…") {
                    model.addPacks(Panels.open("Choisissez un ou plusieurs packs .zip, .7z ou .pk.", types: Panels.packs, multiple: true))
                }
                .buttonStyle(LampButton())
                .disabled(model.addingPacks)
            }
            VStack(spacing: 0) {
                if model.packs.isEmpty {
                    empty("Votre audiothèque est vide", "Créez un pack, ou déposez ici des packs .zip, .7z ou .pk déjà réalisés.")
                } else if packs.isEmpty {
                    empty("Aucun résultat", "Aucun titre ne contient « \(search) ».")
                } else {
                    columns
                    ScrollView {
                        LazyVStack(spacing: 0) { ForEach(packs) { line($0) } }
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
        .dropDestination(for: URL.self) { urls, _ in
            model.addPacks(urls)
            return true
        } isTargeted: { targeted = $0 }
        .task { model.loadPacks() }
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

    private static let origin: CGFloat = 90, size: CGFloat = 70, date: CGFloat = 100, buttons: CGFloat = 165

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
        if pack.episodeCount > 0 { parts.append(counted(pack.episodeCount, "histoire")) }
        for box in model.connected where model.isOnBox(pack.story, box) { parts.append("sur " + box.name) }
        return parts.joined(separator: ", ")
    }

    private func line(_ pack: PackInfo) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { chosen.contains(pack.id) },
                                 set: { if $0 { chosen.insert(pack.id) } else { chosen.remove(pack.id) } })) {
                HStack(spacing: 12) {
                    CoverView(image: model.cover(pack))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.title(pack)).fontWeight(.semibold).lineLimit(1)
                        let text = details(pack)
                        if !text.isEmpty { Text(text).font(.ui(12)).foregroundStyle(Palette.muted).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .toggleStyle(.checkbox)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(model.origin(pack).title).lineLimit(1).frame(width: Self.origin, alignment: .leading)
            Text(Format.bytes(pack.bytes)).monospacedDigit().lineLimit(1).frame(width: Self.size, alignment: .leading)
            Text(pack.created.formatted(date: .abbreviated, time: .omitted)).lineLimit(1).frame(width: Self.date, alignment: .leading)
            HStack(spacing: 5) {
                if model.connected.count > 1 {
                    Menu {
                        ForEach(model.connected) { box in Button("Copier sur \(box.name)") { model.send([pack], to: box) } }
                    } label: { Image(systemName: "arrow.down.to.line") }
                    .menuIndicator(.hidden).buttonStyle(.plain)
                    .frame(width: 28, height: 28).background(Palette.lamp, in: Circle()).help("Copier sur une boîte")
                } else {
                    RoundIcon(symbol: "arrow.down.to.line", label: model.connected.first.map { "Copier sur \($0.name)" } ?? "Branchez une boîte pour copier ce pack",
                              fill: Palette.lamp) { if let box = model.connected.first { model.send([pack], to: box) } }
                        .disabled(model.connected.isEmpty)
                }
                RoundIcon(symbol: "play.fill", label: pack.editable ? "Essayer comme sur la boîte" : "Ce format ne peut pas être essayé ici") { model.trying = pack }
                    .disabled(!pack.editable)
                RoundIcon(symbol: "pencil", label: pack.editable ? "Modifier" : "Ce format de pack ne peut pas être modifié") { model.edit(pack) }
                    .disabled(!pack.editable || model.openingPack)
                RoundIcon(symbol: "folder", label: "Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([pack.id]) }
                RoundIcon(symbol: "trash", label: "Supprimer…", fill: Palette.dangerSoft, tint: Palette.danger) { model.confirmTrash([pack]) }
            }
            .frame(width: Self.buttons, alignment: .leading)
        }
        .padding(.horizontal, 18)
        .frame(height: 56)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Essayer") { model.trying = pack }.disabled(!pack.editable)
            Button("Modifier") { model.edit(pack) }.disabled(!pack.editable || model.openingPack)
            Button("Renommer…") { model.renaming = Renaming(id: pack.story, title: model.title(pack)) }
            Divider()
            Button("Supprimer…", role: .destructive) { model.confirmTrash([pack]) }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Text(counted(picked.count, "pack") + ", " + Format.bytes(picked.reduce(0) { $0 + $1.bytes })).fontWeight(.semibold)
            Spacer()
            Button("Tout décocher") { chosen = [] }.buttonStyle(SoftButton())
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
        .padding(.leading, 20).padding(.trailing, 12)
        .frame(height: 56)
        .background(.white, in: Capsule())
    }

    private func send(to box: Box) {
        model.send(picked, to: box)
        chosen = []
    }
}
