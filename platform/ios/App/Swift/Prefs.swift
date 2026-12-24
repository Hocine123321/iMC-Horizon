import SwiftUI
import Combine
import UIKit

/// launcher.txt: one "key:value" per line, shared with the Objective-C side (main.m reads openGame:, HZTheme reads
/// appearance: and glass:). Writing keeps every line this code does not own.
enum LauncherFile {
    static var root: String { HZLauncherModel.shared()!.root }
    static var path: String { (root as NSString).appendingPathComponent("launcher.txt") }

    // Reads and writes go through HZTheme's in-memory copy of the file (LauncherTheme.m): a read is a stat call and a
    // dictionary lookup, a write is in memory at once and on disk within half a second, a drag of a slider being one write.
    static func get(_ key: String) -> String? { HZTheme.setting(for: key) }

    static func set(_ key: String, _ value: String) { HZTheme.setSetting(value, for: key) }

    static func flag(_ key: String, default fallback: Bool) -> Bool {
        switch get(key) {
        case "true": return true
        case "false": return false
        default: return fallback
        }
    }

    static func number(_ key: String, default fallback: Double) -> Double {
        guard let text = get(key), let v = Double(text), v.isFinite else { return fallback }
        return v
    }

    /// Every launcher setting back to its default. The start-up line (openGame:) is a launcher setting too.
    static func resetAll() {
        HZTheme.flushSettings()
        try? FileManager.default.removeItem(atPath: path)
        HZTheme.forgetSettings()
    }
}

/// What the person has chosen in Settings. Each value is saved the moment it changes.
final class Prefs: ObservableObject {
    static let shared = Prefs()

    // Look
    @Published var appearance: Int { didSet { HZTheme.setAppearance(HZAppearance(rawValue: appearance) ?? .system) } }
    /// The two colours of the launcher (RRGGBB), chosen from the presets or picked freely. The first is the accent.
    @Published var colour1: UInt32 { didSet { LauncherFile.set("colour1", Palette.hexString(colour1)); AppIconTheme.schedule() } }
    @Published var colour2: UInt32 { didSet { LauncherFile.set("colour2", Palette.hexString(colour2)); AppIconTheme.schedule() } }
    /// The home screen icon follows the theme (AppIconTheme).
    @Published var matchIcon: Bool {
        didSet {
            LauncherFile.set("matchIcon", String(matchIcon))
            if matchIcon { AppIconTheme.schedule() } else { iconChoice = AppIconTheme.activeID }   // off: keep the icon it is now
        }
    }
    /// The icon the person picked by hand (a theme's id), used while "Match the colour theme" is off.
    @Published var iconChoice: String {
        didSet {
            LauncherFile.set("iconChoice", iconChoice)
            if !matchIcon { AppIconTheme.apply() }
        }
    }
    /// 0 is all the first colour, 1 is all the second; the middle is an even mix behind the launcher. The default
    /// (0.3) is blue with a little red.
    @Published var balance: Double { didSet { LauncherFile.set("balance", String(format: "%.2f", balance)) } }
    /// How strongly the colour shows behind the launcher (kept as "glass:" from the first version).
    @Published var intensity: Double { didSet { HZTheme.setGlassStrength(Float(intensity)) } }
    @Published var haptics: Bool { didSet { LauncherFile.set("haptics", String(haptics)) } }
    @Published var reduceMotion: Bool { didSet { HZPrefs.setReduceMotion(reduceMotion) } }
    @Published var compactLists: Bool { didSet { HZPrefs.setCompactLists(compactLists) } }
    @Published var showHead: Bool { didSet { LauncherFile.set("showHead", String(showHead)) } }
    /// Lightweight visuals: repeated and large Liquid Glass surfaces become plain tinted ones.
    @Published var lightweight: Bool { didSet { LauncherFile.set("lightweight", String(lightweight)) } }
    /// ... and also on their own while Low Power Mode is on.
    @Published var lightweightAuto: Bool { didSet { LauncherFile.set("lightweightAuto", String(lightweightAuto)) } }

    /// The optional Block style (flat stone, the picked accent colour, bevelled buttons). Off: the Liquid Glass look.
    /// Turning it on also picks Pixelify Sans; turning it off goes back to the system font unless another was chosen since.
    @Published var blockStyle: Bool {
        didSet {
            LauncherFile.set("blockStyle", String(blockStyle))
            guard blockStyle != oldValue else { return }
            if blockStyle { fontChoice = .pixelify } else if fontChoice == .pixelify { fontChoice = .system }
        }
    }

    /// The launcher's typeface (AppFont.swift).
    @Published var fontChoice: FontChoice { didSet { LauncherFile.set("font", fontChoice.rawValue) } }

    // Game
    @Published var opensGameDirectly: Bool { didSet { HZLauncherModel.shared()!.opensGameDirectly = opensGameDirectly } }
    /// Play without closing the app. On by default (since v3.0); turn it off if the game does not start. Read by main.m at
    /// launch, so a change needs the app closed fully and opened again.
    @Published var inProcessPlay: Bool { didSet { HZLauncherModel.shared()!.inProcessPlay = inProcessPlay } }
    /// Ask GitHub's releases for a newer version when the launcher opens (UpdateChecker.swift).
    @Published var checkUpdates: Bool { didSet { LauncherFile.set("checkUpdates", String(checkUpdates)) } }
    /// Offer alpha and beta builds in the update check (off: only full releases).
    @Published var includeTestBuilds: Bool { didSet { LauncherFile.set("includeTestBuilds", String(includeTestBuilds)) } }
    /// Lets the game draw above 60 FPS on a 120 Hz (ProMotion) screen (RefreshRate.m). Takes effect at once.
    @Published var highRefresh: Bool { didSet { LauncherFile.set("highRefresh", String(highRefresh)); HZApplyRefreshRate() } }
    @Published var confirmPlay: Bool { didSet { LauncherFile.set("confirmPlay", String(confirmPlay)) } }
    @Published var keepAwake: Bool { didSet { LauncherFile.set("keepAwake", String(keepAwake)) } }
    /// After the game is downloaded, prepared and checked: offer to remove the files downloaded from Mojang (FreeUpSpace.swift).
    @Published var freeUpAfterInstall: Bool { didSet { LauncherFile.set("freeUpAfterInstall", String(freeUpAfterInstall)) } }

    // Developer options (unlocked by tapping the app mark in About three times; see DeveloperPage.swift)
    @Published var devMode: Bool { didSet { LauncherFile.set("devMode", String(devMode)) } }

    // Marketplace
    @Published var useModrinth: Bool { didSet { HZPrefs.setUseModrinth(useModrinth) } }
    @Published var showMods: Bool { didSet { HZPrefs.setShowMods(showMods) } }
    @Published var showShaders: Bool { didSet { HZPrefs.setShowShaders(showShaders) } }
    @Published var showOtherKinds: Bool { didSet { HZPrefs.setShowOtherKinds(showOtherKinds) } }
    @Published var confirmInstalls: Bool { didSet { HZPrefs.setConfirmInstalls(confirmInstalls) } }
    /// The first project page layout (tabs) instead of the store-style one.
    @Published var classicProjectPage: Bool { didSet { LauncherFile.set("classicProjectPage", String(classicProjectPage)) } }

    var brand: Color { Palette.dynamic(hex: colour1) }
    var brand2: Color { Palette.dynamic(hex: colour2) }

    /// The preset the two colours match, if any (a custom pair matches none).
    var activePreset: ThemePreset? { ThemePreset.all.first { $0.first == colour1 && $0.second == colour2 } }

    func apply(_ preset: ThemePreset) {
        colour1 = preset.first
        colour2 = preset.second
        balance = preset.balance
    }

    func swapColours() {
        let a = colour1
        colour1 = colour2
        colour2 = a
    }

    private init() {
        appearance = HZTheme.appearance().rawValue
        // The first version only had "accent:red" or blue; that becomes the same pair of colours.
        let legacyRed = LauncherFile.get("accent") == "red"
        colour1 = Palette.hex(from: LauncherFile.get("colour1")) ?? (legacyRed ? ThemePreset.all[1].first : ThemePreset.standard.first)
        colour2 = Palette.hex(from: LauncherFile.get("colour2")) ?? (legacyRed ? ThemePreset.all[1].second : ThemePreset.standard.second)
        balance = min(1, max(0, LauncherFile.number("balance", default: ThemePreset.standard.balance)))
        intensity = Double(HZTheme.glassStrength())
        haptics = LauncherFile.flag("haptics", default: true)
        reduceMotion = HZPrefs.reduceMotion()
        compactLists = HZPrefs.compactLists()
        showHead = LauncherFile.flag("showHead", default: true)
        matchIcon = LauncherFile.flag("matchIcon", default: true)
        iconChoice = ThemePreset.all.contains { $0.id == LauncherFile.get("iconChoice") } ? (LauncherFile.get("iconChoice") ?? ThemePreset.standard.id) : ThemePreset.standard.id
        lightweight = LauncherFile.flag("lightweight", default: false)
        lightweightAuto = LauncherFile.flag("lightweightAuto", default: true)
        blockStyle = LauncherFile.flag("blockStyle", default: false)
        fontChoice = FontChoice(rawValue: LauncherFile.get("font") ?? "") ?? (LauncherFile.flag("blockStyle", default: false) ? .pixelify : .system)
        opensGameDirectly = HZLauncherModel.shared()!.opensGameDirectly
        inProcessPlay = HZLauncherModel.shared()!.inProcessPlay
        checkUpdates = LauncherFile.flag("checkUpdates", default: true)
        includeTestBuilds = LauncherFile.flag("includeTestBuilds", default: false)
        highRefresh = LauncherFile.flag("highRefresh", default: true)
        confirmPlay = LauncherFile.flag("confirmPlay", default: true)
        devMode = LauncherFile.flag("devMode", default: false)
        keepAwake = LauncherFile.flag("keepAwake", default: true)
        freeUpAfterInstall = LauncherFile.flag("freeUpAfterInstall", default: true)
        useModrinth = HZPrefs.useModrinth()
        showMods = HZPrefs.showMods()
        showShaders = HZPrefs.showShaders()
        showOtherKinds = HZPrefs.showOtherKinds()
        confirmInstalls = HZPrefs.confirmInstalls()
        classicProjectPage = LauncherFile.flag("classicProjectPage", default: false)
    }

    /// Puts the launcher's own settings back. The game's settings (touch, performance) and the files are not touched.
    func resetLauncherSettings() {
        LauncherFile.resetAll()
        appearance = HZAppearance.system.rawValue
        apply(ThemePreset.standard)
        intensity = 0.5
        haptics = true
        showHead = true
        matchIcon = true
        iconChoice = ThemePreset.standard.id
        lightweight = false
        lightweightAuto = true
        blockStyle = false
        fontChoice = .system
        highRefresh = true
        confirmPlay = true
        keepAwake = true
        freeUpAfterInstall = true
        devMode = false
        opensGameDirectly = false
        inProcessPlay = true
        checkUpdates = true
        includeTestBuilds = false
        useModrinth = true
        showMods = false
        showShaders = false
        showOtherKinds = false
        confirmInstalls = true
        classicProjectPage = false
        compactLists = false
        reduceMotion = false
    }
}

/// Only the colours and the lightweight switch, for the views at the top of the tree. `Prefs` has many settings in one
/// observable object, and a view that observes it is rebuilt when any of them changes: with the whole tab bar observing it,
/// a slider drag in Look rebuilt every tab sixty times a second. The tab bar needs the colours and nothing else.
final class AccentLook: ObservableObject {
    static let shared = AccentLook()
    @Published private(set) var colour1: UInt32
    @Published private(set) var colour2: UInt32
    @Published private(set) var lightweight: Bool
    @Published private(set) var blockStyle: Bool
    @Published private(set) var fontChoice: FontChoice
    private var watch: AnyCancellable?
    private var powerWatch: AnyCancellable?
    private init() {
        colour1 = Prefs.shared.colour1
        colour2 = Prefs.shared.colour2
        lightweight = Self.resolve()
        blockStyle = Prefs.shared.blockStyle
        fontChoice = Prefs.shared.fontChoice
        watch = Prefs.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.sync() }
        powerWatch = NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.sync() }
    }
    private static func resolve() -> Bool {
        Prefs.shared.lightweight || (Prefs.shared.lightweightAuto && ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
    private func sync() {
        let p = Prefs.shared
        if p.colour1 != colour1 { colour1 = p.colour1 }
        if p.colour2 != colour2 { colour2 = p.colour2 }
        let l = Self.resolve()
        if l != lightweight { lightweight = l }
        if p.blockStyle != blockStyle { blockStyle = p.blockStyle }
        if p.fontChoice != fontChoice { fontChoice = p.fontChoice }
    }
    // The Block style uses the picked colour pair like the glass look does (it used to be pinned to redstone red).
    var brand: Color { Palette.dynamic(hex: colour1) }
    var brand2: Color { Palette.dynamic(hex: colour2) }
    var brandDeep: Color { Palette.deep(hex: colour1) }
    var brand2Deep: Color { Palette.deep(hex: colour2) }
}

enum Haptics {
    // One generator of each kind, kept: making a new one for every tap costs a round trip to the haptics daemon, and
    // the first impact after a pause is late. `prepare()` after a tap keeps the engine awake for the next one.
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notification = UINotificationFeedbackGenerator()

    static func tap() {
        guard Prefs.shared.haptics else { return }
        light.impactOccurred(); light.prepare()
    }
    /// The Block style's buttons click as they go down, like a key (the press, not the release, which the action's own
    /// `tap()` or `success()` already marks).
    static func blockDown() {
        guard Prefs.shared.haptics else { return }
        rigid.impactOccurred(); rigid.prepare()
    }
    static func select() {
        guard Prefs.shared.haptics else { return }
        selection.selectionChanged(); selection.prepare()
    }
    static func success() {
        guard Prefs.shared.haptics else { return }
        notification.notificationOccurred(.success)
    }
    static func warning() {
        guard Prefs.shared.haptics else { return }
        notification.notificationOccurred(.warning)
    }
}
