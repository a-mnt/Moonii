import MooniiCore
import SwiftUI
#if canImport(AppKit)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif

extension Image {
    init(platform image: PlatformImage) {
        #if canImport(AppKit)
        self.init(nsImage: image)
        #else
        self.init(uiImage: image)
        #endif
    }
}

/// Tailles adaptées au doigt sur iPad, à la souris sur Mac.
enum Metrics {
    #if canImport(AppKit)
    static let text: CGFloat = 1
    static let icon: CGFloat = 28, iconRow: CGFloat = 165
    static let button: CGFloat = 32, lamp: CGFloat = 36, field: CGFloat = 34
    static let line: CGFloat = 38, sidebar: CGFloat = 36
    static let sidebarTop: CGFloat = 56 // place des boutons de fenêtre
    #else
    static let text: CGFloat = 1.1
    static let icon: CGFloat = 36, iconRow: CGFloat = 205
    static let button: CGFloat = 40, lamp: CGFloat = 42, field: CGFloat = 42
    static let line: CGFloat = 50, sidebar: CGFloat = 44
    static let sidebarTop: CGFloat = 36
    #endif
}

/// Montrer ou partager un fichier avec les outils du système.
@MainActor
enum Files {
    #if canImport(AppKit)
    static let label = "Afficher dans le Finder", symbol = "folder"
    static func show(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    #else
    static let label = "Partager…", symbol = "square.and.arrow.up"
    static func show(_ url: URL) {
        guard let screen = Screen.top else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        // Sur iPad, cette feuille est une bulle : il lui faut un point d'attache.
        sheet.popoverPresentationController?.sourceView = screen.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: screen.view.bounds.midX, y: screen.view.bounds.midY, width: 1, height: 1)
        sheet.popoverPresentationController?.permittedArrowDirections = []
        screen.present(sheet, animated: true)
    }
    #endif
}

extension Machine {
    /// Version de Moonii.
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
}

extension Color {
    /// Couleur en 0xRRVVBB, pour l'enregistrer dans un pack.
    var hex: UInt32 {
        var parts: [CGFloat] = [1, 1, 1]
        #if canImport(AppKit)
        if let color = NSColor(self).usingColorSpace(.sRGB) { parts = [color.redComponent, color.greenComponent, color.blueComponent] }
        #else
        var alpha: CGFloat = 1
        var red: CGFloat = 1, green: CGFloat = 1, blue: CGFloat = 1
        if UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha) { parts = [red, green, blue] }
        #endif
        return parts.reduce(0) { $0 << 8 | UInt32((min(1, max(0, $1)) * 255).rounded()) }
    }
}

/// Polices proposées pour les titres : présentes sur Mac, iPhone et iPad, et lisibles sur un petit écran.
@MainActor
enum TitleFonts {
    static let all: [(label: String, name: String)] = [
        ("Arial", TitleStyle.arial), ("Arial arrondi", "ArialRoundedMTBold"), ("Avenir", "AvenirNext-Heavy"), ("Futura", "Futura-Bold"),
        ("Craie", "Chalkduster"), ("Cahier", "ChalkboardSE-Bold"), ("Feutre", "MarkerFelt-Wide"), ("Post-it", "Noteworthy-Bold"),
        ("Machine à écrire", "AmericanTypewriter-Bold"), ("Conte", "Georgia-Bold"), ("Gravure", "Copperplate-Bold"), ("Plume", "SnellRoundhand-Black"),
    ].filter { font in
        #if canImport(AppKit)
        NSFont(name: font.name, size: 12) != nil
        #else
        UIFont(name: font.name, size: 12) != nil
        #endif
    }
}

@MainActor
enum Clipboard {
    static func copy(_ text: String) {
        #if canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

#if !canImport(AppKit)
@MainActor
enum Screen {
    /// L'écran affiché au premier plan, feuilles comprises.
    static var top: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        var screen = window?.rootViewController
        while let next = screen?.presentedViewController { screen = next }
        return screen
    }
}

/// Garde l'iPad éveillé pendant un travail, et demande un sursis si l'on quitte Moonii.
@MainActor
enum Awake {
    private static var works = 0
    private static var task = UIBackgroundTaskIdentifier.invalid

    static func begin() {
        works += 1
        UIApplication.shared.isIdleTimerDisabled = true
        guard task == .invalid else { return }
        task = UIApplication.shared.beginBackgroundTask(withName: "Moonii") { release() }
    }
    static func end() {
        works = max(0, works - 1)
        guard works == 0 else { return }
        UIApplication.shared.isIdleTimerDisabled = false
        release()
    }
    /// De retour au premier plan : le sursis précédent a pu être épuisé.
    static func renew() {
        guard works > 0, task == .invalid else { return }
        task = UIApplication.shared.beginBackgroundTask(withName: "Moonii") { release() }
    }
    private static func release() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}

/// Case à cocher : ce style n'existe pas sur iPad.
private struct CheckStyle: ToggleStyle {
    let bare: Bool
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 10) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 21)).foregroundStyle(configuration.isOn ? Palette.strong : Palette.border)
                if !bare { configuration.label }
            }
            .frame(minHeight: bare ? 36 : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}
#endif

/// Dans un menu, les petits boutons ronds deviennent des lignes avec leur nom.
private struct MenuLinesKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var menuLines: Bool {
        get { self[MenuLinesKey.self] }
        set { self[MenuLinesKey.self] = newValue }
    }
}

extension View {
    /// Case à cocher. `bare` : sans son texte, gardé pour VoiceOver.
    @ViewBuilder
    func checkbox(bare: Bool = false) -> some View {
        #if canImport(AppKit)
        if bare { toggleStyle(.checkbox).labelsHidden() } else { toggleStyle(.checkbox) }
        #else
        toggleStyle(CheckStyle(bare: bare))
        #endif
    }

    /// Titre devant une liste déroulante : iPadOS ne l'affiche pas tout seul.
    @ViewBuilder
    func titled(_ title: String) -> some View {
        #if canImport(AppKit)
        self
        #else
        HStack {
            Text(title)
            Spacer(minLength: 8)
            self.labelsHidden()
        }
        #endif
    }

    /// Feuille à la taille de son contenu.
    @ViewBuilder
    func fittedSheet() -> some View {
        #if canImport(AppKit)
        self
        #else
        presentationSizing(.fitted)
        #endif
    }

    /// Sur iPhone, une bulle devient une feuille : la moitié de l'écran suffit.
    @ViewBuilder
    func halfSheet() -> some View {
        #if canImport(AppKit)
        self
        #else
        presentationDetents([.medium, .large])
        #endif
    }

    /// Déplace la fenêtre du Mac en tirant cette zone.
    @ViewBuilder
    func movesWindow() -> some View {
        #if canImport(AppKit)
        gesture(WindowDragGesture())
        #else
        self
        #endif
    }

    /// Dépôt de fichiers venus d'une autre app. `keep` : ils serviront plus tard, on en garde une copie sur iPad.
    @ViewBuilder
    func acceptsFiles(keep: Bool = false, targeted: Binding<Bool>, _ run: @escaping @MainActor ([URL]) -> Void) -> some View {
        #if canImport(AppKit)
        dropDestination(for: URL.self) { urls, _ in run(urls); return true } isTargeted: { targeted.wrappedValue = $0 }
        #else
        onDrop(of: [.fileURL, .folder, .data], isTargeted: targeted) { all in
            // Une ligne déplacée dans Moonii voyage sous forme de texte : ce n'est pas un fichier à importer.
            let providers = all.filter { !$0.hasItemConformingToTypeIdentifier("public.text") }
            guard !providers.isEmpty else { return false }
            Task { @MainActor in run(await Panels.receive(providers, keep: keep)) }
            return true
        }
        #endif
    }
}
