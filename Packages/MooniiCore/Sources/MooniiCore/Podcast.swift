import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct PodcastEpisode: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let url: URL
    /// Durée annoncée par le flux, en secondes.
    public let duration: TimeInterval?
    public let bytes: Int?
    /// Annonce personnalisée choisie dans la page de création.
    public private(set) var announcement: Announcement?
    /// Coupe du début et de la fin choisie dans la page de création.
    public private(set) var clip: SoundClip?

    public init(id: String, title: String, url: URL, duration: TimeInterval?, bytes: Int?, announcement: Announcement? = nil, clip: SoundClip? = nil) {
        self.clip = clip
        self.id = id; self.title = title; self.url = url; self.duration = duration; self.bytes = bytes; self.announcement = announcement
    }

    public func titled(_ title: String, announcement: Announcement? = nil, clip: SoundClip? = nil) -> PodcastEpisode {
        PodcastEpisode(id: id, title: title, url: url, duration: duration, bytes: bytes, announcement: announcement, clip: clip)
    }
}

public struct Podcast: Codable, Equatable, Sendable {
    public let title: String
    public let coverURL: URL?
    /// Du plus ancien au plus récent.
    public let episodes: [PodcastEpisode]
    public let feed: URL

    public init(title: String, coverURL: URL?, episodes: [PodcastEpisode], feed: URL) {
        self.title = title; self.coverURL = coverURL; self.episodes = episodes; self.feed = feed
    }
}

public enum PodcastFeed {
    private static let skip = try! NSRegularExpression(
        pattern: "bande.annonce|^teaser|^trailer|^retrouvez tous les épisodes|^bientôt un nouvel épisode", options: .caseInsensitive)

    public static func validate(_ text: String) throws -> URL {
        var link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if link.hasPrefix("["), link.hasSuffix(")"), let r = link.range(of: "](") { link = String(link[r.upperBound...].dropLast()) }
        for scheme in ["feed://", "podcast://", "pcast://"] where link.lowercased().hasPrefix(scheme) {
            link = "https://" + link.dropFirst(scheme.count)
        }
        guard let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.isEmpty == false, url.user == nil else {
            throw MooniiError("Collez un lien Apple Podcasts ou un flux RSS, qui commence par https://.")
        }
        return url
    }

    /// Identifiant Apple Podcasts, ou nil si le lien est déjà un flux.
    static func appleID(_ url: URL) throws -> String? {
        guard url.host == "podcasts.apple.com" else { return nil }
        if URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { $0.name == "i" }) == true {
            throw MooniiError("Ce lien pointe vers un épisode : collez le lien de l'émission.")
        }
        for part in url.pathComponents where part.hasPrefix("id") && part.count > 2 && part.dropFirst(2).allSatisfy(\.isNumber) {
            return String(part.dropFirst(2))
        }
        throw MooniiError("Lien Apple Podcasts non reconnu.")
    }

    public static func load(_ text: String, session: URLSession = .shared) async throws -> Podcast {
        var url = try validate(text)
        if let id = try appleID(url) {
            var feed: URL?
            for query in ["&country=fr&entity=podcast", "&country=fr", ""] where feed == nil {
                let lookup = URL(string: "https://itunes.apple.com/lookup?id=\(id)\(query)")!
                guard let (data, _) = try? await session.data(from: lookup),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                feed = (json["results"] as? [[String: Any]])?.compactMap { $0["feedUrl"] as? String }.first.flatMap { try? validate($0) }
            }
            guard let feed else {
                throw MooniiError("Apple ne donne pas le flux RSS de cette émission. Cherchez son lien RSS et collez-le à la place.")
            }
            url = feed
        }
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw MooniiError("Le site du podcast a répondu par une erreur (\(http.statusCode)).")
        }
        return try parse(data, feed: url)
    }

    public static func parse(_ data: Data, feed: URL) throws -> Podcast {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        _ = parser.parse()
        guard reader.sawChannel else { throw MooniiError("Ce lien ne mène pas à un flux de podcast.") }
        var seen = Set<String>(), episodes: [PodcastEpisode] = []
        for item in reader.items {
            let title = item.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let range = NSRange(title.startIndex..., in: title)
            guard !title.isEmpty, skip.firstMatch(in: title, range: range) == nil, item.kind != "trailer",
                  let link = item.link, let url = URL(string: link, relativeTo: feed)?.absoluteURL,
                  ["http", "https"].contains(url.scheme ?? "") else { continue }
            let id = item.guid.isEmpty ? url.absoluteString : item.guid
            guard seen.insert(id).inserted else { continue }
            episodes.append(PodcastEpisode(id: id, title: title, url: url, duration: seconds(item.duration), bytes: item.length))
        }
        guard !episodes.isEmpty else { throw MooniiError("Aucun épisode audio dans ce flux.") }
        let cover = [reader.image, reader.itunesImage].first { !$0.isEmpty }
        let title = reader.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return Podcast(title: title.isEmpty ? "Podcast" : title,
                       coverURL: cover.flatMap { URL(string: $0, relativeTo: feed)?.absoluteURL },
                       episodes: episodes.reversed(), feed: feed)
    }

    /// « 754 », « 12:34 » ou « 1:02:03 ».
    static func seconds(_ text: String) -> TimeInterval? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":").map { Double($0) }
        guard !parts.isEmpty, parts.count <= 3, !parts.contains(where: { $0 == nil }) else { return nil }
        let total = parts.reduce(0) { $0 * 60 + $1! }
        return total > 0 ? total : nil
    }

    private final class Reader: NSObject, XMLParserDelegate {
        struct Item { var title = "", guid = "", kind = "", duration = "", link: String?, length: Int? }
        var sawChannel = false, title = "", image = "", itunesImage = "", items: [Item] = []
        private var path: [String] = [], text = "", item: Item?

        private func isItunes(_ ns: String?) -> Bool { ns?.lowercased().contains("itunes") == true }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String]) {
            text = ""
            path.append((isItunes(namespaceURI) ? "itunes:" : namespaceURI?.isEmpty == false ? "x:" : "") + name)
            if name == "channel" { sawChannel = true }
            if name == "item" { item = Item() }
            if path.last == "itunes:image", item == nil, let href = attributes["href"] { itunesImage = href }
            if name == "enclosure", item != nil, item?.link == nil, let url = attributes["url"] {
                let type = attributes["type"] ?? ""
                if !type.hasPrefix("image/"), !type.hasPrefix("video/") {
                    item?.link = url.trimmingCharacters(in: .whitespaces)
                    item?.length = attributes["length"].flatMap(Int.init).flatMap { $0 > 100_000 ? $0 : nil }
                }
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, foundCDATA data: Data) { text += String(decoding: data, as: UTF8.self) }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let last = path.popLast() ?? "", parent = path.last ?? ""
            text = ""
            if last == "item", let done = item { items.append(done); item = nil; return }
            if item != nil {
                guard parent == "item" else { return }
                switch last {
                case "title": item?.title = value
                case "guid": item?.guid = value
                case "itunes:episodeType": item?.kind = value.lowercased()
                case "itunes:duration": item?.duration = value
                default: break
                }
            } else if last == "title", parent == "channel" { title = value } else if last == "url", parent == "image" { image = value }
        }
    }
}

/// Téléchargement bloquant avec progression, pause et annulation.
/// Ce qui est reçu est gardé à côté, en « .part » : après une coupure, il reprend où il s'était arrêté si le site le permet.
public final class Downloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// Coupure passagère : cela vaut la peine de réessayer.
    private struct Broken: Error { let reason: String }

    private let done = DispatchSemaphore(value: 0)
    private let part: URL, tag: URL
    private let progress: (Int, Int) -> Void
    private var offset: Int
    private var total = 0
    private var file: FileHandle?
    private var failure: Error?

    private init(part: URL, tag: URL, offset: Int, progress: @escaping (Int, Int) -> Void) {
        self.part = part; self.tag = tag; self.offset = offset; self.progress = progress
    }

    /// `progress` reçoit les octets reçus et la taille totale (0 si elle est inconnue).
    /// `halted` : arrêt demandé par ailleurs. Ce qui est reçu est gardé.
    public static func fetch(_ url: URL, to target: URL, control: TransferControl, waits: [TimeInterval] = [1, 3, 8], halted: @escaping () -> Bool = { false },
                             progress: @escaping (Int, Int) -> Void) throws {
        let part = target.appendingPathExtension("part"), tag = target.appendingPathExtension("part-tag")
        var waits = waits[...]
        while true {
            try control.checkpoint()
            do {
                try attempt(url, part, tag, control, halted, progress)
                try? FileManager.default.removeItem(at: tag)
                try? FileManager.default.removeItem(at: target)
                return try FileManager.default.moveItem(at: part, to: target)
            } catch let broken as Broken {
                guard let wait = waits.popFirst() else {
                    throw MooniiError("Téléchargement interrompu : \(broken.reason) Réessayez : il reprendra où il s'est arrêté.")
                }
                let until = Date().addingTimeInterval(wait)
                while Date() < until { try control.checkpoint(); if halted() { throw CancellationError() }; Thread.sleep(forTimeInterval: 0.1) }
            }
        }
    }

    /// Télécharge plusieurs fichiers, `at` à la fois. À la première erreur, les autres s'arrêtent et reprendront à la prochaine tentative.
    /// `progress` reçoit le rang du fichier, les octets reçus et la taille totale (0 si elle est inconnue). Il n'est jamais appelé deux fois en même temps.
    public static func fetchAll(_ list: [(url: URL, target: URL)], at together: Int = 3, control: TransferControl, waits: [TimeInterval] = [1, 3, 8],
                                progress: @escaping (Int, Int, Int) -> Void, finished: @escaping (Int) throws -> Void) throws {
        let batch = Batch(list, control, waits, progress, finished), group = DispatchGroup()
        for _ in 0..<min(max(1, together), list.count) {
            // Ces fils passent leur temps à attendre le réseau.
            DispatchQueue.global(qos: .userInitiated).async(group: group) { while let rank = batch.next() { batch.fetch(rank) } }
        }
        group.wait()
        if let failure = batch.failure { throw failure }
    }

    /// État partagé entre les téléchargements simultanés.
    private final class Batch: @unchecked Sendable {
        private let list: [(url: URL, target: URL)], control: TransferControl, waits: [TimeInterval]
        private let progress: (Int, Int, Int) -> Void, finished: (Int) throws -> Void
        private let lock = NSLock()
        private var rank = 0
        private var problem: Error?

        init(_ list: [(url: URL, target: URL)], _ control: TransferControl, _ waits: [TimeInterval],
             _ progress: @escaping (Int, Int, Int) -> Void, _ finished: @escaping (Int) throws -> Void) {
            self.list = list; self.control = control; self.waits = waits; self.progress = progress; self.finished = finished
        }
        private func locked<T>(_ run: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try run() }
        var failure: Error? { locked { problem } }

        func next() -> Int? {
            locked {
                guard problem == nil, rank < list.count else { return nil }
                rank += 1
                return rank - 1
            }
        }
        func fetch(_ i: Int) {
            do {
                try Downloader.fetch(list[i].url, to: list[i].target, control: control, waits: waits, halted: { self.failure != nil }) { done, total in
                    self.locked { self.progress(i, done, total) }
                }
                try locked { try finished(i) }
            } catch { locked { if problem == nil { problem = error } } }
        }
    }

    private static func attempt(_ url: URL, _ part: URL, _ tag: URL, _ control: TransferControl, _ halted: () -> Bool,
                                _ progress: @escaping (Int, Int) -> Void) throws {
        let size = ((try? FileManager.default.attributesOfItem(atPath: part.path))?[.size] as? NSNumber)?.intValue ?? 0
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        var offset = 0
        // La marque prouve que le fichier du site n'a pas changé entre-temps. Sans elle, on recommence du début.
        if size > 0, let mark = try? String(contentsOf: tag, encoding: .utf8), !mark.isEmpty {
            offset = size
            request.setValue("bytes=\(size)-", forHTTPHeaderField: "Range")
            request.setValue(mark, forHTTPHeaderField: "If-Range")
        }
        let worker = Downloader(part: part, tag: tag, offset: offset, progress: progress)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: worker, delegateQueue: queue)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: request)
        task.resume()
        var suspended = false
        while worker.done.wait(timeout: .now() + 0.2) == .timedOut {
            if control.isCancelled || halted() { task.cancel(); _ = worker.done.wait(timeout: .now() + 5); throw CancellationError() }
            if control.isPaused != suspended {
                suspended.toggle()
                if suspended { task.suspend() } else { task.resume() }
            }
        }
        if let failure = worker.failure { throw failure }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        do {
            let http = response as? HTTPURLResponse, status = http?.statusCode ?? 200
            switch status {
            case 206:
                guard let range = http?.value(forHTTPHeaderField: "Content-Range"), range.hasPrefix("bytes \(offset)-") else {
                    restart()
                    throw Broken(reason: "le site n'a pas su reprendre le fichier.")
                }
            case 200..<300: offset = 0
            case 416:
                restart()
                throw Broken(reason: "le site n'a pas su reprendre le fichier.")
            case 408, 429, 500...: throw Broken(reason: "le site du podcast a répondu par une erreur (\(status)).")
            default: throw MooniiError("Le site du podcast a répondu par une erreur (\(status)).")
            }
            if offset == 0 {
                FileManager.default.createFile(atPath: part.path, contents: nil)
                let strong = http?.value(forHTTPHeaderField: "ETag").flatMap { $0.hasPrefix("W/") ? nil : $0 }
                let mark = http?.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "none" ? nil
                    : strong ?? http?.value(forHTTPHeaderField: "Last-Modified")
                try Data((mark ?? "").utf8).write(to: tag)
            }
            total = response.expectedContentLength > 0 ? offset + Int(response.expectedContentLength) : 0
            file = try FileHandle(forWritingTo: part)
            try file?.seek(toOffset: UInt64(offset))
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }
    private func restart() {
        try? FileManager.default.removeItem(at: part)
        try? FileManager.default.removeItem(at: tag)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            try file?.write(contentsOf: data)
            offset += data.count
            progress(offset, total)
        } catch {
            failure = error
            dataTask.cancel()
        }
    }
    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? file?.close()
        if failure == nil {
            if let error {
                failure = Broken(reason: error.localizedDescription.trimmingCharacters(in: CharacterSet(charactersIn: ". ")) + ".")
            } else if total > 0, offset < total {
                failure = Broken(reason: "le fichier reçu est incomplet.")
            }
        }
        done.signal()
    }
}
