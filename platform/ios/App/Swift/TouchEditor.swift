import SwiftUI
import UIKit

/// Which orientations the launcher window allows. Portrait, except while the touch editor is open.
@objc(HZLauncherOrientation)
public final class LauncherOrientation: NSObject {
    @objc public static var mask: UIInterfaceOrientationMask = .portrait

    static func request(_ mask: UIInterfaceOrientationMask) {
        self.mask = mask
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        // Every window's controller is asked again (the launcher is a window of its own above the engine's in in-process
        // play), the presented editor included.
        scene?.windows.forEach { window in
            window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            window.rootViewController?.presentedViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        scene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
            NSLog("iMC orientation request failed: %@", error.localizedDescription)
        }
        UIViewController.attemptRotationToDeviceOrientation()
    }
}

/// The GUI size the game draws at on this screen: its automatic GUI scale is the largest whole number that still leaves
/// 320 x 240 units, so an iPhone 12 (2532 x 1170) is 633 x 292.5 units. The editor sizes its text and panel in these units.
enum GameGui {
    static var size: CGSize {
        // The window's size in pixels, read now (a foldable's window changes size when it folds or unfolds).
        let px = SceneGeometry.screen.scale
        let b = SceneGeometry.bounds.size
        let long = max(b.width, b.height) * px, short = max(1, min(b.width, b.height) * px)
        let scale = max(1, min((long / 320).rounded(.down), (short / 240).rounded(.down)))
        return CGSize(width: long / scale, height: short / scale)
    }
}

/// The editor's rules, ported from the game's `touch_editor_tools.rs` so a button moves and is flagged the same way:
/// it snaps to the screen's edges and middle, a grid and the other buttons, and is flagged red when it overlaps another
/// or leaves the safe area.
enum EditorMath {
    static let gridStep: CGFloat = 1.0 / 24
    static let snapRange: CGFloat = 1.0 / 60

    private static func pull(start: CGFloat, len: CGFloat, lines: [CGFloat], range: CGFloat) -> (d: CGFloat, line: CGFloat)? {
        var best: (d: CGFloat, line: CGFloat)? = nil
        for p in [start, start + len / 2, start + len] {
            for line in lines {
                let d = line - p
                if abs(d) <= range && abs(d) < (best.map { abs($0.d) } ?? CGFloat.infinity) { best = (d, line) }
            }
        }
        return best
    }

    private static func gridLines(_ len: CGFloat, _ step: CGFloat) -> [CGFloat] {
        guard step > 0 else { return [] }
        let n = max(0, Int((len / step).rounded(.down)))
        return (0...n).map { CGFloat($0) * step }
    }

    /// `rect` after snapping; a button near nothing stays where the finger put it, and it never leaves the screen.
    static func snap(_ rect: CGRect, others: [CGRect], size: CGSize, grid: Bool) -> (rect: CGRect, guideX: CGFloat?, guideY: CGFloat?) {
        let short = min(size.width, size.height)
        let range = short * snapRange
        var xs: [CGFloat] = [0, size.width / 2, size.width]
        var ys: [CGFloat] = [0, size.height / 2, size.height]
        if grid {
            xs += gridLines(size.width, short * gridStep)
            ys += gridLines(size.height, short * gridStep)
        }
        for o in others {
            xs += [o.minX, o.midX, o.maxX]
            ys += [o.minY, o.midY, o.maxY]
        }
        var out = rect
        var gx: CGFloat? = nil, gy: CGFloat? = nil
        if let p = pull(start: rect.minX, len: rect.width, lines: xs, range: range) { out.origin.x += p.d; gx = p.line }
        if let p = pull(start: rect.minY, len: rect.height, lines: ys, range: range) { out.origin.y += p.d; gy = p.line }
        out.origin.x = max(0, min(out.origin.x, size.width - out.width))
        out.origin.y = max(0, min(out.origin.y, size.height - out.height))
        return (out, gx, gy)
    }

    /// The screen less the margins the notch, the corners and the home bar take (8% sides, 4% top, 7% bottom, times the margin setting).
    static func safeArea(_ size: CGSize, margin: CGFloat) -> CGRect {
        let l = size.width * 0.08 * margin, t = size.height * 0.04 * margin, b = size.height * 0.07 * margin
        return CGRect(x: l, y: t, width: max(0, size.width - 2 * l), height: max(0, size.height - t - b))
    }

    /// The buttons that overlap another one of the list or reach outside the safe area.
    static func flagged(_ items: [(id: Int, rect: CGRect)], safe: CGRect) -> Set<Int> {
        var out = Set<Int>()
        for a in items {
            let r = a.rect
            if r.minX < safe.minX - 0.75 || r.minY < safe.minY - 0.75 || r.maxX > safe.maxX + 0.75 || r.maxY > safe.maxY + 0.75 { out.insert(a.id) }
            for b in items where b.id != a.id {
                let o = b.rect
                if r.minX < o.maxX && o.minX < r.maxX && r.minY < o.maxY && o.minY < r.maxY { out.insert(a.id) }
            }
        }
        return out
    }

    /// The size a slider fraction means, in 5% steps (`panel2::scale_at`), and the opacity (`opacity_at`).
    static func scaleAt(_ f: Double) -> Double {
        let raw = TouchSlot.minScale + min(1, max(0, f)) * (TouchSlot.maxScale - TouchSlot.minScale)
        return min(TouchSlot.maxScale, max(TouchSlot.minScale, (raw * 20).rounded() / 20))
    }
    static func opacityAt(_ f: Double) -> Double {
        let raw = TouchSlot.minOpacity + min(1, max(0, f)) * (1 - TouchSlot.minOpacity)
        return min(1, max(TouchSlot.minOpacity, (raw * 20).rounded() / 20))
    }
}

/// The layout being edited: the game's buttons, each a nudge from where the game puts it. Saved at once, in the file the game reads.
@MainActor
final class TouchEditorModel: ObservableObject {
    @Published var slots: [TouchSlot]
    @Published var selected: Int = 0
    @Published var marginIndex: Int
    @Published var snapGrid = true
    @Published var panelOpen = true
    /// The lines a snap landed on while a button is held.
    @Published var guideX: CGFloat? = nil
    @Published var guideY: CGFloat? = nil

    /// The buttons on the canvas: the ten that are always there, then the extras that are on.
    @Published var pads: [TouchPad] = []
    private let original: String?
    private var dragStart: (rect: CGRect, base: CGRect)? = nil

    static let margins: [CGFloat] = [0, 0.5, 1, 1.5]

    init() {
        original = DiagFiles.text(TouchLayoutFile.path)
        slots = TouchLayoutFile.load()
        let store = ImcStore()
        marginIndex = store.int("safeMargin")
        pads = Self.currentPads()
    }

    private static func currentPads() -> [TouchPad] {
        TouchPad.all + TouchPad.extras(from: DiagFiles.text(DiagFiles.path("home", TouchPad.extrasFileName)))
    }

    /// Reads the files again (the game may have changed them since).
    func reload() {
        slots = TouchLayoutFile.load()
        pads = Self.currentPads()
    }

    var margin: CGFloat { Self.margins[min(max(marginIndex, 0), Self.margins.count - 1)] }
    var customised: Int {
        let factory = TouchLayoutFile.factory
        return pads.filter { slots[$0.id] != factory[$0.id] }.count
    }
    func isMoved(_ id: Int) -> Bool { slots[id] != TouchLayoutFile.factory[id] }

    func base(_ pad: TouchPad, in size: CGSize) -> CGRect { pad.base(in: size, margin: margin) }
    func rect(_ pad: TouchPad, in size: CGSize) -> CGRect { slots[pad.id].place(base(pad, in: size), in: size) }

    /// The buttons that overlap another or leave the safe area. The play buttons are checked against each other; Back (a menu
    /// button, never on screen with them) against the safe area alone.
    func flagged(in size: CGSize) -> Set<Int> {
        let safe = EditorMath.safeArea(size, margin: margin)
        let play = pads.filter { $0.id != 9 && slots[$0.id].shown }.map { (id: $0.id, rect: rect($0, in: size)) }
        var out = EditorMath.flagged(play, safe: safe)
        if let back = pads.first(where: { $0.id == 9 }), slots[9].shown {
            out.formUnion(EditorMath.flagged([(id: 9, rect: rect(back, in: size))], safe: safe))
        }
        return out
    }

    func drag(_ pad: TouchPad, translation: CGSize, in size: CGSize) {
        let base = self.base(pad, in: size)
        if dragStart == nil { dragStart = (rect(pad, in: size), base) }
        guard let start = dragStart else { return }
        selected = pad.id
        // The target is where the finger took the button, kept fully on the screen, then pulled to what it is near.
        var target = start.rect.offsetBy(dx: translation.width, dy: translation.height)
        target.origin.x = max(0, min(target.origin.x, size.width - target.width))
        target.origin.y = max(0, min(target.origin.y, size.height - target.height))
        let others = pads.filter { $0.id != pad.id && slots[$0.id].shown }.map { rect($0, in: size) }
        let snapped = EditorMath.snap(target, others: others, size: size, grid: snapGrid)
        guideX = snapped.guideX
        guideY = snapped.guideY
        var s = slots[pad.id].moved(base: base, to: snapped.rect, in: size)
        s.shown = slots[pad.id].shown
        slots[pad.id] = s
    }

    func endDrag() {
        dragStart = nil
        guideX = nil
        guideY = nil
        save()
    }

    func update(_ id: Int, _ change: (inout TouchSlot) -> Void) {
        var s = slots[id]
        change(&s)
        slots[id] = s.clamped()
    }

    func reset(_ id: Int) { slots[id] = TouchLayoutFile.factory[id]; save() }
    func resetAll() { slots = TouchLayoutFile.factory; selected = 0; save() }

    /// Throws away this session's changes: the file as it was when the editor opened.
    func cancel() {
        if let original {
            slots = TouchLayoutFile.parse(original)
            try? original.write(toFile: TouchLayoutFile.path, atomically: true, encoding: .utf8)
        } else {
            slots = TouchLayoutFile.factory
            try? FileManager.default.removeItem(atPath: TouchLayoutFile.path)
        }
    }

    func save() { TouchLayoutFile.write(slots) }
}

/// A mock of the game screen at the phone's own proportions, drawn the way the game's own editor draws it: flat, translucent
/// buttons with a one-unit frame (white, yellow for the picked one, red for one that overlaps or leaves the safe area), the
/// safe area's outline, and the lines a snap landed on. Sizes are in the game's GUI units, so it reads like the real thing.
struct TouchCanvas: View {
    @ObservedObject var model: TouchEditorModel
    var interactive = true

    private static let picked = Color(red: 1, green: 1, blue: 0.333)
    private static let problem = Color(red: 1, green: 0.25, blue: 0.25)

    var body: some View {
        GeometryReader { g in
            let size = g.size
            let u = size.height / GameGui.size.height
            let flagged: Set<Int> = interactive ? model.flagged(in: size) : []
            ZStack(alignment: .topLeading) {
                scene(size, u)
                if interactive {
                    // The game tints the stage while the editor is open, and outlines the safe area.
                    Color.black.opacity(0.25).allowsHitTesting(false)
                    let safe = EditorMath.safeArea(size, margin: model.margin)
                    Rectangle().stroke(Color.white.opacity(0.25), lineWidth: max(1, u))
                        .frame(width: safe.width, height: safe.height)
                        .position(x: safe.midX, y: safe.midY)
                        .allowsHitTesting(false)
                }
                ForEach(model.pads) { pad in padView(pad, size, u, flagged.contains(pad.id)) }
                if interactive {
                    if let x = model.guideX {
                        Rectangle().fill(Color(red: 0.33, green: 1, blue: 1).opacity(0.75))
                            .frame(width: max(1, u), height: size.height)
                            .position(x: x, y: size.height / 2).allowsHitTesting(false)
                    }
                    if let y = model.guideY {
                        Rectangle().fill(Color(red: 0.33, green: 1, blue: 1).opacity(0.75))
                            .frame(width: size.width, height: max(1, u))
                            .position(x: size.width / 2, y: y).allowsHitTesting(false)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: interactive ? 0 : 18, style: .continuous))
        }
    }

    /// Sky, a row of blocks, the crosshair and the hotbar, where the game draws them (the hotbar sits on the top edge between the slot buttons).
    private func scene(_ size: CGSize, _ u: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.45, green: 0.62, blue: 0.95), Color(red: 0.74, green: 0.84, blue: 0.97)], startPoint: .top, endPoint: .bottom)
            Canvas { ctx, s in
                let cell = s.height * 0.12
                let top = s.height * 0.72
                for c in 0..<Int(s.width / cell) + 1 {
                    let h = CGFloat(abs((c &* 2654435761) % 3))
                    let y = top + h * cell * 0.5
                    ctx.fill(Path(CGRect(x: CGFloat(c) * cell, y: y, width: cell, height: s.height - y)),
                             with: .color(c % 2 == 0 ? Color(red: 0.33, green: 0.55, blue: 0.22) : Color(red: 0.42, green: 0.31, blue: 0.2)))
                }
            }
            Rectangle().fill(Color.white).frame(width: 9 * u, height: max(1, u)).position(x: size.width / 2, y: size.height / 2)
            Rectangle().fill(Color.white).frame(width: max(1, u), height: 9 * u).position(x: size.width / 2, y: size.height / 2)
            HStack(spacing: 0) {
                ForEach(0..<9, id: \.self) { i in
                    Rectangle().fill(Color.black.opacity(0.45))
                        .overlay(Rectangle().stroke(i == 0 ? Color.white : Color(white: 0.55), lineWidth: i == 0 ? 2 * u : max(1, u)))
                        .frame(width: 20 * u, height: 22 * u)
                }
            }
            .position(x: size.width / 2, y: size.height * 0.105)
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    @ViewBuilder private func padView(_ pad: TouchPad, _ size: CGSize, _ u: CGFloat, _ isFlagged: Bool) -> some View {
        let slot = model.slots[pad.id]
        let r = model.rect(pad, in: size)
        // A hidden button is drawn faintly, so it can still be found (as the game's editor does).
        let alpha = slot.shown ? slot.opacity : 0.25
        let frame: Color = !interactive ? Color.clear : (isFlagged ? Self.problem : (model.selected == pad.id ? Self.picked : Color.white.opacity(0.376)))
        let content = ZStack {
            Rectangle().fill(Color.black.opacity(0.314 * alpha))
            Text(pad.label)
                .font(.system(size: max(6, 8.5 * u), weight: .bold, design: .monospaced))
                .foregroundStyle(Color.white.opacity(alpha))
                .shadow(color: Color.black.opacity(0.5 * alpha), radius: 0, x: u, y: u)
                .lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(width: r.width, height: r.height)
        .border(frame, width: max(1, u))
        .contentShape(Rectangle())
        .position(x: r.midX, y: r.midY)
        if interactive {
            content
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { v in model.drag(pad, translation: v.translation, in: size) }
                        .onEnded { _ in model.endDrag() }
                )
                .accessibilityLabel(pad.title)
        } else {
            content
        }
    }
}

/// The side panel of the game's editor: a strip down the screen's edge with a fold tab, and when open the picked button's
/// Size and Fade sliders, Hide, Grid, Reset, Reset all, Cancel and Done. Laid out in GUI units like `panel2` in the game.
struct EditorPanel: View {
    @ObservedObject var model: TouchEditorModel
    let u: CGFloat
    let done: () -> Void
    let cancel: () -> Void
    let askReset: () -> Void

    static let openW: CGFloat = 150, tabW: CGFloat = 26, rowH: CGFloat = 20, gap: CGFloat = 3
    private static let yellow = Color(red: 1, green: 1, blue: 0.333)

    private func label(_ s: String, _ color: Color = .white) -> some View {
        Text(s)
            .font(.system(size: max(6, 8.5 * u), weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .shadow(color: Color.black.opacity(0.6), radius: 0, x: u, y: u)
            .lineLimit(1).minimumScaleFactor(0.5)
    }

    /// A button in the game's flat grey, `w` x `h` units.
    private func button(_ title: String, w: CGFloat, h: CGFloat = EditorPanel.rowH, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label(title, enabled ? Color.white : Color(white: 0.6))
                .frame(width: w * u, height: h * u)
                .background(Color(white: 0.30))
                .overlay(Rectangle().stroke(Color(white: 0.62).opacity(0.5), lineWidth: max(1, u)).padding(max(1, u)))
                .border(Color.black, width: max(1, u))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    /// A slider track: dark, a green fill up to the handle, and the caption over it (the game's own colours).
    private func slider(_ title: String, fraction: Double, apply: @escaping (Double) -> Void) -> some View {
        let w = (Self.openW - Self.tabW - 2 * Self.gap) * u
        let f = CGFloat(min(1, max(0, fraction)))
        return ZStack(alignment: .leading) {
            Rectangle().fill(Color(red: 0.19, green: 0.19, blue: 0.19))
            Rectangle().fill(Color(red: 0.29, green: 0.48, blue: 0.29)).frame(width: w * f)
            Rectangle().fill(Color.white).frame(width: 4 * u).offset(x: (w - 4 * u) * f)
            label(title).frame(width: w)
        }
        .frame(width: w, height: Self.rowH * u)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in apply(Double(min(1, max(0, v.location.x / w)))) }
                .onEnded { _ in model.save() }
        )
    }

    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    var body: some View {
        let open = model.panelOpen
        let id = model.selected
        let slot = model.slots[id]
        let name = model.pads.first(where: { $0.id == id })?.title ?? ""
        let inner = Self.openW - Self.tabW - 2 * Self.gap
        let half = (inner - Self.gap) / 2
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                button(open ? ">" : "<", w: Self.tabW, h: 40) { model.panelOpen.toggle() }
                Spacer(minLength: 0)
            }
            .frame(width: Self.tabW * u)
            if open {
                VStack(alignment: .leading, spacing: Self.gap * u) {
                    VStack(alignment: .leading, spacing: 2 * u) {
                        label("Touch controls")
                        label(name + (slot.shown ? "" : "  hidden"), Self.yellow)
                    }
                    .frame(height: 15 * u, alignment: .topLeading)
                    slider("Size " + percent(slot.scale), fraction: (slot.scale - TouchSlot.minScale) / (TouchSlot.maxScale - TouchSlot.minScale)) { f in
                        model.update(id) { $0.scale = EditorMath.scaleAt(f) }
                    }
                    slider("Fade " + percent(slot.opacity), fraction: (slot.opacity - TouchSlot.minOpacity) / (1 - TouchSlot.minOpacity)) { f in
                        model.update(id) { $0.opacity = EditorMath.opacityAt(f) }
                    }
                    HStack(spacing: Self.gap * u) {
                        button(slot.shown ? "Hide" : "Show", w: half) { model.update(id) { $0.shown.toggle() }; model.save() }
                        button("Grid " + (model.snapGrid ? "on" : "off"), w: half) { model.snapGrid.toggle() }
                    }
                    HStack(spacing: Self.gap * u) {
                        button("Reset", w: half, enabled: model.isMoved(id)) { model.reset(id) }
                        button("Reset all", w: half, enabled: model.customised > 0) { askReset() }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: Self.gap * u) {
                        button("Cancel", w: half) { cancel() }
                        button("Done", w: half) { done() }
                    }
                }
                .padding(.top, Self.gap * u)
                .padding(.bottom, Self.gap * u)
                .frame(width: (inner + Self.gap) * u, alignment: .leading)
            }
        }
        .frame(width: (open ? Self.openW : Self.tabW) * u)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.black.opacity(0.75))
    }
}

/// The full-screen editor. Landscape, like the game: drag a button to move it (it snaps and is flagged as in the game),
/// pick one to resize or hide it in the side panel.
struct TouchEditorScreen: View {
    @StateObject private var model = TouchEditorModel()
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { outer in
                // The editor is asked to turn the scene to landscape (`LauncherOrientation`). If the scene is still, or stays,
                // portrait (the system refused the turn, or it has not happened yet), the editor is drawn turned a quarter
                // inside it instead, so it is always the shape of the game's screen. Touches follow the turn.
                let turned = outer.size.height > outer.size.width
                let size = turned ? CGSize(width: outer.size.height, height: outer.size.width) : outer.size
                editor(in: size)
                    .frame(width: size.width, height: size.height)
                    .rotationEffect(.degrees(turned ? 90 : 0))
                    .position(x: outer.size.width / 2, y: outer.size.height / 2)
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear { LauncherOrientation.request(.landscape) }
        .onDisappear { model.save(); LauncherOrientation.request(.portrait) }
        .alert("Reset every button?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { model.resetAll() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("All buttons go back to the standard layout.") }
    }

    /// The canvas, as large as fits in `size`, in the shape of the game's screen, with the side panel on its right.
    private func editor(in size: CGSize) -> some View {
        let aspect = TouchEditorScreen.deviceAspect
        let w = min(size.width, size.height * aspect)
        let fit = CGSize(width: w, height: w / aspect)
        let u = fit.height / GameGui.size.height
        return TouchCanvas(model: model)
            .frame(width: fit.width, height: fit.height)
            .overlay(alignment: .trailing) {
                EditorPanel(model: model, u: u,
                            done: { model.save(); dismiss() },
                            cancel: { model.cancel(); dismiss() },
                            askReset: { confirmReset = true })
            }
            .position(x: size.width / 2, y: size.height / 2)
    }

    /// The device's own landscape proportions, so the canvas is the shape of the game screen.
    static var deviceAspect: CGFloat {
        SceneGeometry.aspect      // read now, not at launch: a foldable's window changes shape when it folds
    }
}
