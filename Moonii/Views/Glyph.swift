import SwiftUI

/// Icône de l'app : un pictogramme de boîte (« flam » ou « lunii »), sinon un symbole de macOS.
/// Prend la couleur du texte qui l'entoure.
struct Glyph: View {
    let name: String
    var size: CGFloat = 20

    var body: some View {
        switch name {
        case "flam": BoxShape(portrait: true).fill(style: FillStyle(eoFill: true)).frame(width: size, height: size)
        case "lunii": BoxShape(portrait: false).fill(style: FillStyle(eoFill: true)).frame(width: size, height: size)
        default: Image(systemName: name).font(.system(size: size * 0.8, weight: .medium)).frame(width: size, height: size)
        }
    }
}

/// Boîte verticale à écran, ou boîte horizontale à gros bouton, sur une grille de 24 × 24.
struct BoxShape: Shape {
    let portrait: Bool

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        var path = Path()
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) {
            path.addRoundedRect(in: CGRect(x: rect.minX + x * unit, y: rect.minY + y * unit, width: w * unit, height: h * unit),
                                cornerSize: CGSize(width: r * unit, height: r * unit))
        }
        func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
            path.addEllipse(in: CGRect(x: rect.minX + (x - r) * unit, y: rect.minY + (y - r) * unit, width: 2 * r * unit, height: 2 * r * unit))
        }
        if portrait {
            box(4.5, 1.5, 15, 21, 3.6)
            box(6.2, 3.2, 11.6, 17.6, 2)
            box(8, 5, 8, 6.4, 1)
            disc(12, 16.2, 2.7)
        } else {
            box(1, 5.5, 22, 13, 3.6)
            box(2.7, 7.2, 18.6, 9.6, 2)
            disc(8, 12, 3)
            disc(16.8, 12, 1.4)
        }
        return path
    }
}
