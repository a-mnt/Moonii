import Foundation

/// Mot et numéro placés devant chaque titre : « Chapitre 3 : Le phare ».
public struct TitlePrefix: Equatable, Sendable {
    /// nil : aucun préfixe. Vide : numéro seul.
    public var word: String?
    /// Les numéros repartent à 1 au début de chaque bloc.
    public var restarts: Bool

    public init(word: String? = nil, restarts: Bool = true) { self.word = word; self.restarts = restarts }

    public func label(_ number: Int) -> String? {
        guard let word = word?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return word.isEmpty ? "\(number)" : "\(word) \(number)"
    }

    public func apply(_ number: Int, to title: String) -> String {
        guard let label = label(number) else { return title }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { return label }
        return word?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true ? "\(label). \(title)" : "\(label) : \(title)"
    }
}

/// Suite d'histoires réunies sous un même nom dans le menu de la boîte.
public struct PackBlock: Codable, Equatable, Sendable {
    public let title: String
    public let count: Int
    public let look: NodeLook?
    public let question: NodeLook?
    public let announcement: Announcement?
    public init(title: String, count: Int, look: NodeLook? = nil, question: NodeLook? = nil, announcement: Announcement? = nil) {
        self.announcement = announcement; self.title = title; self.count = count; self.look = look; self.question = question
    }
}

/// Découpage d'une liste ordonnée en blocs. Un bloc commence à l'élément qui porte sa marque
/// et va jusqu'à la marque suivante. Sans marque, il n'y a pas de bloc.
public struct BlockMarks: Codable, Equatable, Sendable {
    public private(set) var titles: [String: String] = [:]
    public init() {}

    public var isEmpty: Bool { titles.isEmpty }

    public struct Section: Equatable, Sendable {
        /// Élément qui porte la marque, nil sans découpage.
        public let mark: String?
        public let title: String
        public let ids: [String]
    }

    public func sections(_ order: [String]) -> [Section] {
        guard !order.isEmpty else { return [] }
        var out: [(mark: String?, title: String, ids: [String])] = []
        for id in order {
            if let title = titles[id] {
                let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
                out.append((id, clean.isEmpty ? "Partie \(out.count + 1)" : clean, [id]))
            } else if out.isEmpty {
                out.append((nil, isEmpty ? "" : "Partie 1", [id]))
            } else { out[out.count - 1].ids.append(id) }
        }
        return out.map { Section(mark: $0.mark, title: $0.title, ids: $0.ids) }
    }

    private func freeName() -> String {
        let used = Set(titles.values)
        return "Partie \((1...).first { !used.contains("Partie \($0)") }!)"
    }

    /// Retire les marques orphelines et garantit que le premier élément ouvre un bloc.
    public mutating func normalise(_ order: [String]) {
        let known = Set(order)
        titles = titles.filter { known.contains($0.key) }
        if !titles.isEmpty, let first = order.first, titles[first] == nil { titles[first] = freeName() }
    }

    public mutating func rename(_ mark: String, _ title: String) { if titles[mark] != nil { titles[mark] = title } }

    public mutating func start(at id: String, title: String? = nil, in order: [String]) {
        guard order.contains(id), titles[id] == nil else { return }
        if titles.isEmpty, let first = order.first, first != id { titles[first] = "Partie 1" }
        titles[id] = title ?? freeName()
        normalise(order)
    }

    /// Supprime le bloc, pas ses histoires : elles rejoignent le bloc précédent, ou le suivant pour le premier.
    public mutating func dissolve(_ mark: String, in order: [String]) {
        guard titles.removeValue(forKey: mark) != nil else { return }
        if order.first == mark, let next = order.first(where: { titles[$0] != nil }) {
            titles[mark] = titles.removeValue(forKey: next)
        }
        normalise(order)
    }

    public mutating func clear() { titles = [:] }

    public mutating func group(by size: Int, _ ids: [String], in order: [String]) {
        titles = [:]
        for (n, i) in stride(from: 0, to: ids.count, by: max(1, size)).enumerated() { titles[ids[i]] = "Partie \(n + 1)" }
        normalise(order)
    }

    /// La marque passe à l'élément suivant du même bloc quand son porteur s'en va.
    private mutating func release(_ i: Int, _ order: [String]) {
        guard let title = titles.removeValue(forKey: order[i]) else { return }
        if i + 1 < order.count, titles[order[i + 1]] == nil { titles[order[i + 1]] = title }
    }

    public mutating func remove(_ id: String, from order: inout [String]) {
        guard let i = order.firstIndex(of: id) else { return }
        release(i, order)
        order.remove(at: i)
        normalise(order)
    }

    /// Déplace d'un cran. À la limite d'un bloc, l'élément change de bloc sans changer de rang.
    public mutating func shift(_ id: String, by offset: Int, in order: inout [String]) {
        guard let i = order.firstIndex(of: id), order.indices.contains(i + offset), abs(offset) == 1 else { return }
        let other = order[i + offset]
        if offset < 0 {
            if titles[id] != nil { release(i, order) } else {
                titles[id] = titles.removeValue(forKey: other)
                order.swapAt(i, i - 1)
            }
        } else if let title = titles[other] {
            titles[other] = nil
            titles[id] = title
        } else {
            titles[other] = titles.removeValue(forKey: id)
            order.swapAt(i, i + 1)
        }
        normalise(order)
    }

    /// Place un élément devant un autre, dans le bloc de celui-ci.
    public mutating func place(_ id: String, before other: String, in order: inout [String]) {
        guard id != other, order.contains(id), order.contains(other) else { return }
        remove(id, from: &order)
        order.insert(id, at: order.firstIndex(of: other)!)
        if let title = titles.removeValue(forKey: other) { titles[id] = title }
        normalise(order)
    }

    /// Place plusieurs éléments à la suite, dans leur ordre actuel, devant un autre.
    public mutating func place(_ ids: Set<String>, before other: String, in order: inout [String]) {
        guard !ids.contains(other) else { return }
        for id in order.filter(ids.contains) { place(id, before: other, in: &order) }
    }

    /// Réunit des éléments dans un nouveau bloc, à la place du premier d'entre eux. Le reste de son ancien bloc suit dans un autre.
    public mutating func gather(_ ids: Set<String>, in order: inout [String]) {
        let moved = order.filter(ids.contains)
        guard let first = moved.first else { return }
        let old = isEmpty ? nil : self
        var parts: [(title: String?, ids: [String])] = [], fresh = 0
        for section in sections(order) {
            let title = old == nil ? nil : section.title
            guard let cut = section.ids.firstIndex(of: first) else {
                parts.append((title, section.ids.filter { !ids.contains($0) }))
                continue
            }
            let before = Array(section.ids[..<cut]), after = section.ids[cut...].filter { !ids.contains($0) }
            parts.append((title, before))
            fresh = parts.count
            parts.append((nil, moved))
            parts.append((before.isEmpty ? title : nil, after))
        }
        titles = [:]
        for part in parts { if let title = part.title, let mark = part.ids.first { titles[mark] = title } }
        // Le bloc demandé est nommé avant les restes, qui prennent les numéros suivants.
        for i in [fresh] + parts.indices.filter({ $0 != fresh }) {
            if let mark = parts[i].ids.first, titles[mark] == nil { titles[mark] = freeName() }
        }
        order = parts.flatMap(\.ids)
        normalise(order)
    }

    public mutating func shiftBlock(_ mark: String, by offset: Int, in order: inout [String]) {
        var list = sections(order)
        guard let i = list.firstIndex(where: { $0.mark == mark }), list.indices.contains(i + offset) else { return }
        list.swapAt(i, i + offset)
        order = list.flatMap(\.ids)
    }
}
