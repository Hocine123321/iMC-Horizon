import SwiftUI
import UIKit

// MARK: - horizon-imc.txt (the game's own settings, edited here too)

/// The settings the game keeps in `home/horizon-imc.txt` (horizon-client-input/src/imc_settings.rs). The launcher
/// writes the same file in the same format; the game clamps every value when it reads it, so a bad line can never
/// give it a stick that cannot move. The game must not be running while the launcher changes it. That holds for the
/// normal relaunch, and not for in-process Play, where both exist at once (docs/CODE_MAP.md, section 5).
enum ImcSchema {
    enum Kind { case flag, steps(Int) }
    struct Entry { let key: String; let kind: Kind; let fallback: Int }

    /// In the order the game writes them.
    static let entries: [Entry] = [
        Entry(key: "touchControls", kind: .flag, fallback: 1),
        Entry(key: "lookSpeed", kind: .steps(5), fallback: 2),
        Entry(key: "stickSize", kind: .steps(4), fallback: 1),
        Entry(key: "moveZone", kind: .steps(4), fallback: 1),
        Entry(key: "holdTime", kind: .steps(4), fallback: 1),
        Entry(key: "doubleTapJump", kind: .flag, fallback: 0),
        Entry(key: "safeMargin", kind: .steps(4), fallback: 2),
        Entry(key: "autoSprint", kind: .flag, fallback: 0),
        Entry(key: "greyUnused", kind: .flag, fallback: 0),
        Entry(key: "menuTouch", kind: .steps(5), fallback: 1),
        Entry(key: "buttonShiftX", kind: .steps(5), fallback: 2),
        Entry(key: "buttonShiftY", kind: .steps(5), fallback: 2),
        Entry(key: "shiftX", kind: .steps(5), fallback: 2),
        Entry(key: "shiftY", kind: .steps(5), fallback: 2),
        Entry(key: "autoPerformance", kind: .flag, fallback: 1),
        Entry(key: "autoSensitivity", kind: .steps(3), fallback: 1),
        Entry(key: "autoMinDistance", kind: .steps(6), fallback: 2),
        Entry(key: "autoFarTerrain", kind: .flag, fallback: 1),
        Entry(key: "autoRenderDistance", kind: .flag, fallback: 1),
        Entry(key: "autoResolution", kind: .flag, fallback: 0),
        Entry(key: "cursorInventory", kind: .flag, fallback: 0),
        Entry(key: "cursorSpeed", kind: .steps(5), fallback: 2),
        // Written by the game after cursorSpeed (imc_settings.rs, serialize). The launcher has no row for them, but it
        // rewrites the whole file, so it must know them or saving here would put them back to their defaults.
        Entry(key: "cursorHold", kind: .steps(4), fallback: 1),
        Entry(key: "cursorDragGrab", kind: .flag, fallback: 0),
        Entry(key: "worldControls", kind: .flag, fallback: 0),
        Entry(key: "airHold", kind: .flag, fallback: 0),
        Entry(key: "airHoldDelay", kind: .steps(4), fallback: 1),
    ]

    static func entry(_ key: String) -> Entry? { entries.first { $0.key == key } }
}

enum ImcFile {
    static var path: String { DiagFiles.path("home", "horizon-imc.txt") }

    /// Lines the game will ignore (it keeps the default for that setting).
    static func problems(in text: String) -> [String] {
        var bad: [String] = []
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            guard let colon = line.firstIndex(of: ":") else { bad.append("\"\(line.prefix(30))\" has no colon"); continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard let e = ImcSchema.entry(key) else { continue }   // an unknown key is simply not used
            switch e.kind {
            case .flag: if value != "true" && value != "false" { bad.append("\(key): \(value.prefix(12))") }
            case .steps(let n): if let v = Int(value), v >= 0, v < n {} else { bad.append("\(key): \(value.prefix(12))") }
            }
        }
        return bad
    }
}

/// Reads and writes the file; every change is saved at once.
final class ImcStore: ObservableObject {
    @Published private(set) var values: [String: Int] = [:]

    init() { load() }

    func load() {
        var v: [String: Int] = [:]
        for e in ImcSchema.entries { v[e.key] = e.fallback }
        if let text = DiagFiles.text(ImcFile.path) {
            for raw in text.components(separatedBy: "\n") {
                guard let colon = raw.firstIndex(of: ":") else { continue }
                let key = raw[..<colon].trimmingCharacters(in: .whitespaces)
                let value = raw[raw.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                guard let e = ImcSchema.entry(key) else { continue }
                switch e.kind {
                case .flag: if value == "true" { v[key] = 1 } else if value == "false" { v[key] = 0 }
                case .steps(let n): if let i = Int(value), i >= 0, i < n { v[key] = i }
                }
            }
        }
        values = v
    }

    func int(_ key: String) -> Int { values[key] ?? ImcSchema.entry(key)?.fallback ?? 0 }
    func bool(_ key: String) -> Bool { int(key) != 0 }

    func set(_ key: String, _ value: Int) {
        guard values[key] != value else { return }
        values[key] = value
        save()
    }

    func set(_ key: String, _ value: Bool) { set(key, value ? 1 : 0) }

    func binding(_ key: String) -> Binding<Bool> { Binding(get: { self.bool(key) }, set: { self.set(key, $0) }) }
    func stepBinding(_ key: String) -> Binding<Int> { Binding(get: { self.int(key) }, set: { self.set(key, $0) }) }

    var isDefault: Bool { ImcSchema.entries.allSatisfy { int($0.key) == $0.fallback } }

    func reset() {
        for e in ImcSchema.entries { values[e.key] = e.fallback }
        try? FileManager.default.removeItem(atPath: ImcFile.path)
    }

    private func save() {
        var s = ""
        for e in ImcSchema.entries {
            let v = int(e.key)
            switch e.kind {
            case .flag: s += "\(e.key):\(v != 0)\n"
            case .steps: s += "\(e.key):\(v)\n"
            }
        }
        try? FileManager.default.createDirectory(atPath: DiagFiles.home, withIntermediateDirectories: true)
        try? s.write(toFile: ImcFile.path, atomically: true, encoding: .utf8)
    }
}

// MARK: - horizon-touch-layout.txt

struct TouchSlot: Equatable {
    var dx: Double = 0, dy: Double = 0, scale: Double = 1, opacity: Double = 1, shown = true

    static let maxMove = 1.0, minScale = 0.5, maxScale = 2.0, minOpacity = 0.15

    var isDefault: Bool { dx == 0 && dy == 0 && scale == 1 && opacity == 1 && shown }

    func clamped() -> TouchSlot {
        func fix(_ v: Double, _ lo: Double, _ hi: Double, _ fallback: Double) -> Double { v.isFinite ? min(hi, max(lo, v)) : fallback }
        return TouchSlot(dx: fix(dx, -Self.maxMove, Self.maxMove, 0), dy: fix(dy, -Self.maxMove, Self.maxMove, 0),
                         scale: fix(scale, Self.minScale, Self.maxScale, 1), opacity: fix(opacity, Self.minOpacity, 1, 1), shown: shown)
    }

    /// The rectangle `base` becomes in this arrangement on a screen of `size`, kept fully on the screen. The size changes
    /// around the centre (touch_layout.rs: Slot::place).
    func place(_ base: CGRect, in size: CGSize) -> CGRect {
        let s = clamped()
        if s.dx == 0 && s.dy == 0 && s.scale == 1 { return base }
        let nw = base.width * s.scale, nh = base.height * s.scale
        let cx = base.midX + s.dx * size.width, cy = base.midY + s.dy * size.height
        let nx = max(0, min(cx - nw / 2, size.width - nw)), ny = max(0, min(cy - nh / 2, size.height - nh))
        return CGRect(x: nx, y: ny, width: nw, height: nh)
    }

    /// The nudge that moves a button from where `base` is to `target` (Slot::moved_to), keeping this slot's size and opacity.
    func moved(base: CGRect, to target: CGRect, in size: CGSize) -> TouchSlot {
        var s = clamped()
        s.dx = size.width > 0 ? Double((target.midX - base.midX) / size.width) : 0
        s.dy = size.height > 0 ? Double((target.midY - base.midY) / size.height) : 0
        return s.clamped()
    }
}

struct TouchPad: Identifiable {
    enum Anchor { case topLeft(CGFloat, CGFloat, CGFloat, CGFloat), topRight(CGFloat, CGFloat, CGFloat, CGFloat), bottomRight(CGFloat, CGFloat, CGFloat, CGFloat), back, menu(CGFloat) }
    let id: Int          // the button's place in the layout file (touch_layout::NAMES)
    let name: String
    let label: String
    let title: String
    let anchor: Anchor

    /// Where the layout puts the button before the player's arrangement (touch.rs: Pad::rect, back::rect).
    func base(in size: CGSize, margin: CGFloat) -> CGRect {
        let w = size.width, h = size.height
        let side = 0.08 * margin, top = 0.04 * margin, bottom = 0.07 * margin
        let left = w * side, right = w * (1 - side), topY = h * top, bottomY = h * (1 - bottom)
        switch anchor {
        case .topLeft(let dx, let dy, let bw, let bh): return CGRect(x: left + dx * w, y: topY + dy * h, width: bw * w, height: bh * h)
        case .topRight(let dx, let dy, let bw, let bh): return CGRect(x: right - dx * w - bw * w, y: topY + dy * h, width: bw * w, height: bh * h)
        case .bottomRight(let dx, let dy, let bw, let bh): return CGRect(x: right - dx * w - bw * w, y: bottomY - dy * h - bh * h, width: bw * w, height: bh * h)
        case .back: return CGRect(x: w * 0.02, y: h * 0.04, width: w * 0.11, height: h * 0.13)
        // The menu screens' buttons (touch_cursor.rs: switch::rect, shift::rect). The margin setting does not move them.
        case .menu(let insetY): return CGRect(x: w * 0.02, y: h * insetY, width: w * 0.11, height: h * 0.11)
        }
    }

    /// The extra buttons' saved names and labels, in touch_extras::Extra::ALL's order.
    private static let extraKinds: [(name: String, label: String, title: String)] = [
        ("chat", "Chat", "Chat"), ("debug", "F3", "Debug screen"), ("shot", "F2", "Screenshot"),
        ("view", "View", "Change view"), ("key1", "Key 1", "Key 1"), ("key2", "Key 2", "Key 2"),
    ]

    /// The extra buttons that are on, read from the game's file (the factory set without one). They stand in a column under
    /// Pause in the order of the ones that are on (touch.rs: PadKind::base).
    static func extras(from text: String?) -> [TouchPad] {
        var on = Set<String>(), keyed = Set<String>()
        for line in (text ?? factoryExtrasText).components(separatedBy: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if name.hasSuffix(".key") { if !value.isEmpty { keyed.insert(String(name.dropLast(4))) } }
            else if value == "on" { on.insert(name) } else { on.remove(name) }
        }
        var pads: [TouchPad] = []
        for (i, kind) in extraKinds.enumerated() where on.contains(kind.name) && (!kind.name.hasPrefix("key") || keyed.contains(kind.name)) {
            pads.append(TouchPad(id: 10 + i, name: kind.name, label: kind.label, title: kind.title,
                                 anchor: .topLeft(0.0, 0.15 + 0.115 * CGFloat(pads.count), 0.07, 0.10)))
        }
        return pads
    }

    static let extrasFileName = "horizon-imc-buttons.txt"
    /// touch_extras.rs: FACTORY. Chat is on from the start.
    static let factoryExtrasText = "chat:on\ndebug:on\nshot:on\nview:on\nkey1.key:key.keyboard.v\n"

    static let all: [TouchPad] = [
        TouchPad(id: 0, name: "jump", label: "Jump", title: "Jump", anchor: .bottomRight(0.0, 0.02, 0.09, 0.20)),
        TouchPad(id: 1, name: "sneak", label: "Sneak", title: "Sneak", anchor: .bottomRight(0.10, 0.02, 0.08, 0.17)),
        TouchPad(id: 2, name: "run", label: "Run", title: "Run", anchor: .bottomRight(0.10, 0.21, 0.08, 0.17)),
        TouchPad(id: 3, name: "use", label: "Use", title: "Use", anchor: .bottomRight(0.0, 0.24, 0.09, 0.18)),
        TouchPad(id: 4, name: "pause", label: "Pause", title: "Pause", anchor: .topLeft(0.0, 0.0, 0.07, 0.13)),
        TouchPad(id: 5, name: "prev", label: "<", title: "Previous slot", anchor: .topLeft(0.22, 0.0, 0.06, 0.13)),
        TouchPad(id: 6, name: "next", label: ">", title: "Next slot", anchor: .topRight(0.22, 0.0, 0.06, 0.13)),
        TouchPad(id: 7, name: "drop", label: "Drop", title: "Drop", anchor: .topRight(0.10, 0.0, 0.08, 0.13)),
        TouchPad(id: 8, name: "inv", label: "Inv", title: "Inventory", anchor: .topRight(0.0, 0.0, 0.09, 0.13)),
        TouchPad(id: 9, name: "back", label: "Back", title: "Back (in menus)", anchor: .back),
    ]

    /// The Cursor and Shift buttons of menus and inventories, arranged by the editor like the others.
    static let menu: [TouchPad] = [
        TouchPad(id: 16, name: "cursor", label: "Cursor", title: "Cursor (in menus)", anchor: .menu(0.19)),
        TouchPad(id: 17, name: "shift", label: "Shift", title: "Shift (in inventories)", anchor: .menu(0.31)),
    ]
    var isMenu: Bool { id == 16 || id == 17 }
}

enum TouchLayoutFile {
    static let fileName = "horizon-touch-layout.txt"
    static var path: String { DiagFiles.path("home", fileName) }
    /// The buttons by their saved name (touch_layout::NAMES). The ones after "back" are the game's extra and menu buttons.
    static let names = ["jump", "sneak", "run", "use", "pause", "prev", "next", "drop", "inv", "back", "chat", "debug", "shot", "view", "key1", "key2", "cursor", "shift"]

    /// The layout a player starts with, the same lines as touch_layout.rs: FACTORY (touch_factory_check.py).
    static let factoryText = """
    jump:-0.0044,0.0292,1.058,1.000,true
    sneak:0.0018,0.1007,0.800,1.000,true
    run:0.0558,-0.3417,1.000,1.000,false
    use:-0.0044,-0.0167,1.000,1.000,true
    pause:-0.0207,-0.0276,1.092,1.000,true
    prev:-0.0248,0.7180,0.800,0.500,true
    next:0.0198,0.7180,0.800,0.500,true
    drop:0.1149,-0.0324,1.000,1.000,true
    inv:-0.1755,0.8400,0.750,1.000,true
    back:0.0361,0.1084,1.000,1.000,true
    chat:-0.0250,0.0017,1.000,1.000,true
    debug:0.1319,-0.2974,1.000,1.000,true
    shot:0.0557,-0.4124,1.000,1.000,true
    view:0.2080,-0.5274,1.000,1.000,true
    key1:0.5980,-0.5274,1.000,1.000,true
    cursor:-0.0200,0.7000,1.000,1.000,true
    shift:0.0361,-0.1283,1.000,1.000,true
    """
    static var factory: [TouchSlot] { parse(factoryText) }

    /// The layout in force: the file's, or the factory one when there is no file. An empty file is the untouched layout.
    static func load() -> [TouchSlot] { parse(DiagFiles.text(path) ?? factoryText) }

    /// Writes `slots`; the factory layout is kept as no file, so it follows the app's.
    static func write(_ slots: [TouchSlot]) {
        if slots == factory {
            try? FileManager.default.removeItem(atPath: path)
            return
        }
        try? FileManager.default.createDirectory(atPath: DiagFiles.home, withIntermediateDirectories: true)
        try? serialize(slots).write(toFile: path, atomically: true, encoding: .utf8)
    }

    private static func parseLine(_ line: String) -> (Int, TouchSlot)? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let name = line[..<colon].trimmingCharacters(in: .whitespaces)
        guard let index = names.firstIndex(of: name) else { return nil }
        let parts = line[line.index(after: colon)...].split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 5, let dx = Double(parts[0]), let dy = Double(parts[1]), let sc = Double(parts[2]), let op = Double(parts[3]),
              parts[4] == "true" || parts[4] == "false" else { return nil }
        return (index, TouchSlot(dx: dx, dy: dy, scale: sc, opacity: op, shown: parts[4] == "true").clamped())
    }

    /// How many buttons the file customises, and how many of its lines the game cannot read.
    static func validate(_ text: String) -> (custom: Int, bad: Int) {
        var custom = 0, bad = 0
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            guard let colon = line.firstIndex(of: ":"), names.contains(line[..<colon].trimmingCharacters(in: .whitespaces)) else { continue }
            if let (_, s) = parseLine(line) { if !s.isDefault { custom += 1 } } else { bad += 1 }
        }
        return (custom, bad)
    }

    static func parse(_ text: String) -> [TouchSlot] {
        var slots = Array(repeating: TouchSlot(), count: names.count)
        for line in text.components(separatedBy: "\n") { if let (i, s) = parseLine(line) { slots[i] = s } }
        return slots
    }

    /// Only the buttons that differ from the untouched layout, as the game writes them.
    static func serialize(_ slots: [TouchSlot]) -> String {
        var out = ""
        for (i, name) in names.enumerated() where i < slots.count {
            let s = slots[i].clamped()
            if s.isDefault { continue }
            out += "\(name):" + String(format: "%.4f,%.4f,%.3f,%.3f,", s.dx, s.dy, s.scale, s.opacity) + "\(s.shown)\n"
        }
        return out
    }
}

// MARK: - horizon-touch-presets.txt

/// The named layouts, ported from `touch_editor_tools.rs` so the launcher and the game list and save the same ones.
enum TouchPresets {
    static var path: String { DiagFiles.path("home", "horizon-touch-presets.txt") }
    static let builtIn = ["Default", "Horizon", "Left-handed", "Compact", "Bedrock", "Big thumbs"]
    static let maxSaved = 6

    /// The built-in layout `name` (touch_editor_tools.rs: built_in).
    static func builtInLayout(_ name: String) -> [TouchSlot]? {
        var l = Array(repeating: TouchSlot(), count: TouchLayoutFile.names.count)
        switch name {
        case "Default": return TouchLayoutFile.factory
        case "Horizon": break
        case "Left-handed":
            for i in 0..<4 { l[i] = TouchSlot(dx: -0.80) }
        case "Compact":
            l = l.map { _ in TouchSlot(scale: 0.8, opacity: 0.7) }
        case "Bedrock":
            l[0] = TouchSlot(scale: 1.25)
            l[1] = TouchSlot(dx: -0.03, dy: 0.02)
            l[2] = TouchSlot(dx: -0.78, dy: -0.05, opacity: 0.85)
            l[3] = TouchSlot(shown: false)
        case "Big thumbs":
            for (i, dx, dy) in [(0, 0.0, -0.01), (1, -0.035, 0.0), (2, -0.035, -0.04), (3, 0.0, -0.06)] {
                l[i] = TouchSlot(dx: dx, dy: dy, scale: 1.3)
            }
            for i in 4..<9 { l[i] = TouchSlot(scale: 0.9, opacity: 0.85) }
        default: return nil
        }
        return l
    }

    /// The player's saved layouts, in the file's order: a `[name]` line, then that layout's lines.
    static func saved() -> [(name: String, slots: [TouchSlot])] {
        var sections: [(name: String, body: String)] = []
        for line in (DiagFiles.text(path) ?? "").components(separatedBy: "\n") {
            if line.hasPrefix("["), line.hasSuffix("]") { sections.append((String(line.dropFirst().dropLast()), "")) }
            else if !sections.isEmpty { sections[sections.count - 1].body += line + "\n" }
        }
        var out: [(name: String, slots: [TouchSlot])] = []
        for s in sections where !builtIn.contains(s.name) && !out.contains(where: { $0.name == s.name }) && out.count < maxSaved {
            out.append((s.name, TouchLayoutFile.parse(s.body)))
        }
        return out
    }

    static func write(_ layouts: [(name: String, slots: [TouchSlot])]) {
        if layouts.isEmpty {
            try? FileManager.default.removeItem(atPath: path)
            return
        }
        let text = layouts.map { "[\($0.name)]\n" + TouchLayoutFile.serialize($0.slots) }.joined()
        try? FileManager.default.createDirectory(atPath: DiagFiles.home, withIntermediateDirectories: true)
        try? text.write(toFile: path, atomically: true, encoding: .utf8)
    }
}

// MARK: - horizon-controller.txt

/// The game's controller settings (Options > Controls > Controller Settings in the game), edited from the launcher: the lines
/// `key:value` of `home/horizon-controller.txt`, the file the game reads. Only the keys here are changed; every other line (the
/// button bindings, the radial menu's pages, a newer game's settings) is kept as it is.
@MainActor
final class PadStore: ObservableObject {
    static let fileName = "horizon-controller.txt"
    static var path: String { DiagFiles.path("home", fileName) }

    @Published private var lines: [String] = []

    /// The glyph styles in the file's own words, in the order the picker shows them.
    static let glyphs = ["auto", "xbox", "playstation", "nintendo"]
    /// What each Look speed step means (the game's own range is 0..1, 0.5 is its default speed).
    static let lookSteps: [Double] = [0.15, 0.3, 0.5, 0.7, 0.9]

    func load() {
        lines = (DiagFiles.text(Self.path) ?? "").components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    private func value(_ key: String) -> String? {
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            if line[..<colon].trimmingCharacters(in: .whitespaces) == key { return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    private func set(_ key: String, _ text: String) {
        var replaced = false
        lines = lines.map { line in
            guard !replaced, let colon = line.firstIndex(of: ":"), line[..<colon].trimmingCharacters(in: .whitespaces) == key else { return line }
            replaced = true
            return "\(key):\(text)"
        }
        if !replaced { lines.append("\(key):\(text)") }
        try? FileManager.default.createDirectory(atPath: DiagFiles.home, withIntermediateDirectories: true)
        try? (lines.joined(separator: "\n") + "\n").write(toFile: Self.path, atomically: true, encoding: .utf8)
    }

    func flag(_ key: String, default fallback: Bool) -> Binding<Bool> {
        Binding(get: {
            switch self.value(key) { case "true": return true; case "false": return false; default: return fallback }
        }, set: { self.set(key, $0 ? "true" : "false") })
    }

    /// A choice from `choices` (the file's words) as the index of the picker.
    func choice(_ key: String, _ choices: [String], default fallback: Int) -> Binding<Int> {
        Binding(get: { self.value(key).flatMap { choices.firstIndex(of: $0) } ?? fallback },
                set: { self.set(key, choices[min(max($0, 0), choices.count - 1)]) })
    }

    /// A number the picker steps through, `steps[i]` being step i; reads as the step nearest the file's value.
    func step(_ key: String, _ steps: [Double], default fallback: Int) -> Binding<Int> {
        Binding(get: {
            guard let v = self.value(key).flatMap(Double.init) else { return fallback }
            return steps.indices.min(by: { abs(steps[$0] - v) < abs(steps[$1] - v) }) ?? fallback
        }, set: { self.set(key, String(steps[min(max($0, 0), steps.count - 1)])) })
    }

    var isDefault: Bool { lines.isEmpty }

    func reset() {
        lines = []
        try? FileManager.default.removeItem(atPath: Self.path)
    }
}
