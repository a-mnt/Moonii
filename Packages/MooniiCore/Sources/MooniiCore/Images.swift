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

    /// BMP 4 bits en niveaux de gris, compressé RLE4, lignes de bas en haut.
    static func bmpRLE4(_ image: RGBImage) -> Data {
        var body = Data()
        let w = image.width, h = image.height
        for row in 0..<h {
            let y = h - 1 - row
            var count = 0, value: UInt8 = 0
            func flush() { body.append(UInt8(count)); body.append(value << 4 | value) }
            for x in 0..<w {
                let i = (y * w + x) * 3
                let luma = Double(image.pixels[i]) * 0.299 + Double(image.pixels[i + 1]) * 0.587 + Double(image.pixels[i + 2]) * 0.114
                let gray = UInt8(luma / 16)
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
        for i in 0..<16 { let g = UInt8(Int(255.0 / 16 * Double(i))); out.append(contentsOf: [g, g, g, 0]) }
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
