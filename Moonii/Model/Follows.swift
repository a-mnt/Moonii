import Foundation
import MooniiCore
import Observation

/// Podcasts suivis, et épisodes déjà mis dans un pack.
@MainActor @Observable
final class Follows {
    static let shared = Follows()

    private(set) var list: [FollowedPodcast] = Storage.load([FollowedPodcast].self, "suivis") ?? []
    /// Épisodes mis dans un pack, par adresse de flux.
    private var packed: [String: Set<String>] = Storage.load([String: Set<String>].self, "episodes-ranges") ?? [:]
    /// Podcast d'origine des packs de l'audiothèque, par identifiant d'histoire.
    private var sources: [String: PackSource] = Storage.load([String: PackSource].self, "packs-podcasts") ?? [:]
    private(set) var checking = false
    private(set) var lastCheck: Date?

    var freshCount: Int { list.reduce(0) { $0 + $1.fresh.count } }
    func packed(_ feed: URL) -> Set<String> { packed[feed.absoluteString] ?? [] }
    func followed(_ feed: URL) -> FollowedPodcast? { list.first { $0.feed == feed } }

    private func save() { Storage.save(list, "suivis") }

    func toggle(_ podcast: Podcast) {
        if followed(podcast.feed) == nil { list.append(FollowedPodcast(podcast)) } else { list.removeAll { $0.feed == podcast.feed } }
        save()
    }
    func unfollow(_ feed: URL) { list.removeAll { $0.feed == feed }; save() }
    func markSeen(_ feed: URL) {
        guard let index = list.firstIndex(where: { $0.feed == feed }) else { return }
        list[index].markSeen()
        save()
    }

    /// Au premier lancement, reprend les épisodes des packs déjà créés, tant qu'ils sont dans la liste des créations.
    func seed(_ jobs: [TransferJob]) {
        let first = packed.isEmpty, unknown = sources.isEmpty
        guard first || unknown else { return }
        for job in jobs {
            guard case .done = job.state, case .podcast(let episodes) = job.source, let draft = job.draft,
                  let feed = (try? JSONDecoder().decode(PodcastDraft.State.self, from: Data(draft.utf8)))?.podcast?.feed else { continue }
            if first { markPacked(episodes.map(\.id), feed: feed) }
            if unknown { remember(PackBuilder.storyID(title: job.title), PackSource(feed: feed, ids: episodes.map(\.id))) }
        }
    }

    func source(_ story: UUID) -> PackSource? { sources[story.uuidString] }
    func remember(_ story: UUID, _ source: PackSource) {
        sources[story.uuidString] = source
        Storage.save(sources, "packs-podcasts")
    }
    /// Nouveautés d'un podcast suivi qui manquent à ce pack.
    func waiting(_ story: UUID) -> Int {
        guard let source = source(story), let fresh = followed(source.feed)?.fresh else { return 0 }
        return fresh.filter { !source.ids.contains($0) }.count
    }

    /// Un pack vient d'être créé avec ces épisodes.
    func markPacked(_ ids: [String], feed: URL) {
        packed[feed.absoluteString, default: []].formUnion(ids)
        Storage.save(packed, "episodes-ranges")
        guard let index = list.firstIndex(where: { $0.feed == feed }) else { return }
        list[index].markPacked(Set(ids))
        save()
    }

    /// Met à jour un suivi avec un flux qui vient d'être lu. Renvoie le nombre de nouveautés.
    @discardableResult
    func refresh(_ podcast: Podcast) -> Int {
        guard let index = list.firstIndex(where: { $0.feed == podcast.feed }) else { return 0 }
        let count = list[index].update(podcast, packed: packed(podcast.feed))
        save()
        return count
    }

    /// Relit les flux suivis. Une émission injoignable est simplement laissée pour la fois suivante.
    func check() async {
        guard !checking, !list.isEmpty else { return }
        checking = true
        defer { checking = false; lastCheck = Date() }
        var news: [String] = []
        for feed in list.map(\.feed) {
            guard let podcast = try? await PodcastFeed.load(feed.absoluteString) else { continue }
            // L'adresse suivie reste la référence, même si le site redirige.
            let count = refresh(Podcast(title: podcast.title, coverURL: podcast.coverURL, episodes: podcast.episodes, feed: feed))
            if count > 0 { news.append("\(podcast.title) : \(count == 1 ? "un nouvel épisode" : "\(count) nouveaux épisodes")") }
        }
        if !news.isEmpty { Alerts.finished("Nouveautés de vos podcasts", news.joined(separator: "\n")) }
    }

    /// Au lancement, puis toutes les trois heures tant que Moonii est ouvert.
    func watch() async {
        while !Task.isCancelled {
            if lastCheck.map({ -$0.timeIntervalSinceNow > 10_800 }) ?? true { await check() }
            try? await Task.sleep(for: .seconds(600))
        }
    }
}
