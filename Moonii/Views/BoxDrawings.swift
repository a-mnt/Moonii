import SwiftUI

/// Dessin de la page Transferts : la boîte qui reçoit le pack est devant, l'autre derrière.
/// Le halo s'éclaire avec la progression.
struct BoxesView: View {
    let glow: Double
    let cover: PlatformImage?
    var lunii = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Halo(glow: glow, center: Palette.ink.opacity(0.45))
            if lunii {
                FlamDrawing(height: 160, cover: nil).rotationEffect(.degrees(8)).offset(x: 184, y: 2)
                BoxImage(lunii: true).frame(width: 212, height: 120).offset(x: 14, y: 56)
            } else {
                BoxImage(lunii: true).frame(width: 186, height: 105).rotationEffect(.degrees(-8)).offset(x: 0, y: 56)
                FlamDrawing(height: 168, cover: cover).offset(x: 182, y: 6)
            }
        }
        .frame(width: 300, height: 180, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// La Flam, avec la pochette du pack à la place de l'image de son écran.
private struct FlamDrawing: View {
    let height: CGFloat
    let cover: PlatformImage?
    private var width: CGFloat { height * 0.69 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            BoxImage(lunii: false).frame(width: width, height: height)
            if let cover {
                Image(platform: cover).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: width * 0.673, height: height * 0.353)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .offset(x: width * 0.167, y: height * 0.103)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }
}

/// Dessin de la page Créations : un son devient un pack, avec sa pochette.
struct MakingView: View {
    let glow: Double
    let cover: PlatformImage?
    private static let wave: [CGFloat] = [14, 30, 52, 38, 62, 44, 24, 48, 30, 14]
    private let edge = Color(hex: 0xB87F00)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Halo(glow: glow)
            sound.rotationEffect(.degrees(-8)).offset(x: 8, y: 42)
            pack.offset(x: 158, y: 8)
        }
        .frame(width: 300, height: 180, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private var sound: some View {
        ZStack(alignment: .topLeading) {
            Shell(width: 152, height: 106, color: Palette.pale, edge: Color(hex: 0x8FBAB7), rim: .white)
            HStack(spacing: 5) {
                ForEach(0..<Self.wave.count, id: \.self) { i in
                    Capsule().fill(i % 3 == 1 ? Palette.lamp : Palette.ground).frame(width: 6, height: Self.wave[i])
                }
            }
            .frame(width: 152, height: 112)
        }
        .frame(width: 152, height: 113, alignment: .topLeading)
    }

    private var pack: some View {
        ZStack(alignment: .topLeading) {
            Shell(width: 130, height: 158, color: Palette.lamp, edge: edge, rim: Color.white.opacity(0.45))
            Picture(cover: cover, width: 96, height: 96).offset(x: 17, y: 18)
            Capsule().fill(.white).frame(width: 80, height: 7).offset(x: 25, y: 124)
            Capsule().fill(edge).frame(width: 48, height: 6).offset(x: 41, y: 136)
        }
        .frame(width: 130, height: 165, alignment: .topLeading)
    }
}

/// Halo derrière un dessin, plus clair à mesure que le travail avance.
private struct Halo: View {
    let glow: Double
    var center = Palette.ground
    var body: some View {
        ZStack(alignment: .topLeading) {
            disc(165, 90, 128, Palette.strong)
            disc(165, 90, 98, center)
        }
        .opacity(0.25 + 0.75 * glow)
    }
}

/// Pochette dans son cadre sombre, ou une lune étoilée.
private struct Picture: View {
    let cover: PlatformImage?
    let width, height: CGFloat
    var body: some View {
        ZStack {
            Palette.ink
            if let cover {
                Image(platform: cover).resizable().aspectRatio(contentMode: .fill).frame(width: width - 8, height: height - 8)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Image(systemName: "moon.stars.fill").font(.ui(28)).foregroundStyle(Palette.lamp)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Disque placé par son centre, dans un repère partant du coin haut gauche.
@MainActor
private func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ color: Color) -> some View {
    Circle().fill(color).frame(width: radius * 2, height: radius * 2).offset(x: x - radius, y: y - radius)
}

/// Coque arrondie avec son épaisseur et son liseré.
private struct Shell: View {
    let width, height: CGFloat
    let color, edge, rim: Color
    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 28, style: .continuous).fill(edge).frame(width: width, height: height).offset(y: 7)
            RoundedRectangle(cornerRadius: 28, style: .continuous).fill(color).frame(width: width, height: height)
            RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(rim, lineWidth: 2.5)
                .frame(width: width - 14, height: height - 14).offset(x: 7, y: 7)
        }
    }
}
