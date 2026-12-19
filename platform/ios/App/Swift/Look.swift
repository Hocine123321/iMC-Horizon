import SwiftUI
import Combine
import UIKit

// iMC's look. The glass is ONLY the system's: `glassEffect`, `GlassEffectContainer`, `.glass` and `.glassProminent`
// on iOS 26 and later, the system's own materials before that. Nothing here draws a glass imitation.

// MARK: - The ground behind every screen

/// The whole ground behind a screen, drawn ONCE into a single bitmap: navy at the top, wine at the bottom, a blue glow
/// and a red glow in the corners, and a faint grid of squares like a block world seen from above, fading out downwards.
/// "Colour balance" in Settings moves the mix; "Backdrop colour" sets how strong it is.
///
/// The first version was a ZStack of a linear gradient, two radial gradients and a masked Canvas, rebuilt for every tab
/// and pushed page. Liquid Glass samples whatever is behind it on every frame it moves, so each card over that stack
/// made the system composite four layers again while scrolling. One flat image behind the glass costs a texture read.
/// The bitmap is kept for the last size, colours and mix, so a new screen reuses it and only a change in Settings
/// draws it again.
struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.brand) private var brand
    @Environment(\.brand2) private var brand2
    @Environment(\.blockStyle) private var blockStyle
    @ObservedObject private var look = BackdropLook.shared

    var body: some View {
        if blockStyle {
            // Block style: one flat stone grey, no bitmap to draw.
            Palette.stoneGround.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        } else {
            glassGround
        }
    }

    private var glassGround: some View {
        GeometryReader { geo in
            if let image = BackdropCache.image(size: geo.size, scheme: scheme, brand: brand, brand2: brand2,
                                               strength: look.strength, balance: look.balance) {
                Image(uiImage: image).resizable().frame(width: geo.size.width, height: geo.size.height)
            } else {
                Palette.ink
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Only what the backdrop depends on, so a change to any other setting does not redraw it (and a screen that shows the
/// backdrop does not observe every preference in the app).
final class BackdropLook: ObservableObject {
    static let shared = BackdropLook()
    @Published private(set) var strength: Double
    @Published private(set) var balance: Double
    private var watch: AnyCancellable?
    private init() {
        strength = Prefs.shared.intensity
        balance = Prefs.shared.balance
        watch = Prefs.shared.objectWillChange
            .receive(on: DispatchQueue.main)          // after the change has landed
            // A slider drag changes these sixty times a second; the picture is drawn at most about ten times a second
            // while it moves, and once more when it stops.
            .throttle(for: .milliseconds(100), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in
                guard let self else { return }
                let s = Prefs.shared.intensity, b = Prefs.shared.balance
                if s != self.strength { self.strength = s }
                if b != self.balance { self.balance = b }
            }
    }
}

enum BackdropCache {
    private static var key = ""
    private static var cached: UIImage?

    /// Gives the bitmap back (the launcher is gone, the game needs the memory).
    static func release() { key = ""; cached = nil }

    static func image(size: CGSize, scheme: ColorScheme, brand: Color, brand2: Color, strength: Double, balance: Double) -> UIImage? {
        guard size.width > 1, size.height > 1 else { return nil }
        let style: UIUserInterfaceStyle = scheme == .dark ? .dark : .light
        let traits = UITraitCollection(userInterfaceStyle: style)
        // The palette is dynamic (one colour for dark, one for light): resolve it for the scheme being drawn.
        let ink = UIColor(Palette.ink).resolvedColor(with: traits)
        let wine = UIColor(Palette.wine).resolvedColor(with: traits)
        let c1 = UIColor(brand).resolvedColor(with: traits)
        let c2 = UIColor(brand2).resolvedColor(with: traits)
        func rgb(_ c: UIColor) -> String {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            c.getRed(&r, green: &g, blue: &b, alpha: &a)
            return String(format: "%.3f,%.3f,%.3f", r, g, b)
        }
        let k = "\(Int(size.width))x\(Int(size.height))/\(scheme == .dark)/\(rgb(c1))/\(rgb(c2))/\(String(format: "%.2f", strength))/\(String(format: "%.2f", balance))"
        if k == key, let cached { return cached }

        let s = strength * 2                                          // 1 at the default
        let base = scheme == .dark ? 0.50 : 0.30
        // Balance 0 is all brand, 1 is all the other one; the middle is an even mix.
        let a1 = min(0.95, base * s * min(1.4, 2 * (1 - balance)))
        let a2 = min(0.95, base * s * min(1.4, 2 * balance))

        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = true
        format.scale = min(format.scale, 2)                           // smooth gradients need no more
        let image = UIGraphicsImageRenderer(size: size, format: format).image { rc in
            let ctx = rc.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            func gradient(_ colours: [UIColor], _ locations: [CGFloat]) -> CGGradient {
                CGGradient(colorsSpace: space, colors: colours.map { $0.cgColor } as CFArray, locations: locations)!
            }
            // Navy to wine, top to bottom.
            ctx.drawLinearGradient(gradient([ink, wine], [0, 1]), start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            // The two glows, clear at their edge.
            func glow(_ colour: UIColor, alpha: Double, at centre: CGPoint, radius: CGFloat) {
                ctx.drawRadialGradient(gradient([colour.withAlphaComponent(alpha), colour.withAlphaComponent(0)], [0, 1]),
                                       startCenter: centre, startRadius: 0, endCenter: centre, endRadius: radius, options: [])
            }
            glow(c1, alpha: a1, at: .zero, radius: 560)
            glow(c2, alpha: a2, at: CGPoint(x: size.width, y: size.height), radius: 620)
            // The grid, fading out downwards (the mask the old version used, applied while drawing).
            let cell: CGFloat = 36
            let cols = Int(size.width / cell) + 1, rows = Int(size.height / cell) + 1
            for r in 0..<rows {
                for col in 0..<cols {
                    // A fixed pseudo-random pattern (no animation, no state): the same picture every time.
                    let h = (r &* 73856093) ^ (col &* 19349663)
                    let v = Double(abs(h % 1000)) / 1000
                    guard v > 0.58 else { continue }
                    let rect = CGRect(x: CGFloat(col) * cell + 2, y: CGFloat(r) * cell + 2, width: cell - 4, height: cell - 4)
                    let fade = max(0, 1 - Double(rect.midY / size.height))
                    ctx.setFillColor(((h & 4) == 0 ? c1 : c2).withAlphaComponent((0.05 + (v - 0.58) * 0.30) * fade).cgColor)
                    ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 6).cgPath)
                    ctx.fillPath()
                }
            }
        }
        key = k
        cached = image
        return image
    }
}

// MARK: - System glass

@available(iOS 26.0, *)
private func makeGlass(tint: Color?, interactive: Bool) -> Glass {
    var glass = Glass.regular
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}

/// One surface, three ways to draw it: system Liquid Glass (iOS 26 and later), the system's material (before that), or a
/// plain tinted fill. The tinted fill is used when it is asked for outright (the file manager), or when Lightweight
/// visuals is on and the surface is one of many or large (`repeated`): glass samples what is behind it on every frame it
/// moves, so a list of twenty cards costs far more than one.
private struct SurfaceModifier: ViewModifier {
    enum Kind { case rect(CGFloat), capsule, circle }
    let kind: Kind
    let tint: Color?
    let interactive: Bool
    let repeated: Bool
    let forceTinted: Bool
    @Environment(\.lightweight) private var lightweight
    @Environment(\.colorScheme) private var scheme
    @Environment(\.brand) private var brand
    @Environment(\.blockStyle) private var blockStyle

    @ViewBuilder func body(content: Content) -> some View {
        if blockStyle {
            content.background { block }
        } else if forceTinted || (lightweight && repeated) {
            content.background { tinted }
        } else if #available(iOS 26.0, *) {
            switch kind {
            case .rect(let r): content.glassEffect(makeGlass(tint: tint, interactive: interactive), in: .rect(cornerRadius: r))
            case .capsule: content.glassEffect(makeGlass(tint: tint, interactive: interactive), in: Capsule())
            case .circle: content.glassEffect(makeGlass(tint: tint, interactive: interactive), in: Circle())
            }
        } else {
            switch kind {
            case .rect(let r):
                content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: r, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(Color.white.opacity(0.10)))
            case .capsule:
                content.background(.regularMaterial, in: Capsule()).overlay(Capsule().strokeBorder(Color.white.opacity(0.10)))
            case .circle:
                content.background(.regularMaterial, in: Circle()).overlay(Circle().strokeBorder(Color.white.opacity(0.10)))
            }
        }
    }

    /// Block style: a solid stone surface, a 3 pt dark underside, a 2 pt border. A card that was tinted (a notice, a
    /// warning) takes the accent border instead of a wash, so the accent marks what needs a look.
    @ViewBuilder private var block: some View {
        let r: CGFloat = {
            switch kind {
            case .rect(let r): return min(r, 8)
            case .capsule: return 5
            case .circle: return 6
            }
        }()
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        shape.fill(Palette.stoneSurface)
            .overlay(alignment: .bottom) { Palette.bevelShade.frame(height: 3) }
            .clipShape(shape)
            .overlay(shape.strokeBorder(tint == nil ? Palette.stoneLine : brand, lineWidth: 2))
    }

    /// A flat fill: a faint neutral, a wash of the tint (or the accent), and a hairline. Nothing samples what is behind it.
    @ViewBuilder private var tinted: some View {
        let wash = (tint ?? brand).opacity(scheme == .dark ? 0.13 : 0.10)
        let base = Color.primary.opacity(scheme == .dark ? 0.07 : 0.05)
        let line = Color.primary.opacity(0.09)
        switch kind {
        case .rect(let r):
            RoundedRectangle(cornerRadius: r, style: .continuous).fill(base)
                .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).fill(wash))
                .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(line))
        case .capsule:
            Capsule().fill(base).overlay(Capsule().fill(wash)).overlay(Capsule().strokeBorder(line))
        case .circle:
            Circle().fill(base).overlay(Circle().fill(wash)).overlay(Circle().strokeBorder(line))
        }
    }
}

/// Block style buttons: a flat block with a light top edge and a dark underside that sinks a little when pressed.
/// Prominent ones take the accent colour; the others are raised stone.
private struct BlockButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.brand) private var brand
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.blockButtonPadded) private var padded

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return configuration.label
            .foregroundStyle(prominent ? Palette.readable(on: brand, scheme: scheme) : Color.primary)
            .padding(.horizontal, padded ? 12 : 0)
            .padding(.vertical, padded ? 8 : 0)
            .background(prominent ? brand : Palette.stoneRaised)
            .overlay(alignment: .top) { Palette.bevelLight.frame(height: 2) }
            .overlay(alignment: .bottom) { Palette.bevelShade.frame(height: 4) }
            .clipShape(shape)
            .offset(y: configuration.isPressed ? 2 : 0)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(shape)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { Haptics.blockDown() }
            }
    }
}

private struct PrimaryActionModifier: ViewModifier {
    @Environment(\.blockStyle) private var blockStyle
    @ViewBuilder func body(content: Content) -> some View {
        if blockStyle { content.buttonStyle(BlockButtonStyle(prominent: true)) }
        else if #available(iOS 26.0, *) { content.buttonStyle(.glassProminent) }
        else { content.buttonStyle(.borderedProminent) }
    }
}

private struct CircleShapeModifier: ViewModifier {
    @Environment(\.blockStyle) private var blockStyle
    @ViewBuilder func body(content: Content) -> some View {
        if blockStyle { content.environment(\.blockButtonPadded, false) }
        else if #available(iOS 17.0, *) { content.buttonBorderShape(.circle) }
        else { content }
    }
}

/// Secondary buttons: the system glass button, or the plain bordered one in lightweight mode.
private struct SecondaryActionModifier: ViewModifier {
    @Environment(\.lightweight) private var lightweight
    @Environment(\.blockStyle) private var blockStyle
    @ViewBuilder func body(content: Content) -> some View {
        if blockStyle { content.buttonStyle(BlockButtonStyle(prominent: false)) }
        else if lightweight { content.buttonStyle(.bordered) }
        else if #available(iOS 26.0, *) { content.buttonStyle(.glass) }
        else { content.buttonStyle(.bordered) }
    }
}

extension View {
    /// A card of system Liquid Glass on iOS 26 and later; the system's material before that. `repeated` marks the cards
    /// that come in numbers or cover a lot of the screen (list rows, groups), which Lightweight visuals draws flat.
    func glassCard(cornerRadius: CGFloat = 26, tint: Color? = nil, interactive: Bool = false, repeated: Bool = false) -> some View {
        modifier(SurfaceModifier(kind: .rect(cornerRadius), tint: tint, interactive: interactive, repeated: repeated, forceTinted: false))
    }

    /// The same in a capsule: chips, small status pills.
    func glassCapsule(tint: Color? = nil, interactive: Bool = false, repeated: Bool = true) -> some View {
        modifier(SurfaceModifier(kind: .capsule, tint: tint, interactive: interactive, repeated: repeated, forceTinted: false))
    }

    func glassCircle(tint: Color? = nil, interactive: Bool = false, repeated: Bool = false) -> some View {
        modifier(SurfaceModifier(kind: .circle, tint: tint, interactive: interactive, repeated: repeated, forceTinted: false))
    }

    /// A flat tinted card, always: for screens that are long lists (the file manager), where glass would be too much.
    func tintedCard(cornerRadius: CGFloat = 20, tint: Color? = nil) -> some View {
        modifier(SurfaceModifier(kind: .rect(cornerRadius), tint: tint, interactive: false, repeated: true, forceTinted: true))
    }

    func primaryAction() -> some View { modifier(PrimaryActionModifier()) }

    func secondaryAction() -> some View { modifier(SecondaryActionModifier()) }

    /// A round button. `buttonBorderShape(.circle)` needs iOS 17; the deployment target is 16.
    func circleShape() -> some View { modifier(CircleShapeModifier()) }

    /// The scroll content of a screen: the backdrop behind it, side margins and room under the tab bar.
    func screenBackground() -> some View {
        self.background(Backdrop())
    }
}

extension Font {
    /// Pixelify Sans Bold (App/Fonts, registered by UIAppFonts), the Block style's face for titles. It scales with Dynamic
    /// Type like `relativeTo`'s style. If the file were missing, SwiftUI falls back to the system font.
    static func pixel(_ size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
        .custom("PixelifySans-Bold", size: size, relativeTo: style)
    }
}

/// The checkered stone of the Block style hero card: 24 pt squares alternating between two greys. Drawn once, as one
/// Canvas, and only while the Block style is on.
struct StoneChecker: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Palette.stoneSurface))
            let cell: CGFloat = 24
            let cols = Int(size.width / cell) + 1, rows = Int(size.height / cell) + 1
            for r in 0..<rows {
                for c in 0..<cols where (r + c) % 2 == 0 {
                    ctx.fill(Path(CGRect(x: CGFloat(c) * cell, y: CGFloat(r) * cell, width: cell, height: cell)),
                             with: .color(Palette.stoneRaised))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Groups nearby glass so the system can blend and morph it as one piece (iOS 26); a plain container before that.
struct GlassStack<Content: View>: View {
    var spacing: CGFloat
    let content: Content
    init(spacing: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }
    // Deliberately NOT a GlassEffectContainer. A container merges glass shapes that sit within `spacing` of each
    // other into one blob, which pinched the Share / Copy / trash buttons and the Marketplace tabs into waisted
    // shapes (owner's screenshots, 2026-11-12), and it makes the system re-evaluate every shape as the list
    // scrolls. Each card and chip here is meant to stay its own shape, so they stand alone. The parameters stay
    // so the call sites do not change.
    var body: some View { content }
}

// MARK: - Building blocks

struct SectionLabel: View {
    let text: String
    @Environment(\.blockStyle) private var blockStyle
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(blockStyle ? .pixel(14, relativeTo: .footnote) : .footnote.weight(.semibold)).tracking(1.1)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.top, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One glass card holding rows. Put `Sep()` between rows.
struct GlassGroup<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity)
            .glassCard(cornerRadius: 24, repeated: true)
    }
}

/// The thin line between two rows, starting under the text (after the icon tile).
struct Sep: View {
    var inset: CGFloat = 62
    var body: some View {
        Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 0.5).padding(.leading, inset)
    }
}

/// A rounded square with a symbol on a gradient of the theme's first colour: the icon of a row. Every row icon is that one
/// colour (brand2, the theme's second colour, is only for the two colour pickers, whose icons show the colour they change);
/// ok, warn and bad are for states.
struct IconTile: View {
    enum Tone { case brand, brand2, neutral, ok, warn, bad }
    let symbol: String
    var tone: Tone = .brand
    var size: CGFloat = 34
    @Environment(\.brand) private var brand
    @Environment(\.brand2) private var brand2
    @Environment(\.brandDeep) private var brandDeep
    @Environment(\.brand2Deep) private var brand2Deep
    @Environment(\.blockStyle) private var blockStyle

    private var colours: [Color] {
        switch tone {
        case .brand: return [brand, brandDeep]
        case .brand2: return [brand2, brand2Deep]
        case .neutral: return [Color.gray, Color.gray.opacity(0.7)]
        case .ok: return [Palette.ok, Palette.ok.opacity(0.7)]
        case .warn: return [Palette.warn, Palette.warn.opacity(0.7)]
        case .bad: return [Palette.red, Palette.redDeep]
        }
    }

    @ViewBuilder var body: some View {
        if blockStyle {
            // A flat square: the tone's colour for the symbol, a soft fill of it, a 2 pt border of it.
            let tone = colours[0]
            let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
            Image(systemName: symbol)
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(tone)
                .frame(width: size, height: size)
                .background(tone.opacity(0.16), in: shape)
                .overlay(shape.strokeBorder(tone, lineWidth: 2))
                .accessibilityHidden(true)
        } else {
            Image(systemName: symbol)
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(LinearGradient(colors: colours, startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

/// The label of a row that opens something: icon tile, title, a grey line, a chevron.
struct RowLabel: View {
    let symbol: String
    var tone: IconTile.Tone = .brand
    let title: String
    var detail: String? = nil
    var value: String? = nil
    var chevron = true

    var body: some View {
        HStack(spacing: 14) {
            IconTile(symbol: symbol, tone: tone)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let value { Text(value).font(.subheadline).foregroundStyle(.secondary) }
            if chevron { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// A switch row.
struct ToggleRow: View {
    let symbol: String
    var tone: IconTile.Tone = .brand
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 14) {
            IconTile(symbol: symbol, tone: tone)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: $isOn).labelsHidden()
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// A small coloured dot with a word: the state of something.
struct StatusPill: View {
    enum Kind { case ok, warn, bad, info }
    let kind: Kind
    let text: String
    @Environment(\.brand) private var brand
    private var colour: Color {
        switch kind {
        case .ok: return Palette.ok
        case .warn: return Palette.warn
        case .bad: return Palette.red
        case .info: return brand
        }
    }
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(colour).frame(width: 8, height: 8)
            Text(text).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .glassCapsule()
    }
}

/// A bar that fills from blue to red.
struct MixBar: View {
    let fraction: Double
    var height: CGFloat = 10
    @Environment(\.brand) private var brand
    @Environment(\.brand2) private var brand2
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(LinearGradient(colors: [brand, brand2], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, g.size.width * CGFloat(min(1, max(0, fraction)))))
            }
        }
        .frame(height: height)
        .accessibilityValue("\(Int((min(1, max(0, fraction)) * 100).rounded())) percent")
    }
}

/// Long text (logs, licences) in pieces, so only what is on screen is laid out.
struct LongText: View {
    let text: String
    var font: Font = .system(size: 11, design: .monospaced)
    var linesPerChunk = 40

    /// Split once per text. The first version split and joined every line of a log (up to 256 KB) each time the body was
    /// evaluated, which is every time anything in the page changed, a keystroke in the search box included.
    @State private var chunks: [String] = []
    @State private var splitFrom: Int = -1

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(chunks.enumerated()), id: \.offset) { _, chunk in
                Text(chunk).font(font).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { split() }
        .onChange(of: text) { _ in split() }
    }

    private func split() {
        let key = text.hashValue
        guard key != splitFrom else { return }
        splitFrom = key
        let lines = text.components(separatedBy: "\n")
        chunks = stride(from: 0, to: lines.count, by: linesPerChunk).map {
            lines[$0..<min($0 + linesPerChunk, lines.count)].joined(separator: "\n")
        }
    }
}

// MARK: - The mark

/// The app's mark: a Minecraft dirt block. Drawn in code, so it is the same picture as the app icon
/// (tools/make_app_icon.py) at any size.
struct BrandMark: View {

    // The dirt texture's browns (the game's own dirt, three of them common, a few darker and lighter).
    private static let dirt: [(Double, Double, Double)] = [
        (134, 96, 67), (134, 96, 67), (134, 96, 67), (121, 85, 58), (121, 85, 58), (150, 108, 74), (110, 76, 52), (160, 118, 84), (96, 66, 44),
    ]

    private static func cell(_ face: Int, _ i: Int, _ j: Int) -> (Double, Double, Double) {
        let h = abs((face &* 7919) ^ (i &* 73856093) ^ (j &* 19349663))
        return dirt[h % dirt.count]
    }

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height)
            let cx = size.width / 2, cy = size.height / 2
            let r = s * 0.46, h = r * 0.8660254
            let T = CGPoint(x: cx, y: cy - r), TR = CGPoint(x: cx + h, y: cy - r / 2), TL = CGPoint(x: cx - h, y: cy - r / 2)
            let C = CGPoint(x: cx, y: cy), BL = CGPoint(x: cx - h, y: cy + r / 2), B = CGPoint(x: cx, y: cy + r)
            let n = 6
            func face(_ id: Int, _ o: CGPoint, _ u: CGPoint, _ v: CGPoint, _ shade: Double) {
                let ux = u.x - o.x, uy = u.y - o.y, vx = v.x - o.x, vy = v.y - o.y
                func pt(_ a: Double, _ b: Double) -> CGPoint { CGPoint(x: o.x + ux * a / Double(n) + vx * b / Double(n), y: o.y + uy * a / Double(n) + vy * b / Double(n)) }
                for j in 0..<n {
                    for i in 0..<n {
                        var path = Path()
                        path.move(to: pt(Double(i), Double(j)))
                        path.addLine(to: pt(Double(i + 1), Double(j)))
                        path.addLine(to: pt(Double(i + 1), Double(j + 1)))
                        path.addLine(to: pt(Double(i), Double(j + 1)))
                        path.closeSubpath()
                        let c = Self.cell(id, i, j)
                        ctx.fill(path, with: .color(Color(red: min(1, c.0 * shade / 255), green: min(1, c.1 * shade / 255), blue: min(1, c.2 * shade / 255))))
                        ctx.stroke(path, with: .color(Color(red: min(1, c.0 * shade / 255), green: min(1, c.1 * shade / 255), blue: min(1, c.2 * shade / 255))), lineWidth: 0.5)
                    }
                }
            }
            face(0, T, TR, TL, 1.12)
            face(1, TL, C, BL, 0.86)
            face(2, C, TR, B, 0.64)
            // A soft highlight along the two top edges that meet at the front corner, just inside the top face: blurred and about
            // 0.3 opaque, so it reads as light on the edge and not as a line (tools/make_app_icon.py draws the same on the icon).
            let up = r * 0.012
            var edge = Path()
            edge.move(to: CGPoint(x: TL.x, y: TL.y - up)); edge.addLine(to: CGPoint(x: C.x, y: C.y - up)); edge.addLine(to: CGPoint(x: TR.x, y: TR.y - up))
            ctx.drawLayer { layer in
                layer.addFilter(.blur(radius: r * 0.012))
                layer.stroke(edge, with: .color(Color(red: 1, green: 0.933, blue: 0.84).opacity(0.33)),
                             style: StrokeStyle(lineWidth: max(0.6, r * 0.022), lineCap: .round, lineJoin: .round))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}


/// The app's motion, in one place so every screen moves the same way: a soft spring for things that change state (a ring
/// moving to the icon picked, a card changing what it offers), an ease for things that appear and fade, a short ease for
/// small toggles, and a quick spring for the press of a button.
enum Motion {
    static let spring = Animation.spring(response: 0.36, dampingFraction: 0.82)
    static let smooth = Animation.easeInOut(duration: 0.28)
    static let quick = Animation.easeOut(duration: 0.16)
    static let press = Animation.spring(response: 0.22, dampingFraction: 0.75)
}

/// The press of every card-like button: it sinks a little and dims while the finger is down, and comes back with the same
/// spring everywhere. (`.plain` shows nothing at all, so a tile did not feel pressed.)
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { PressStyle() }
}
