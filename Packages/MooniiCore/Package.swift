// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MooniiCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "MooniiCore", targets: ["MooniiCore"])],
    targets: [
        // Encodeur et décodeur MP3 LAME (LGPL). Toujours optimisé, sinon la conversion est très lente en Debug.
        .target(name: "CLame", exclude: ["COPYING"], cSettings: [
            .define("HAVE_CONFIG_H"), .define("HAVE_MPGLIB"), .headerSearchPath("."), .unsafeFlags(["-O2", "-w"]),
        ]),
        .target(name: "CZlib", linkerSettings: [.linkedLibrary("z")]),
        // Mesure et correction du volume, optimisées pour la même raison.
        .target(name: "CSound", cSettings: [.unsafeFlags(["-O2"])]),
        .target(name: "MooniiCore", dependencies: ["CLame", "CZlib", "CSound"]),
        .testTarget(name: "MooniiCoreTests", dependencies: ["MooniiCore"]),
    ],
    swiftLanguageModes: [.v5]
)
