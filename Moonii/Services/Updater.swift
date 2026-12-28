#if canImport(AppKit)
import AppKit
import MooniiCore
import Observation

/// Cherche une nouvelle version sur GitHub. Rien n'est téléchargé ni installé : la page de la version s'ouvre dans le navigateur.
@MainActor @Observable
final class Updater {
    static let shared = Updater()
    private static let repository = "a-mnt/Moonii"

    /// Version plus récente que celle-ci, une fois trouvée.
    private(set) var available: AppRelease?
    private(set) var checking = false
    var automatic: Bool = UserDefaults.standard.object(forKey: "maj.auto") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "maj.auto") }
    }

    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    /// Au lancement : une fois par jour au plus, et sans message si le Mac est hors ligne.
    func checkAtLaunch() async {
        if let known = Storage.load(AppRelease.self, "version"), known.isNewer(than: Self.current) { available = known }
        let last = UserDefaults.standard.double(forKey: "maj.date"), now = Date().timeIntervalSince1970
        guard automatic, now - last > 86_400 || last > now else { return }
        _ = try? await fetch()
    }

    /// À la demande : le résultat est toujours annoncé.
    func check() async {
        guard !checking else { return }
        let model = AppModel.shared
        do {
            if let release = try await fetch(), release.isNewer(than: Self.current) { show(release) } else {
                model.notice = Notice(title: "Moonii est à jour", text: "Vous avez la version \(Self.current).")
            }
        } catch {
            model.notice = Notice(title: "Impossible de vérifier les mises à jour", text: error.localizedDescription)
        }
    }

    func show(_ release: AppRelease) {
        let notes = release.notes.count > 600 ? String(release.notes.prefix(600)) + "…" : release.notes
        AppModel.shared.notice = Notice(title: "Moonii \(release.version) est disponible",
                                        text: "Vous avez la version \(Self.current)." + (notes.isEmpty ? "" : "\n\n" + notes),
                                        action: ("Ouvrir la page de téléchargement", { NSWorkspace.shared.open(release.page) }),
                                        dismiss: "Plus tard", destructive: false)
    }

    /// nil tant qu'aucune version n'est publiée.
    private func fetch() async throws -> AppRelease? {
        checking = true
        defer { checking = false }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 || status == 404 else { throw MooniiError("GitHub ne répond pas comme prévu (\(status)). Réessayez plus tard.") }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "maj.date")
        guard status == 200 else { return nil }
        let release = try AppRelease.read(data, repository: Self.repository)
        Storage.save(release, "version")
        available = release.isNewer(than: Self.current) ? release : nil
        return release
    }
}
#endif
