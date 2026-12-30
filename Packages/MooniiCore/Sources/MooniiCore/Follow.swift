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

/// D'où vient un pack de l'audiothèque : son podcast, ses épisodes, et la coupe qui leur a été appliquée.
public struct PackSource: Codable, Equatable, Sendable {
    public let feed: URL
    public private(set) var ids: [String]
    public private(set) var cut: SoundClip?
    public init(feed: URL, ids: [String], cut: SoundClip? = nil) { self.feed = feed; self.ids = ids; self.cut = cut }

    public mutating func add(_ more: [String]) { for id in more where !ids.contains(id) { ids.append(id) } }

    /// Épisodes parus après le plus récent du pack. Le flux va du plus ancien au plus récent.
    public func fresh(in episodes: [PodcastEpisode]) -> [PodcastEpisode] {
        let known = Set(ids), last = episodes.lastIndex { known.contains($0.id) }
        // Aucun épisode reconnu : le flux ne garde que les derniers, ou a changé ses identifiants. Ne rien deviner.
        guard let last else { return [] }
        return Array(episodes[(last + 1)...])
    }
}
