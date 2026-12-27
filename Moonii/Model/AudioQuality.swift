import Foundation

/// Niveau de compression des MP3 fabriqués par Moonii, toujours en mono.
enum AudioQuality: Int, CaseIterable, Identifiable, Sendable {
    case veryLight = 48, light = 64, standard = 96, high = 128

    var id: Int { rawValue }
    var kbps: Int { rawValue }
    var bytesPerSecond: Double { Double(rawValue) * 125 }

    var title: String {
        switch self {
        case .veryLight: "Très léger"
        case .light: "Léger (conseillé)"
        case .standard: "Standard"
        case .high: "Haute qualité"
        }
    }
    var details: String {
        switch self {
        case .veryLight: "Pour gagner un maximum de place. La musique perd en finesse."
        case .light: "Bon équilibre pour des histoires racontées."
        case .standard: "Le réglage utilisé jusqu'ici."
        case .high: "Pour les histoires avec beaucoup de musique."
        }
    }

    private static let key = "qualite.audio"
    static var saved: AudioQuality {
        get { AudioQuality(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .light }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}
