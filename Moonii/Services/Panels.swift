import MooniiCore
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit

/// Fenêtres de choix de fichiers de macOS.
@MainActor
enum Panels {
    static let packs: [UTType] = [.zip] + ["7z", "pk"].compactMap { UTType(filenameExtension: $0) }

    /// `done` n'est appelé que si quelque chose a été choisi. `keep` ne sert que sur iPad.
    static func open(_ message: String, types: [UTType], folders: Bool = false, multiple: Bool = false, keep: Bool = false,
                     done: @escaping @MainActor ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.message = message
        panel.prompt = "Choisir"
        panel.canChooseFiles = !types.isEmpty
        panel.canChooseDirectories = folders
        panel.allowsMultipleSelection = multiple
        panel.allowedContentTypes = types
        if panel.runModal() == .OK { done(panel.urls) }
    }

    static func box(done: @escaping @MainActor (URL) -> Void) {
        open("Choisissez le volume de la boîte.", types: [], folders: true) { if let url = $0.first { done(url) } }
    }
}
#else
import UIKit

/// Choix de fichiers dans l'app Fichiers de l'iPad.
/// Hors de son propre espace, Moonii n'a qu'un accès passager : ce qui servira plus tard est recopié.
@MainActor
enum Panels {
    static let packs: [UTType] = [.zip] + ["pk"].compactMap { UTType(filenameExtension: $0) }
    /// Gardé en vie tant que le choix est ouvert.
    private static var picking: Picking?

    static func open(_ message: String, types: [UTType], folders: Bool = false, multiple: Bool = false, keep: Bool = false,
                     done: @escaping @MainActor ([URL]) -> Void) {
        show(types + (folders ? [.folder] : []), multiple: multiple) { urls in
            Task { @MainActor in
                let copies = await Task.detached { urls.compactMap { copy($0, keep: keep) } }.value
                if !copies.isEmpty { done(copies) }
            }
        }
    }

    /// Le disque de la boîte lui-même, sans copie : son accès est mémorisé par `BoxAccess`.
    static func box(done: @escaping @MainActor (URL) -> Void) {
        show([.folder], multiple: false) { if let url = $0.first { done(url) } }
    }

    private static func show(_ types: [UTType], multiple: Bool, _ done: @escaping @MainActor ([URL]) -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types)
        picker.allowsMultipleSelection = multiple
        picker.shouldShowFileExtensions = true
        let delegate = Picking(done)
        picking = delegate
        picker.delegate = delegate
        Screen.top?.present(picker, animated: true)
    }

    private final class Picking: NSObject, UIDocumentPickerDelegate {
        let done: @MainActor ([URL]) -> Void
        init(_ done: @escaping @MainActor ([URL]) -> Void) { self.done = done }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            Panels.picking = nil
            done(urls)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { Panels.picking = nil }
    }

    /// Recopie un fichier ou un dossier dans l'espace de Moonii, en gardant son nom.
    nonisolated private static func copy(_ url: URL, keep: Bool) -> URL? {
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        let place = (keep ? Storage.editing : FileManager.default.temporaryDirectory).appendingPathComponent("fichiers-" + UUID().uuidString)
        let target = place.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            // La coordination fait d'abord venir un fichier resté sur iCloud.
            var problem: NSError?, failure: Error?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &problem) { source in
                do { try FileManager.default.copyItem(at: source, to: target) } catch { failure = error }
            }
            if let error = problem ?? failure { throw error }
            return target
        } catch {
            try? FileManager.default.removeItem(at: place)
            return nil
        }
    }

    /// Fichier ouvert avec Moonii : le système l'a posé dans la boîte de réception de l'app, d'où il est retiré.
    static func received(_ url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        let file = copy(url, keep: false)
        if url.deletingLastPathComponent().lastPathComponent == "Inbox" { try? FileManager.default.removeItem(at: url) }
        return file
    }

    /// Fichiers déposés : le système n'en prête une copie que le temps de l'appel.
    static func receive(_ providers: [NSItemProvider], keep: Bool) async -> [URL] {
        var found: [URL] = []
        for provider in providers {
            guard let type = provider.registeredTypeIdentifiers.first else { continue }
            let url = await withCheckedContinuation { (next: CheckedContinuation<URL?, Never>) in
                _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in next.resume(returning: url.flatMap { copy($0, keep: keep) }) }
            }
            if let url { found.append(url) }
        }
        return found
    }
}
#endif
