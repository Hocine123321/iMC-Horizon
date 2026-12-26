import SwiftUI
import UIKit

// The Block style's own pixel art, all drawn in code (no game pictures): the skies behind the screens, the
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

/// Calls `content` with the time about thirty times a second, or once with 0 where things should stand still: Reduce
/// motion (the system's or the app's) and lightweight visuals.
struct Moving<Content: View>: View {
    let content: (Double) -> Content
    @Environment(\.lightweight) private var lightweight
    @Environment(\.accessibilityReduceMotion) private var systemStill
    @ObservedObject private var look = BackdropLook.shared

    var body: some View {
        if lightweight || systemStill || look.still {
            content(0)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                content(timeline.date.timeIntervalSinceReferenceDate)
            }
        }
    }
}

/// The Block style's two skies, shared by the screen backdrop and the Play card: stars that twinkle by night, wind by day.
enum BlockWeather {
    static func stars(_ ctx: inout GraphicsContext, _ size: CGSize, count: Int, time: Double) {
        for i in 0..<count {
            let x = CGFloat(BlockArt.noise(i, 11, 1000)) / 1000 * size.width
            let y = CGFloat(BlockArt.noise(i, 12, 1000)) / 1000 * size.height
            let bright = i % 7 == 0
            let side: CGFloat = bright ? 3 : (i % 3 == 0 ? 2 : 1.5)
            // Each star has its own pace and starting point, so they never blink together.
            let pace = 0.5 + Double(BlockArt.noise(i, 13, 100)) / 80
            let glow = 0.5 + 0.5 * sin(time * pace + Double(BlockArt.noise(i, 14, 628)) / 100)
            let alpha = (bright ? 0.55 : 0.25) + 0.45 * glow
            ctx.fill(Path(CGRect(x: x, y: y, width: side, height: side)), with: .color(.white.opacity(alpha)))
            if bright {   // a small cross of light around the big ones
                let ray = Color.white.opacity(0.3 * glow)
                ctx.fill(Path(CGRect(x: x - 3, y: y + 1, width: 9, height: 1)), with: .color(ray))
                ctx.fill(Path(CGRect(x: x + 1, y: y - 3, width: 1, height: 9)), with: .color(ray))
            }
        }
    }

    /// Long soft streaks crossing from left to right, and a few leaves tumbling with them.
    static func wind(_ ctx: inout GraphicsContext, _ size: CGSize, streaks: Int, leaves: Int, time: Double, strength: Double) {
        for i in 0..<streaks {
            let length = 46 + CGFloat(BlockArt.noise(i, 21, 90))
            let speed = 34 + Double(BlockArt.noise(i, 22, 56))
            let span = Double(size.width + length * 2)
            let x = CGFloat((time * speed + Double(BlockArt.noise(i, 23, 1000))).truncatingRemainder(dividingBy: span)) - length
            let base = (CGFloat(i) + 0.3 + CGFloat(BlockArt.noise(i, 24, 40)) / 100) / CGFloat(streaks) * size.height
            var line = Path()
            line.move(to: CGPoint(x: x, y: base))
            line.addCurve(to: CGPoint(x: x + length, y: base),
                          control1: CGPoint(x: x + length * 0.3, y: base - 5), control2: CGPoint(x: x + length * 0.7, y: base + 5))
            ctx.stroke(line, with: .linearGradient(Gradient(colors: [.white.opacity(0), .white.opacity(strength), .white.opacity(0)]),
                                                   startPoint: CGPoint(x: x, y: base), endPoint: CGPoint(x: x + length, y: base)),
                       style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        for i in 0..<leaves {
            let speed = 46 + Double(BlockArt.noise(i, 31, 40))
            let span = Double(size.width + 40)
            let x = CGFloat((time * speed + Double(BlockArt.noise(i, 32, 1000))).truncatingRemainder(dividingBy: span)) - 20
            let base = CGFloat(BlockArt.noise(i, 33, 900) + 50) / 1000 * size.height
            let y = base + CGFloat(sin(time * 1.7 + Double(i) * 2)) * 9
            var leaf = ctx
            leaf.translateBy(x: x, y: y)
            leaf.rotate(by: .radians(time * 2.2 + Double(i)))
            leaf.fill(Path(CGRect(x: -2.5, y: -2.5, width: 5, height: 5)), with: .color(BlockArt.colour(i % 2 == 0 ? 0x6FB857 : 0x8CC96A).opacity(0.85)))
        }
    }

    /// A blocky cloud with rounded blocks, drifting slowly and coming back round.
    static func cloud(_ ctx: inout GraphicsContext, _ size: CGSize, index: Int, y: CGFloat, unit: CGFloat, alpha: Double, time: Double) {
        let width = unit * 9
        let span = Double(size.width + width)
        let start = Double(index) * span / 3 + Double(BlockArt.noise(index, 41, 80))
        let x = CGFloat((start + time * (5 + Double(index) * 2)).truncatingRemainder(dividingBy: span)) - width
        var shape = Path()
        shape.addRoundedRect(in: CGRect(x: x, y: y + unit, width: width, height: unit * 2), cornerSize: CGSize(width: unit / 2, height: unit / 2))
        shape.addRoundedRect(in: CGRect(x: x + unit * 2, y: y, width: unit * 4, height: unit * 2), cornerSize: CGSize(width: unit / 2, height: unit / 2))
        ctx.fill(shape, with: .color(.white.opacity(alpha)))
    }
}

/// Behind every screen in the Block style: a smooth night sky with stars, or a pale day sky with the wind crossing it.
struct BlockSky: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let night = scheme == .dark
        let colours: [UInt32] = night ? [0x080B1A, 0x0E1328, 0x14161F] : [0xC3DEF5, 0xDCEAF5, 0xEAE7DE]
        ZStack {
            LinearGradient(colors: colours.map { BlockArt.colour($0) }, startPoint: .top, endPoint: .bottom)
            Moving { time in
                Canvas { ctx, size in
                    if night {
                        BlockWeather.stars(&ctx, size, count: 70, time: time)
                    } else {
                        for i in 0..<3 {
                            BlockWeather.cloud(&ctx, size, index: i, y: size.height * (0.08 + 0.27 * CGFloat(i)), unit: 9, alpha: 0.55, time: time)
                        }
                        BlockWeather.wind(&ctx, size, streaks: 9, leaves: 5, time: time, strength: 0.9)
                    }
                }
            }
        }
    }
}

/// The picture at the top of the Play card: a day scene in light mode, a night scene in dark mode.
struct BlockScene: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let night = scheme == .dark
        Moving { time in
            Canvas { ctx, size in draw(&ctx, size, night: night, time: time) }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, night: Bool, time: Double) {
        let width = size.width, height = size.height
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ hex: UInt32, _ alpha: Double = 1) {
            ctx.fill(Path(CGRect(x: x, y: y, width: w, height: h)), with: .color(BlockArt.colour(hex).opacity(alpha)))
        }

        let sky: [UInt32] = night ? [0x0A0F2B, 0x17204A, 0x2B3566] : [0x6FB2FA, 0x9BCBFC, 0xD3ECFF]
        ctx.fill(Path(CGRect(origin: .zero, size: size)),
                 with: .linearGradient(Gradient(colors: sky.map { BlockArt.colour($0) }), startPoint: .zero, endPoint: CGPoint(x: 0, y: height)))

        if night {
            BlockWeather.stars(&ctx, CGSize(width: width, height: height * 0.6), count: 34, time: time)
            for (grow, alpha) in [(CGFloat(12), 0.05), (6, 0.09)] {
                rect(width - 52 - grow, 12 - grow, 24 + grow * 2, 24 + grow * 2, 0xE8ECF5, alpha)
            }
            rect(width - 52, 12, 24, 24, 0xEDF0F8)
            rect(width - 46, 18, 6, 6, 0xC6CCE0); rect(width - 38, 26, 5, 5, 0xC6CCE0)
        } else {
            for (grow, alpha) in [(CGFloat(14), 0.14), (7, 0.24)] {
                rect(width - 56 - grow, 12 - grow, 28 + grow * 2, 28 + grow * 2, 0xFFF3A6, alpha)
            }
            rect(width - 56, 12, 28, 28, 0xFFEE8C); rect(width - 50, 18, 16, 16, 0xFFD94A)
            for i in 0..<3 {
                BlockWeather.cloud(&ctx, size, index: i, y: 8 + CGFloat(i) * 12, unit: 6, alpha: 0.92, time: time)
            }
        }

        // Hills: thin columns under two slow waves, so the slopes are smooth and still built of blocks.
        let step: CGFloat = 3
        var x: CGFloat = 0
        while x < width {
            let far: Double = 46 + sin(Double(x) / 47) * 10 + sin(Double(x) / 19 + 1) * 3
            let near: Double = 33 + sin(Double(x) / 33 + 2.4) * 9 + sin(Double(x) / 13) * 2
            let farTop = height - CGFloat((far / 3).rounded() * 3), nearTop = height - CGFloat((near / 3).rounded() * 3)
            rect(x, farTop, step, height - farTop, night ? 0x1A2F4C : 0x8CC79A)
            rect(x, nearTop, step, height - nearTop, night ? 0x16392A : 0x5EAA62)
            x += step
        }

        // One tree, leaning with the wind; its leaves move more than its trunk.
        let tree = max(30, width * 0.2)
        let sway = night ? CGFloat(sin(time * 0.6)) * 0.8 : CGFloat(sin(time * 1.6) + 0.5 * sin(time * 3.1)) * 1.8 + 1.2
        rect(tree + 12, height - 52, 10, 30, night ? 0x3A2A1C : 0x7A5230)
        rect(tree + sway, height - 74, 34, 24, night ? 0x1E5030 : 0x3F9140)
        rect(tree + 6 + sway * 1.4, height - 84, 22, 10, night ? 0x245C37 : 0x4CA048)
        rect(tree + 6 + sway, height - 68, 8, 8, night ? 0x2C6B40 : 0x62B455)
        rect(tree + 22 + sway, height - 60, 6, 6, night ? 0x2C6B40 : 0x62B455)

        // Ground: a band of grass over plain earth, with a few stones.
        ctx.fill(Path(CGRect(x: 0, y: height - 18, width: width, height: 18)),
                 with: .linearGradient(Gradient(colors: [BlockArt.colour(night ? 0x3A2A1E : 0x9A6B45), BlockArt.colour(night ? 0x2B1F16 : 0x80563A)]),
                                       startPoint: CGPoint(x: 0, y: height - 18), endPoint: CGPoint(x: 0, y: height)))
        for i in 0..<14 {
            rect(CGFloat(BlockArt.noise(i, 51, 1000)) / 1000 * width, height - 11 + CGFloat(BlockArt.noise(i, 52, 7)), 4, 3,
                 night ? 0x4A382A : 0xAE7D52)
        }
        rect(0, height - 24, width, 7, night ? 0x2C6B33 : 0x6CBB45)
        rect(0, height - 17, width, 3, night ? 0x23552A : 0x56A037)
        // Tufts of grass that bend with the wind.
        for i in 0..<Int(width / 14) {
            let base = CGFloat(i) * 14 + CGFloat(BlockArt.noise(i, 53, 9))
            let bend = night ? 0 : CGFloat(sin(time * 2.4 - Double(base) / 40)) * 1.5 + 1
            rect(base, height - 27, 3, 3, night ? 0x2C6B33 : 0x6CBB45)
            rect(base + bend, height - 30, 2, 3, night ? 0x347A3B : 0x80CC55)
        }

        if !night { BlockWeather.wind(&ctx, CGSize(width: width, height: height * 0.75), streaks: 5, leaves: 4, time: time, strength: 0.95) }
    }
}
