import Foundation

/// Version publiée sur la page GitHub de Moonii.
public struct AppRelease: Codable, Equatable, Sendable {
    /// « 0.3.0 », sans le « v » de l'étiquette.
    public let version: String
    public let notes: String
    public let page: URL

    /// Lit la réponse de GitHub. Seule une page de ce projet est acceptée.
    public static func read(_ data: Data, repository: String) throws -> AppRelease {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = json["tag_name"] as? String,
              let page = (json["html_url"] as? String).flatMap(URL.init(string:)), page.scheme == "https", page.host == "github.com",
              page.path.lowercased().hasPrefix("/\(repository.lowercased())/releases/") else {
            throw MooniiError("La réponse de GitHub n'est pas lisible.")
        }
        let version = String(tag.drop { !$0.isNumber })
        guard !numbers(version).isEmpty else { throw MooniiError("Le numéro de la version publiée n'est pas lisible.") }
        return AppRelease(version: version, notes: (json["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), page: page)
    }

    /// Compare nombre par nombre : 0.10 est plus récent que 0.9.
    public func isNewer(than current: String) -> Bool {
        let a = Self.numbers(version), b = Self.numbers(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func numbers(_ version: String) -> [Int] {
        version.prefix { $0.isNumber || $0 == "." }.split(separator: ".").compactMap { Int($0) }
    }
}
