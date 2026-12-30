import MooniiCore
import SwiftUI

extension Color {
    /// Lie un sélecteur de couleur à une valeur 0xRRVVBB.
    static func stored(_ value: Binding<UInt32>) -> Binding<Color> {
        Binding(get: { Color(hex: value.wrappedValue) }, set: { color in
            let hex = color.hex
            if hex != value.wrappedValue { value.wrappedValue = hex }
        })
    }
}

/// Écran de la boîte, dessiné exactement comme dans le pack.
struct ScreenPreview: View {
    let draft: PackDraft
    let screen: MenuScreen
    let width: CGFloat
    @Environment(AppModel.self) private var model
    @State private var picture: PlatformImage?

    private struct Key: Equatable { let screen: MenuScreen; let name: String; let menu: MenuDisplay; let cover: Data?; let style: TitleStyle }
    /// La Lunii n'affiche que des gris.
    private var gray: Bool {
        guard case .box(let id) = draft.resolved(model.connected) else { return false }
        return model.connected.first { $0.id == id }?.kind == .lunii
    }
    private var style: TitleStyle { draft.style.style(screen.id) }

    var body: some View {
        Group {
            if let picture { Image(platform: picture).resizable() } else { Color.black }
        }
        .frame(width: width, height: width * 0.75)
        .grayscale(gray ? 1 : 0)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Écran de la boîte : \(screen.title)")
        .task(id: Key(screen: screen, name: draft.name, menu: draft.menu, cover: draft.cover, style: style)) {
            if let url = screen.image, let data = try? Data(contentsOf: url), let image = PlatformImage(data: data) { picture = image; return }
            let media = SystemMedia()
            let data = draft.menu == .title ? try? media.titleScreen(screen.title, style: style)
                : try? media.numberScreen(cover: draft.cover, title: draft.name, label: screen.label, style: style)
            picture = data.flatMap(PlatformImage.init(data:))
        }
    }
}

/// Ouvre le choix des couleurs d'une ligne ou d'un bloc. Montre ses couleurs quand elle en a.
struct ColorButton: View {
    let draft: PackDraft
    let key: String
    let title: String
    @Environment(\.menuLines) private var menuLines
    @Environment(\.isEnabled) private var enabled

    private func open() { draft.coloring = MenuScreen(id: key, title: title, label: "", image: nil) }

    var body: some View {
        if !menuLines, let colors = draft.style.own[key] {
            Button(action: open) {
                Text("A").font(.system(size: Metrics.icon * 0.45, weight: .bold)).foregroundStyle(Color(hex: colors.text))
                    .frame(width: Metrics.icon, height: Metrics.icon)
                    .background(Color(hex: colors.back), in: Circle())
                    .contentShape(Circle())
                    .opacity(enabled ? 1 : 0.35)
            }
            .buttonStyle(.plain)
            .help("Changer les couleurs du titre")
            .accessibilityLabel("Changer les couleurs du titre")
        } else {
            RoundIcon(symbol: "paintpalette", label: "Changer les couleurs du titre", action: open)
        }
    }
}

/// Couleurs d'un seul titre.
struct ColorSheet: View {
    @Bindable var draft: PackDraft
    let key: String
    let title: String
    @Environment(\.dismiss) private var dismiss

    private var colors: TitleColors { draft.style.own[key] ?? draft.style.colors }
    private func part(_ path: WritableKeyPath<TitleColors, UInt32>) -> Binding<Color> {
        Color.stored(Binding(get: { colors[keyPath: path] }, set: { value in
            var now = colors
            now[keyPath: path] = value
            draft.style.own[key] = now
        }))
    }

    var body: some View {
        let screen = draft.screens.first { $0.id == key } ?? MenuScreen(id: key, title: title, label: "1/1", image: nil)
        VStack(alignment: .leading, spacing: 16) {
            Text("Couleurs du titre").font(.ui(20, .bold)).accessibilityAddTraits(.isHeader)
            ScreenPreview(draft: draft, screen: screen, width: 280).frame(maxWidth: .infinity)
            HStack(spacing: 20) {
                ColorPicker("Texte", selection: part(\.text), supportsOpacity: false)
                ColorPicker("Fond", selection: part(\.back), supportsOpacity: false)
            }
            if colors.contrast < 3 { Text("Ces deux couleurs sont trop proches pour être lisibles.").foregroundStyle(Palette.danger) }
            if screen.image != nil {
                Text("Ce titre garde son image d'origine. Choisir des couleurs la remplacera.").foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            FlowLayout {
                Button { draft.style.own[key] = TitleColors.series(1).first } label: { Label("Au hasard", systemImage: "dice") }.buttonStyle(SoftButton(fill: .white))
                Button("Comme le reste du pack") { draft.style.own[key] = nil }.buttonStyle(SoftButton(fill: .white)).disabled(draft.style.own[key] == nil)
            }
            if Machine.isPhone { Spacer(minLength: 0) }
            HStack {
                Spacer()
                Button("OK") { dismiss() }.buttonStyle(LampButton()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .sheetSize(400)
        .font(.ui(13))
        .foregroundStyle(Palette.ink)
        .background(Palette.soft)
        .preferredColorScheme(.light)
    }
}
