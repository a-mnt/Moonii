import MooniiCore
import SwiftUI

/// Choix d'un ou plusieurs packs à copier : ceux créés avec Moonii, ou un fichier du Mac.
struct PackPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let box: Box
    @State private var chosen = Set<URL>()
    @State private var deleting: PackInfo?

    private var picked: [PackInfo] { model.packs.filter { chosen.contains($0.id) } }

    var body: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Importer un pack").font(.ui(20, .bold)).accessibilityAddTraits(.isHeader)
                Text("Vers \(box.name). " + (model.packs.isEmpty ? "Choisissez un fichier \(Machine.of)."
                    : counted(model.packs.count, "pack") + " dans l'audiothèque, " + counted(picked.count, "coché") + ".")).foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            HStack(spacing: Machine.isPhone ? 6 : 10) {
                Button(Machine.isPhone ? "Fichier…" : "Choisir un fichier…") {
                    Panels.open("Choisissez un ou plusieurs packs \(Machine.packFormats).", types: Panels.packs, multiple: true) { files in
                        dismiss()
                        model.importPacks(files, to: box)
                    }
                }
                .buttonStyle(SoftButton(fill: .white))
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(SoftButton(fill: .white)).keyboardShortcut(.cancelAction)
                Button(picked.count > 1 ? "Transférer \(picked.count) packs" : "Transférer") {
                    let packs = picked
                    dismiss()
                    model.transfer(packs, to: box)
                }
                .buttonStyle(LampButton())
                .disabled(picked.isEmpty)
            }
        }
        .padding(20)
        .sheetSize(620, 520)
        .font(.ui(13))
        .foregroundStyle(Palette.ink)
        .tint(Palette.strong)
        .background(Palette.soft)
        .preferredColorScheme(.light)
        .task { model.loadPacks() }
        .alert("Supprimer « \(deleting?.title ?? "") » \(Machine.of) ?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { pack in
            Button(Machine.isTouch ? "Supprimer" : "Mettre à la corbeille", role: .destructive) { chosen.remove(pack.id); model.trash(pack) }
            Button("Annuler", role: .cancel) {}
        } message: { _ in Text("L'histoire reste sur la boîte si elle y est déjà.") }
    }

    @ViewBuilder
    private var content: some View {
        if model.packs.isEmpty {
            VStack(spacing: 8) {
                Text("Aucun pack enregistré").font(.ui(17, .bold))
                Text("Les packs que vous créez ou importez apparaîtront ici.").foregroundStyle(Palette.muted)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.packs) { line($0) }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private func line(_ pack: PackInfo) -> some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { chosen.contains(pack.id) },
                                 set: { if $0 { chosen.insert(pack.id) } else { chosen.remove(pack.id) } })) {
                HStack(spacing: 12) {
                    CoverView(image: model.cover(pack))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.title(pack)).fontWeight(.semibold).lineLimit(1)
                        Text(details(pack)).font(.ui(12)).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .checkbox()
            .disabled(!model.accepts(pack, box))
            .opacity(model.accepts(pack, box) ? 1 : 0.5)
            RoundIcon(symbol: Files.symbol, label: Files.label) { Files.show(pack.id) }
            RoundIcon(symbol: "trash", label: "Supprimer \(Machine.of)…", fill: Palette.dangerSoft, tint: Palette.danger) { deleting = pack }
        }
        .padding(.horizontal, 14)
        .frame(height: 56)
    }

    private func details(_ pack: PackInfo) -> String {
        if !model.accepts(pack, box), let limit = pack.limit { return limit.title }
        let date = pack.created.formatted(date: .abbreviated, time: .omitted)
        let base = (pack.episodeCount > 0 ? counted(pack.episodeCount, "histoire") + ", " : "") + "\(Format.bytes(pack.bytes)), \(date)"
        return model.isOnBox(pack.story, box) ? base + ". Déjà sur la boîte, sera remplacé" : base
    }
}
