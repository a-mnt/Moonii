import Foundation

/// L'appareil qui fait tourner Moonii, pour écrire les bons mots dans les messages.
public enum Machine {
    #if os(iOS)
    /// iPhone ou iPad : on touche l'écran, et le système gère les disques à sa façon.
    public static let isTouch = true
    public static let isPhone: Bool = {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated.hasPrefix("iPhone") }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }.hasPrefix("iPhone")
    }()
    #else
    public static let isTouch = false
    public static let isPhone = false
    #endif
    public static let name = isPhone ? "iPhone" : isTouch ? "iPad" : "Mac"
    public static let the = isTouch ? "L'" + name : "Le Mac"
    public static let on = isTouch ? "sur l'" + name : "sur le Mac"
    public static let onThis = isTouch ? "sur cet " + name : "sur ce Mac"
    public static let of = isTouch ? "de l'" + name : "du Mac"
    public static let system = isPhone ? "iOS" : isTouch ? "iPadOS" : "macOS"
    /// Formats de packs importables, dans une phrase.
    public static let packFormats = isTouch ? ".zip ou .pk" : ".zip, .7z ou .pk"
    /// Où rendre à Moonii l'accès aux fichiers.
    static let filesSetting = isTouch ? "touchez de nouveau « Choisir la boîte » dans Moonii"
        : "ouvrez Réglages Système, Confidentialité et sécurité, Fichiers et dossiers, puis autorisez les volumes amovibles pour Moonii. Relancez ensuite Moonii"
}
