import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

extension Font {
    static func ui(_ size: CGFloat, _ weight: Font.Weight? = nil) -> Font { .system(size: size * TextScale.saved.factor * Metrics.text, weight: weight) }
}

/// Palette de Moonii, construite autour de #379792.
enum Palette {
    static let ground = Color(hex: 0x379792)
    static let strong = Color(hex: 0x2A7C78)
    static let panel = Color(hex: 0x174F4C)
    static let track = Color(hex: 0x0E3836)
    static let ink = Color(hex: 0x102B2A)
    static let muted = Color(hex: 0x43605E)
    static let soft = Color(hex: 0xDAEBEA)
    static let line = Color(hex: 0xDDEAE9)
    static let border = Color(hex: 0xA9C8C6)
    static let pale = Color(hex: 0xDDF0EE)
    static let lamp = Color(hex: 0xFFB700)
    static let lampText = Color(hex: 0xFFB700)
    static let danger = Color(hex: 0x8E2F12)
    static let dangerSoft = Color(hex: 0xF8E2DB)
}

/// Bouton doux, pour les surfaces blanches.
struct SoftButton: ButtonStyle {
    var fill = Palette.soft
    var text = Palette.ink
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui(13, .medium))
            .lineLimit(1)
            .foregroundStyle(text)
            .padding(.horizontal, 14)
            .frame(minHeight: Metrics.button)
            .background(fill, in: Capsule())
            .contentShape(Capsule())
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
    }
}

/// Bouton principal jaune lampe.
struct LampButton: ButtonStyle {
    var wide = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui(14, .bold))
            .lineLimit(1)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 18)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: wide ? Metrics.lamp + 4 : Metrics.lamp)
            .background(Palette.lamp, in: Capsule())
            .contentShape(Capsule())
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.8 : 1)
    }
}

struct Card: ViewModifier {
    var fill = Color.white
    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Color.black.opacity(0.08), radius: 2, y: 1)
    }
}

extension View {
    func card(_ fill: Color = .white) -> some View { modifier(Card(fill: fill)) }
}

/// Bandeau en haut de chaque page : icône, titre, sous-titre, puis les actions à droite.
struct PageHeader<Actions: View>: View {
    let title: String
    let subtitle: String
    let symbol: String
    @ViewBuilder let actions: Actions
    @Environment(\.slim) private var slim

    var body: some View {
        if slim {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    icon
                    names
                    Spacer(minLength: 0)
                }
                FlowLayout { actions }
            }
            .padding(12)
            .card()
        } else {
            HStack(spacing: 14) {
                icon
                names.fixedSize()
                Spacer(minLength: 0)
                actions
            }
            .padding(.leading, 12)
            .padding(.trailing, 16)
            .frame(height: 68)
            .card()
            .movesWindow()
        }
    }

    private var icon: some View {
        Glyph(name: symbol, size: Glyph.isBox(symbol) ? 38 : 26)
            .foregroundStyle(Palette.ink)
            .frame(width: 44, height: 44)
            .background(Glyph.isBox(symbol) ? Palette.soft : Palette.lamp, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.ui(20, .bold)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Text(subtitle).foregroundStyle(Palette.muted)
        }
        .lineLimit(1)
    }
}

struct Bar: View {
    let value: Double
    var height: CGFloat = 6
    var fill = Palette.lamp
    var track = Palette.track

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(fill).frame(width: max(value > 0 ? height : 0, space.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Progression")
        .accessibilityValue("\(Int(value * 100)) %")
    }
}

/// Pochette d'une histoire, ou un dessin neutre si elle est inconnue.
struct CoverView: View {
    let image: PlatformImage?
    var size: CGFloat = 42
    var faded = false

    var body: some View {
        Group {
            if let image {
                Image(platform: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Palette.soft
                    Image(systemName: "book.closed").font(.system(size: size * 0.4)).foregroundStyle(Palette.muted)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
        .saturation(faded ? 0 : 1)
        .opacity(faded ? 0.6 : 1)
        .accessibilityHidden(true)
    }
}

/// Petit bouton rond d'une ligne, avec son nom au survol.
struct RoundIcon: View {
    let symbol: String
    let label: String
    var fill = Palette.soft
    var tint = Palette.ink
    var size: CGFloat = Metrics.icon
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.menuLines) private var menuLines

    var body: some View {
        if menuLines { Button(action: action) { Label(label, systemImage: symbol) } } else { icon }
    }

    private var icon: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.43, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(fill, in: Circle())
                .contentShape(Circle())
                .opacity(enabled ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
