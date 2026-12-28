#if !canImport(AppKit)
import Foundation
import MooniiCore

/// Boîtes que l'utilisateur a montrées à Moonii sur iPad.
/// iPadOS n'annonce pas les disques branchés et ne les ouvre qu'après un choix : cet accès est gardé pour les fois suivantes.
/// Utilisé uniquement depuis la file de la boîte.
final class BoxAccess: @unchecked Sendable {
    static let shared = BoxAccess()
    private static let key = "boites.acces"

    private var bookmarks: [Data] = UserDefaults.standard.array(forKey: key) as? [Data] ?? [] {
        didSet { UserDefaults.standard.set(bookmarks, forKey: Self.key) }
    }
    /// Accès ouverts, par marque-page ou par chemin.
    private var open: [URL] = []

    private static func isBox(_ url: URL) -> Bool { [.flam, .lunii].contains(BoxProbe.look(at: url)) }

    func add(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else { return }
        open.removeAll { old in
            guard old.path == url.path else { return false }
            old.stopAccessingSecurityScopedResource()
            return true
        }
        open.append(url)
        // Seule une vraie boîte est retenue. L'accès présent marche même si le marque-page est refusé.
        guard Self.isBox(url), let mark = try? url.bookmarkData() else { return }
        bookmarks = (bookmarks.filter { path($0) != url.path } + [mark]).suffix(8)
    }

    private func path(_ mark: Data) -> String? { resolve(mark)?.path }
    private func resolve(_ mark: Data) -> URL? {
        var stale = false
        return try? URL(resolvingBookmarkData: mark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    /// Boîtes joignables à cet instant. `chosen` reste ouvert même si ce n'en est pas une, le temps d'expliquer pourquoi.
    func volumes(keeping chosen: URL? = nil) -> [URL] {
        // Une boîte débranchée perd son accès : il faudra le rouvrir quand elle reviendra.
        open.removeAll { url in
            if url.path == chosen?.path || Self.isBox(url) || (BoxProbe.looksLikeBox(url) && FileManager.default.fileExists(atPath: url.path)) { return false }
            url.stopAccessingSecurityScopedResource()
            return true
        }
        for mark in bookmarks {
            guard let url = resolve(mark), !open.contains(where: { $0.path == url.path }), url.startAccessingSecurityScopedResource() else { continue }
            if Self.isBox(url) { open.append(url) } else { url.stopAccessingSecurityScopedResource() }
        }
        return open
    }
}
#endif
