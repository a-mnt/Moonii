import MooniiCore
import SwiftUI

/// Mise en page étroite : iPhone, ou petite fenêtre sur iPad. Jamais sur Mac.
private struct SlimKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var slim: Bool {
        get { self[SlimKey.self] }
        set { self[SlimKey.self] = newValue }
    }
}

/// Range les éléments de gauche à droite et passe à la ligne quand la place manque.
/// Un élément de priorité supérieure à zéro prend toute la place restante de sa ligne.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    private struct Line { var items: [(index: Int, size: CGSize)] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func lines(_ views: Subviews, _ width: CGFloat) -> [Line] {
        var lines: [Line] = []
        for index in views.indices {
            var size = views[index].sizeThatFits(.unspecified)
            if size.width > width { size = views[index].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            size.width = min(size.width, width)
            if let last = lines.last, last.width + spacing + size.width <= width {
                lines[lines.count - 1].items.append((index, size))
                lines[lines.count - 1].width += spacing + size.width
                lines[lines.count - 1].height = max(last.height, size.height)
            } else { lines.append(Line(items: [(index, size)], width: size.width, height: size.height)) }
        }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = proposal.width ?? .infinity
        let lines = lines(subviews, limit)
        let height = lines.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, lines.count - 1))
        return CGSize(width: limit.isFinite ? limit : lines.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, bounds.width) {
            var x = bounds.minX
            let spare = max(0, bounds.width - line.width)
            let wide = line.items.first { subviews[$0.index].priority > 0 }?.index
            for (index, size) in line.items {
                let width = size.width + (index == wide ? spare : 0)
                subviews[index].place(at: CGPoint(x: x, y: y + line.height / 2), anchor: .leading, proposal: ProposedViewSize(width: width, height: size.height))
                x += width + spacing
            }
            y += line.height + spacing
        }
    }
}

/// Une rangée, qui passe à la ligne sur petit écran.
struct Row<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder let content: Content
    @Environment(\.slim) private var slim
    var body: some View {
        if slim { FlowLayout(spacing: 8) { content } } else { HStack(spacing: spacing) { content } }
    }
}

/// Champ qui occupe le reste de sa rangée sur petit écran.
private struct FillsLine: ViewModifier {
    @Environment(\.slim) private var slim
    func body(content: Content) -> some View {
        if slim { content.frame(minWidth: 170).layoutPriority(1) } else { content }
    }
}

/// Barre d'actions blanche en bas d'une liste.
private struct ActionBar: ViewModifier {
    @Environment(\.slim) private var slim
    func body(content: Content) -> some View {
        if slim { content.padding(12).background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous)) } else {
            content.padding(.leading, 20).padding(.trailing, 12).frame(height: 56).background(.white, in: Capsule())
        }
    }
}

extension View {
    func fillsLine() -> some View { modifier(FillsLine()) }
    func actionBar() -> some View { modifier(ActionBar()) }

    /// Feuille de taille fixe sur Mac et iPad, plein écran sur iPhone. Les pages ouvertes en feuille y passent aussi en mise en page étroite.
    @ViewBuilder
    func sheetSize(_ width: CGFloat, _ height: CGFloat? = nil) -> some View {
        if Machine.isPhone { frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).environment(\.slim, true) } else {
            frame(width: width, height: height).fittedSheet()
        }
    }
}

/// Bouton « … » d'une ligne : ses actions, avec leur nom.
struct MoreMenu<Actions: View>: View {
    @ViewBuilder let actions: Actions
    var body: some View {
        Menu { actions.environment(\.menuLines, true) } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
                .frame(width: Metrics.icon, height: Metrics.icon).background(Palette.soft, in: Circle())
        }
        .accessibilityLabel("Autres actions")
    }
}

/// Liste et réglages côte à côte, ou l'un après l'autre sur petit écran.
struct CreationSplit<Main: View, Panel: View>: View {
    let mainTitle: String
    @ViewBuilder let main: Main
    @ViewBuilder let panel: Panel
    @Environment(\.slim) private var slim
    @State private var settings = false

    var body: some View {
        if slim {
            Picker("Affichage", selection: $settings) {
                Text(mainTitle).tag(false)
                Text("Réglages et création").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden()
            if settings { panel } else { main }
        } else {
            HStack(alignment: .top, spacing: 14) {
                main
                panel
            }
        }
    }
}
