import Foundation

/// Boîte vue en USB par le Mac, avant même que son disque s'ouvre.
public enum UsbBox: String, Sendable {
    case lunii = "Lunii", flam = "Flam"

    /// Identifiants USB relevés dans Lunii.QT.
    public init?(vendor: Int, product: Int) {
        switch (vendor, product) {
        case (0x0C45, 0x6820), (0x0C45, 0x6840), (0x0483, 0xA341): self = .lunii
        case (0x303A, 0x819E): self = .flam
        default: return nil
        }
    }
}

/// Suit une boîte branchée dont le disque n'apparaît pas.
public struct UsbHealth: Sendable {
    public enum Verdict: Equatable, Sendable {
        case fine
        /// Branchée depuis un moment, sans disque.
        case silent
        /// Le Mac la perd et la retrouve sans arriver à l'ouvrir.
        case unstable
    }
    private var ids = Set<UInt64>()
    private var first: TimeInterval?
    private var last: TimeInterval = 0
    private var arrivals = 0
    public private(set) var verdict = Verdict.fine
    public init() {}

    /// `ids` : branchements vus en ce moment ; macOS en donne un nouveau à chaque reconnexion. `mounted` : le disque est ouvert.
    public mutating func observe(_ now: Set<UInt64>, mounted: Bool, at time: TimeInterval) {
        // Ouverte, ou débranchée depuis une minute : on repart de zéro.
        if mounted || (now.isEmpty && first != nil && time - last > 60) { self = UsbHealth(); if mounted { ids = now }; return }
        let new = now.subtracting(ids)
        ids.formUnion(now)
        guard !now.isEmpty || first != nil else { return }
        // Déjà ouverte auparavant : une simple éjection n'est pas une panne.
        if new.isEmpty, first == nil { return }
        if !new.isEmpty {
            if first == nil || time - last > 20 { first = time; arrivals = 0 }
            arrivals += new.count
        }
        if !now.isEmpty { last = time }
        guard let first else { return }
        if arrivals >= 2 || (now.isEmpty && last - first < 20 && time - last >= 5 && verdict == .fine) { verdict = .unstable }
        else if verdict == .fine, !now.isEmpty, time - first >= 20 { verdict = .silent }
    }
}
