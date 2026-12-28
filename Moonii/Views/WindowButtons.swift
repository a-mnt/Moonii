#if canImport(AppKit)
import AppKit
import SwiftUI

/// Place les boutons fermer, réduire et agrandir à l'intérieur de la barre latérale flottante.
/// macOS les remet à leur place d'origine à chaque redimensionnement : on les replace alors aussitôt.
struct WindowButtons: NSViewRepresentable {
    /// Centre du bouton fermer, depuis le coin supérieur gauche de la fenêtre.
    static let center = CGPoint(x: 34, y: 34)

    func makeNSView(context: Context) -> NSView { Anchor() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Anchor)?.place() }

    private final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            for name in [NSWindow.didResizeNotification, NSWindow.didUpdateNotification,
                         NSWindow.didBecomeKeyNotification, NSWindow.didExitFullScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(windowChanged(_:)), name: name, object: window)
            }
            place()
        }

        @objc private func windowChanged(_ notification: Notification) { place() }

        func place() {
            // En plein écran, macOS gère lui-même ces boutons.
            guard let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let reduce = window.standardWindowButton(.miniaturizeButton),
                  let zoom = window.standardWindowButton(.zoomButton),
                  let bar = close.superview?.superview else { return }
            let margin: CGFloat = 6
            let height = WindowButtons.center.y + close.frame.height / 2 + margin
            let gap = reduce.frame.minX - close.frame.minX
            // Zone limitée aux trois boutons : sur toute la largeur, elle capterait les clics du bandeau de page.
            let target = NSRect(x: 0, y: window.frame.height - height, width: WindowButtons.center.x + 2 * gap + 16, height: height)
            if bar.frame != target { bar.frame = target }
            for (index, button) in [close, reduce, zoom].enumerated() {
                let origin = NSPoint(x: WindowButtons.center.x - close.frame.width / 2 + CGFloat(index) * gap, y: margin)
                if button.frame.origin != origin { button.setFrameOrigin(origin) }
            }
        }
    }
}
#endif
