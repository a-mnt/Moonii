import SwiftUI

/// Icône de l'app : l'illustration d'une boîte (« flam » ou « lunii »), sinon un symbole de macOS à la couleur du texte qui l'entoure.
struct Glyph: View {
    let name: String
    var size: CGFloat = 20

    static func isBox(_ name: String) -> Bool { name == "flam" || name == "lunii" }

    var body: some View {
        if Self.isBox(name) {
            BoxImage(lunii: name == "lunii").frame(width: size, height: size)
        } else {
            Image(systemName: name).font(.system(size: size * 0.8, weight: .medium)).frame(width: size, height: size)
        }
    }
}

/// Illustration d'une boîte, à la taille disponible.
struct BoxImage: View {
    let lunii: Bool
    var body: some View {
        Image(lunii ? "BoiteLunii" : "BoiteFlam").resizable().interpolation(.high).aspectRatio(contentMode: .fit)
    }
}
