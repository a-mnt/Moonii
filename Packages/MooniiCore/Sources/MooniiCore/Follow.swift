import Foundation

/// Podcast suivi : Moonii signale ses épisodes parus depuis, tant qu'ils ne sont pas dans un pack.
public struct FollowedPodcast: Codable, Identifiable, Equatable, Sendable {
    public var id: URL { feed }
    public let feed: URL
    public private(set) var title: String
    /// Épisodes déjà parus au début du suivi, ou marqués comme vus.
    public private(set) var known: Set<String>
    /// Nouveaux épisodes à signaler.
    public private(set) var fresh: [String] = []

    public init(_ podcast: Podcast) {
        feed = podcast.feed
        title = podcast.title
        known = Set(podcast.episodes.map(\.id))
    }

    /// Compare au flux relu. Renvoie le nombre d'épisodes signalés pour la première fois.
    @discardableResult
    public mutating func update(_ podcast: Podcast, packed: Set<String>) -> Int {
        let before = Set(fresh)
        title = podcast.title
        fresh = podcast.episodes.map(\.id).filter { !known.contains($0) && !packed.contains($0) }
        return fresh.filter { !before.contains($0) }.count
    }
    public mutating func markPacked(_ ids: Set<String>) { fresh.removeAll { ids.contains($0) } }
    public mutating func markSeen() {
        known.formUnion(fresh)
        fresh = []
    }
}
