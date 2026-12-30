import Foundation

public struct RGBImage {
    public let width, height: Int
    /// Trois octets par pixel, première ligne en haut.
    public let pixels: [UInt8]
    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height * 3)
        self.width = width; self.height = height; self.pixels = pixels
    }
}

public enum ImageSize { case screen /* 320 × 240 */, thumbnail /* 104 px au plus grand côté */ }

enum DeviceImage {
    static func isReadyBMP(_ data: Data) -> Bool {
        let b = Array(data.prefix(54))
        return b.count == 54 && b[0] == 0x42 && b[1] == 0x4D && b.le32(18) == 320 && b.le32(22) == 240
            && b.le16(28) == 4 && b.le32(30) == 2
    }

    private static func level(_ image: RGBImage, _ i: Int) -> UInt8 {
        UInt8((Double(image.pixels[i]) * 0.299 + Double(image.pixels[i + 1]) * 0.587 + Double(image.pixels[i + 2]) * 0.114) / 16)
    }

    /// Couleurs moyennes des 16 niveaux de gris, pour un écran à deux teintes comme un titre.
    /// nil pour une image grise, ou une illustration dont un même gris cache des couleurs différentes.
    static func tint(_ image: RGBImage) -> [(r: UInt8, g: UInt8, b: UInt8)?]? {
        var sum = [Int](repeating: 0, count: 48), low = [Int](repeating: 255, count: 48), high = [Int](repeating: 0, count: 48)
        var count = [Int](repeating: 0, count: 16), colored = false
        for i in stride(from: 0, to: image.pixels.count, by: 3) {
            let g = Int(level(image, i)), rgb = [Int(image.pixels[i]), Int(image.pixels[i + 1]), Int(image.pixels[i + 2])]
            count[g] += 1
            for c in 0..<3 {
                sum[g * 3 + c] += rgb[c]
                low[g * 3 + c] = min(low[g * 3 + c], rgb[c])
                high[g * 3 + c] = max(high[g * 3 + c], rgb[c])
            }
            if rgb.max()! - rgb.min()! > 12 { colored = true }
        }
        guard colored, (0..<48).allSatisfy({ high[$0] - low[$0] <= 64 || count[$0 / 3] == 0 }) else { return nil }
        return (0..<16).map { g in
            guard count[g] > 0 else { return nil }
            func mean(_ c: Int) -> UInt8 { UInt8(sum[g * 3 + c] / count[g]) }
            return (mean(0), mean(1), mean(2))
        }
    }

    /// BMP 4 bits en niveaux de gris, compressé RLE4, lignes de bas en haut.
    /// `color` remplace les gris de la palette par les couleurs de l'image, sans toucher aux points :
    /// une boîte qui ne lit pas la palette affiche les mêmes gris qu'avant.
    static func bmpRLE4(_ image: RGBImage, color: Bool = false) -> Data {
        var body = Data()
        let w = image.width, h = image.height
        for row in 0..<h {
            let y = h - 1 - row
            var count = 0, value: UInt8 = 0
            func flush() { body.append(UInt8(count)); body.append(value << 4 | value) }
            for x in 0..<w {
                let i = (y * w + x) * 3
                let gray = level(image, i)
                if x == 0 { count = 1; value = gray } else if gray == value && count < 255 { count += 1 } else {
                    flush(); count = 1; value = gray
                }
            }
            flush()
            if row < h - 1 { body.append(contentsOf: [0, 0]) }
        }
        body.append(contentsOf: [0, 1])

        var out = Data([0x42, 0x4D])
        out.appendLE32(118 + body.count); out.appendLE32(0); out.appendLE32(118)
        out.appendLE32(40); out.appendLE32(w); out.appendLE32(h)
        out.appendLE16(1); out.appendLE16(4); out.appendLE32(2); out.appendLE32(body.count)
        out.appendLE32(0); out.appendLE32(0); out.appendLE32(16); out.appendLE32(0)
        let tint = color ? tint(image) : nil
        for i in 0..<16 {
            if let own = tint?[i] { out.append(contentsOf: [own.b, own.g, own.r, 0]); continue }
            let g = UInt8(Int(255.0 / 16 * Double(i))); out.append(contentsOf: [g, g, g, 0])
        }
        return out + body
    }

    /// Vignette « liff » de la Flam, pixels RGB565.
    static func liff(_ image: RGBImage) -> Data {
        var out = Data("liff".utf8)
        out.appendBE32(image.width); out.appendBE32(image.height); out.append(0xA2)
        for i in stride(from: 0, to: image.pixels.count, by: 3) {
            let r = Int(image.pixels[i]) >> 3, g = Int(image.pixels[i + 1]) >> 2, b = Int(image.pixels[i + 2]) >> 3
            out.append(0xFE)
            out.appendLE16(r << 11 | g << 5 | b)
        }
        out.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 1])
        return out
    }
}
