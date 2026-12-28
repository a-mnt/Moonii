import ImageIO
import MooniiCore
import SwiftUI

/// Pochettes réduites : assez grandes pour les tuiles, bien plus légères en mémoire que l'image d'origine.
enum Thumb {
    static let side = 480

    /// Peut tourner hors du fil principal : l'image est décodée tout de suite.
    static func make(_ data: Data) -> PlatformImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return PlatformImage(data: data) }
        #if canImport(AppKit)
        return PlatformImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
        #else
        return PlatformImage(cgImage: image)
        #endif
    }

    private static var options: CFDictionary {
        [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
         kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary
    }
}

/// Images préparées sur un autre fil, puis remises au fil principal.
struct Pictures: @unchecked Sendable { var images: [URL: PlatformImage] = [:] }
