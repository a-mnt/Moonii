import Foundation

/// Couleurs d'un écran de titre, en 0xRRVVBB.
public struct TitleColors: Codable, Equatable, Hashable, Sendable {
    public var text: UInt32
    public var back: UInt32
    public init(text: UInt32, back: UInt32) { self.text = text; self.back = back }
    /// Blanc sur noir, comme les packs d'origine.
    public static let plain = TitleColors(text: 0xFFFFFF, back: 0)

    private static func luminance(_ color: UInt32) -> Double {
        func part(_ shift: UInt32) -> Double {
            let value = Double(color >> shift & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
    }
    /// De 1 (illisible) à 21 (noir sur blanc), selon la règle des WCAG.
    public var contrast: Double {
        let a = Self.luminance(text), b = Self.luminance(back)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private static func color(hue: Double, _ saturation: Double, _ light: Double) -> UInt32 {
        let a = saturation * min(light, 1 - light)
        func part(_ n: Double) -> UInt32 {
            let k = (n + hue * 12).truncatingRemainder(dividingBy: 12)
            return UInt32(((light - a * max(-1, min(k - 3, 9 - k, 1))) * 255).rounded())
        }
        return part(0) << 16 | part(8) << 8 | part(4)
    }

    /// Couleurs au hasard, bien différentes d'un écran au suivant : fond profond, texte clair, toujours lisibles.
    public static func series<G: RandomNumberGenerator>(_ count: Int, using random: inout G) -> [TitleColors] {
        var hue = Double.random(in: 0..<1, using: &random)
        return (0..<max(0, count)).map { _ in
            // Le nombre d'or répartit les teintes sans jamais en rapprocher deux de suite.
            hue = (hue + 0.618034).truncatingRemainder(dividingBy: 1)
            let turn = [0, 0.12, 0.5].randomElement(using: &random)!
            let text = color(hue: (hue + turn).truncatingRemainder(dividingBy: 1), 0.95, 0.86)
            let saturation = Double.random(in: 0.6...0.85, using: &random)
            var light = 0.36, made = TitleColors(text: text, back: color(hue: hue, saturation, 0.36))
            while made.contrast < 7, light > 0.1 {
                light -= 0.02
                made.back = color(hue: hue, saturation, light)
            }
            return made
        }
    }
    public static func series(_ count: Int) -> [TitleColors] {
        var random = SystemRandomNumberGenerator()
        return series(count, using: &random)
    }

    var json: [String: String] { ["text": Self.hex(text), "back": Self.hex(back)] }
    private static func hex(_ color: UInt32) -> String {
        let digits = String(color & 0xFFFFFF, radix: 16, uppercase: true)
        return "#" + String(repeating: "0", count: 6 - digits.count) + digits
    }
    init?(json: Any?) {
        guard let json = json as? [String: Any], let text = json["text"] as? String, let back = json["back"] as? String,
              let a = UInt32(text.dropFirst(), radix: 16), let b = UInt32(back.dropFirst(), radix: 16) else { return nil }
        self.init(text: a & 0xFFFFFF, back: b & 0xFFFFFF)
    }
}

/// Police et couleurs d'un écran.
public struct TitleStyle: Equatable, Sendable {
    public static let arial = "Arial-BoldMT"
    /// Nom PostScript.
    public var font: String
    public var colors: TitleColors
    public init(font: String = TitleStyle.arial, colors: TitleColors = .plain) { self.font = font; self.colors = colors }
}

/// Style des titres d'un pack, avec les couleurs propres à certains écrans.
public struct PackStyle: Codable, Equatable, Sendable {
    /// Dans `story.json` : style du pack, couleurs d'une étape, et image dessinée par Moonii.
    static let key = "mooniiStyle", colorsKey = "mooniiColors", drawnKey = "mooniiDrawn"
    public var font: String
    public var colors: TitleColors
    /// Pour la fabrication : « 0 », « 1 »… pour les histoires, « bloc0 »… pour les blocs.
    public var own: [String: TitleColors]
    public init(font: String = TitleStyle.arial, colors: TitleColors = .plain, own: [String: TitleColors] = [:]) {
        self.font = font; self.colors = colors; self.own = own
    }
    public func style(_ key: String? = nil) -> TitleStyle { TitleStyle(font: font, colors: key.flatMap { own[$0] } ?? colors) }
}
