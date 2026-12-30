import Foundation
import MooniiCore
import Observation

/// Style de titres gardé sous un nom.
struct SavedLook: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    let font: String
    let colors: TitleColors
    /// Des couleurs différentes sont tirées pour chaque titre.
    let varied: Bool
}

@MainActor @Observable
final class Looks {
    static let shared = Looks()
    private(set) var list: [SavedLook] = Storage.load([SavedLook].self, "styles") ?? []
    /// Toujours proposés.
    static let ready = [
        SavedLook(name: "Classique", font: TitleStyle.arial, colors: .plain, varied: false),
        SavedLook(name: "Moonii", font: "ArialRoundedMTBold", colors: TitleColors(text: 0xFFB700, back: 0x174F4C), varied: false),
        SavedLook(name: "Arc-en-ciel", font: "ArialRoundedMTBold", colors: TitleColors(text: 0xFFFFFF, back: 0x24305E), varied: true),
    ]

    /// Un nom déjà pris est remplacé.
    func save(_ name: String, from style: PackStyle) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        list.removeAll { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
        list.append(SavedLook(name: name, font: style.font, colors: style.colors, varied: !style.own.isEmpty))
        list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        Storage.save(list, "styles")
    }
    func remove(_ look: SavedLook) {
        list.removeAll { $0.id == look.id }
        Storage.save(list, "styles")
    }

    /// Style enregistré correspondant à la page.
    func current(_ style: PackStyle) -> SavedLook? {
        (list + Self.ready).first { $0.font == style.font && $0.colors == style.colors && $0.varied == !style.own.isEmpty }
    }
}

extension PackDraft {
    func apply(_ look: SavedLook) {
        style.font = TitleFonts.all.contains { $0.name == look.font } ? look.font : TitleStyle.arial
        style.colors = look.colors
        style.own = [:]
        if look.varied { shuffleColors() }
    }
}
