import SwiftUI
import UIKit

// The Block style's own pixel art, all drawn in code (no game pictures): the speckled ground behind the screens, the
// landscape on the Play card, and the raised slab that cards, buttons and icon tiles are made of.

enum BlockArt {
    /// A fixed pseudo-random number in 0..<n for a cell, so every draw gives the same picture.
    static func noise(_ x: Int, _ y: Int, _ n: Int) -> Int {
        var h = UInt32(truncatingIfNeeded: x &* 374_761_393 &+ y &* 668_265_263)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        return Int((h ^ (h >> 16)) % UInt32(n))
    }

    static func colour(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }

    private static var tiles: [Bool: UIImage] = [:]

    /// One 96 pt square of speckled ground, drawn once per colour scheme and tiled.
    static func ground(dark: Bool) -> UIImage {
        if let tile = tiles[dark] { return tile }
        let shades: [UInt32] = dark ? [0x131417, 0x131417, 0x131417, 0x17191D, 0x101114, 0x1B1D22]
                                    : [0xE5E3DD, 0xE5E3DD, 0xE5E3DD, 0xE0DDD6, 0xE9E7E2, 0xDBD8D0]
        let cell: CGFloat = 6, side = 16
        let size = CGSize(width: cell * CGFloat(side), height: cell * CGFloat(side))
        let tile = UIGraphicsImageRenderer(size: size).image { rc in
            for y in 0..<side {
                for x in 0..<side {
                    UIColor(colour(shades[noise(x, y, shades.count)])).setFill()
                    rc.fill(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell))
                }
            }
        }
        tiles[dark] = tile
        return tile
    }
}

/// A raised block: light top and left edges, shaded bottom and right, a dark outline and a hard shadow under it.
struct BlockPanel: View {
    var fill: Color
    var outline: Color = Palette.stoneLine
    var radius: CGFloat = 4
    var depth: CGFloat = 4
    var edge: CGFloat = 3

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(fill)
            .overlay(alignment: .top) { Palette.bevelLight.frame(height: edge) }
            .overlay(alignment: .leading) { Palette.bevelLight.frame(width: edge) }
            .overlay(alignment: .bottom) { Palette.bevelShade.frame(height: edge) }
            .overlay(alignment: .trailing) { Palette.bevelShade.frame(width: edge) }
            .clipShape(shape)
            .overlay(shape.strokeBorder(outline, lineWidth: 2))
            .background(shape.fill(Palette.blockShadow).offset(y: depth))
    }
}

/// The picture at the top of the Play card: a day scene in light mode, a night scene in dark mode. Still, not animated.
struct BlockScene: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let night = scheme == .dark
        Canvas { ctx, size in
            let cell: CGFloat = 6
            let cols = Int((size.width / cell).rounded(.up)), rows = Int((size.height / cell).rounded(.up))
            func block(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ hex: UInt32) {
                ctx.fill(Path(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: CGFloat(w) * cell, height: CGFloat(h) * cell)),
                         with: .color(BlockArt.colour(hex)))
            }

            // Sky, in three flat bands.
            let sky: [UInt32] = night ? [0x0B1030, 0x121A42, 0x1B2554] : [0x79B8FF, 0x93C7FF, 0xB4DAFF]
            for (i, hex) in sky.enumerated() { block(0, i * rows / 3, cols, rows / 3 + 1, hex) }

            // Sun or moon, stars and clouds.
            if night {
                for i in 0..<28 { block(BlockArt.noise(i, 1, max(cols, 1)), BlockArt.noise(i, 2, max(rows - 7, 1)), 1, 1, i % 4 == 0 ? 0xFFFFFF : 0x8E9AD0) }
                block(cols - 9, 2, 4, 4, 0xE8ECF5); block(cols - 8, 3, 1, 1, 0xB9C0D6); block(cols - 7, 4, 1, 1, 0xB9C0D6)
            } else {
                block(cols - 10, 2, 5, 5, 0xFFF3A6); block(cols - 9, 3, 3, 3, 0xFFD94A)
                for (x, y) in [(5, 3), (cols * 2 / 5, 2), (cols * 3 / 5, 5)] {
                    block(x, y + 1, 9, 2, 0xFFFFFF); block(x + 2, y, 4, 1, 0xFFFFFF)
                }
            }

            // Far hills, then near ones: stepped columns.
            let far = [3, 4, 5, 6, 6, 5, 4, 3, 2, 3, 4, 4, 3], near = [2, 2, 3, 3, 2, 1, 1, 2, 3, 4, 4, 3, 2, 1]
            for x in 0..<cols {
                let a = far[(x / 3) % far.count] + 3, b = near[(x / 2 + 5) % near.count] + 2
                block(x, rows - a - 3, 1, a, night ? 0x172C45 : 0x7FB58A)
                block(x, rows - b - 3, 1, b, night ? 0x143626 : 0x58A05A)
            }

            // One tree.
            let tree = max(4, cols / 5)
            block(tree + 2, rows - 9, 2, 5, night ? 0x3A2A1C : 0x7A5230)
            block(tree, rows - 13, 6, 4, night ? 0x1C4A2A : 0x3E8E3E)
            block(tree + 1, rows - 14, 4, 1, night ? 0x1C4A2A : 0x3E8E3E)
            for i in 0..<7 { block(tree + BlockArt.noise(i, 5, 6), rows - 13 + BlockArt.noise(i, 6, 4), 1, 1, night ? 0x27603A : 0x55A84B) }

            // Ground: grass, with a ragged edge into speckled dirt.
            let grass: [UInt32] = night ? [0x2C6B33, 0x255C2C] : [0x6CBB45, 0x5CA83A]
            let dirt: [UInt32] = night ? [0x3C2A1D, 0x312218, 0x473224] : [0x9A6B45, 0x84593A, 0xAE7D52]
            for x in 0..<cols {
                block(x, rows - 4, 1, 1, grass[BlockArt.noise(x, 7, 2)])
                for y in (rows - 3)..<rows { block(x, y, 1, 1, dirt[BlockArt.noise(x, y, 3)]) }
                if BlockArt.noise(x, 9, 3) > 0 { block(x, rows - 3, 1, 1, grass[BlockArt.noise(x, 8, 2)]) }
            }
        }
        .accessibilityHidden(true)
    }
}
