import Foundation

/// Taille du texte choisie dans les paramètres.
enum TextScale: String, CaseIterable, Identifiable {
    case normal = "Normale", large = "Grande", larger = "Très grande"
    var id: String { rawValue }
    var factor: CGFloat { self == .normal ? 1 : self == .large ? 1.1 : 1.2 }
    static var saved: TextScale {
        get { UserDefaults.standard.string(forKey: "taille.texte").flatMap(TextScale.init) ?? .normal }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "taille.texte") }
    }
}
