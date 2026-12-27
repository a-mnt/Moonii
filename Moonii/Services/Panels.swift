import AppKit
import UniformTypeIdentifiers

/// Fenêtres de choix de fichiers de macOS.
@MainActor
enum Panels {
    static let packs: [UTType] = [.zip] + ["7z", "pk"].compactMap { UTType(filenameExtension: $0) }

    static func open(_ message: String, types: [UTType], folders: Bool = false, multiple: Bool = false) -> [URL] {
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = "Choisir"
        panel.canChooseFiles = !types.isEmpty
        panel.canChooseDirectories = folders
        panel.allowsMultipleSelection = multiple
        panel.allowedContentTypes = types
        return panel.runModal() == .OK ? panel.urls : []
    }
}
