import SwiftUI
import UIKit

/// The scaffold every settings page shares: the backdrop, a scrolling column and a small title.
struct Page<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }
    var body: some View {
        ScrollView {
            GlassStack(spacing: 18) {
                VStack(spacing: 16) { content }
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 40)
            }
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The third tab: a short list of places. Each opens a page of its own.
struct SettingsTab: View {
    enum Route: Hashable { case account, look, game, marketplace, download, files, fileManager, diagnostics, about, developer, updates }
    @State private var path: [Route] = []
    @ObservedObject private var prefs = Prefs.shared
    @State private var accountName: String? = nil
    @State private var confirmReset = false
    @State private var reportBug = false
    @ObservedObject private var updates = UpdateChecker.shared
    @Environment(\.brand) private var brand
    @Environment(\.brand2) private var brand2

    /// The grey line under Updates.
    private var updateDetail: String {
        switch updates.state {
        case .available: return "\(updates.newer.first?.tag ?? "A new version") is available. See what's new."
        case .upToDate: return "You are up to date."
        case .failed: return "Could not check. Tap to try again."
        default: return "Check GitHub releases for a newer version."
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                GlassStack(spacing: 18) {
                    VStack(spacing: 18) {
                        // A small button, top left, not a row: it asks (dialog) whether to add a diagnostics zip, then opens GitHub.
                        HStack {
                            Button { Haptics.select(); reportBug = true } label: {
                                Label("Report a bug", systemImage: "ladybug.fill")
                                    .font(.footnote.weight(.semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                            .buttonStyle(.press)
                            Spacer(minLength: 0)
                        }
                        accountCard
                        GlassGroup {
                            link(.look, "paintpalette.fill", .brand, "Look", "Appearance, colours, haptics.")
                            Sep()
                            link(.game, "gamecontroller.fill", .brand, "Game", "Start-up, Play, updates.")
                            Sep()
                            link(.marketplace, "shippingbox.fill", .brand, "Marketplace", "What the Packs tab shows.")
                        }
                        GlassGroup {
                            if Features.gameDownload {
                                link(.download, "arrow.down.circle.fill", .brand, "Download Minecraft", "Get the game files from Mojang.")
                            } else {
                                // Written but not usable: the downloaded files cannot be prepared on the phone yet (Features.swift).
                                RowLabel(symbol: "arrow.down.circle.fill", title: "Download Minecraft", detail: Features.gameDownloadReason, chevron: false)
                                    .opacity(0.45)
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityHint("Not available")
                            }
                            Sep()
                            link(.files, "externaldrive.fill", .brand, "Game files", "Import, check or replace them.")
                            Sep()
                            link(.fileManager, "folder.fill", .brand, "File manager", "Everything in the Horizon folder.")
                        }
                        GlassGroup {
                            link(.diagnostics, "stethoscope", .brand, "Diagnostics", "Run a check, read the logs.")
                            Sep()
                            link(.updates, "arrow.down.app.fill", .brand, "Updates", updateDetail)
                            Sep()
                            link(.about, "info.circle.fill", .brand, "About", "Version, licences, credits.")
                        }
                        if prefs.devMode {
                            GlassGroup {
                                link(.developer, "hammer.fill", .brand, "Developer options", "Experimental features, for testers.")
                            }
                        }
                        Button(role: .destructive) { confirmReset = true } label: {
                            Text("Reset launcher settings").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .secondaryAction().tint(brand2)
                        .padding(.top, 6)
                    }
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 40)
                }
            }
            .scrollIndicators(.hidden)
            .screenBackground()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .account: AccountPage()
                case .look: LookSettingsPage()
                case .game: GameSettingsPage()
                case .marketplace: MarketplaceSettingsPage()
                case .download: DownloadPage()
                case .files: GameFilesPage()
                case .fileManager: FileManagerPage(path: "")
                case .diagnostics: DiagnosticsPage()
                case .about: AboutPage()
                case .developer: DeveloperPage()
                case .updates: UpdatePage()
                }
            }
            .alert("Reset launcher settings?", isPresented: $confirmReset) {
                Button("Reset", role: .destructive) { prefs.resetLauncherSettings() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Look, start-up and Marketplace choices go back to what they were on a new install. Your files, worlds, sign-in and the game's own settings are kept.")
            }
            .onAppear { accountName = HZAccountStore.shared().account()?.name }
            .bugReportFlow(isPresented: $reportBug)
        }
    }

    private var accountCard: some View {
        Button { Haptics.tap(); path.append(.account) } label: {
            HStack(spacing: 14) {
                Image(systemName: accountName == nil ? "person.crop.circle" : "person.crop.circle.fill")
                    .font(.system(size: 38)).foregroundStyle(brand)
                VStack(alignment: .leading, spacing: 2) {
                    Text(accountName ?? "Not signed in").font(.title3.weight(.semibold))
                    Text(accountName == nil ? "Sign in with your Microsoft account." : "Microsoft account · tap to manage")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(18).frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .glassCard(cornerRadius: 28, tint: brand.opacity(0.18), interactive: true)
    }

    private func link(_ route: Route, _ symbol: String, _ tone: IconTile.Tone, _ title: String, _ detail: String) -> some View {
        Button { Haptics.select(); path.append(route) } label: {
            RowLabel(symbol: symbol, tone: tone, title: title, detail: detail)
        }
        .buttonStyle(.press)
    }
}

// MARK: - Look

struct SliderRow: View {
    let title: String
    var detail: String? = nil
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var leading: String? = nil
    var trailing: String? = nil
    var valueText: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.body.weight(.semibold))
                Spacer()
                if let valueText { Text(valueText).font(.subheadline).foregroundStyle(.secondary) }
            }
            if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            Slider(value: $value, in: range)
            if leading != nil || trailing != nil {
                HStack {
                    Text(leading ?? "").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(trailing ?? "").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

struct LookSettingsPage: View {
    @ObservedObject private var prefs = Prefs.shared
    @Environment(\.brand) private var brand
    @Environment(\.brand2) private var brand2

    var body: some View {
        Page("Look") {
            preview
            SectionLabel("Appearance")
            GlassGroup {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Theme").font(.body.weight(.semibold))
                    Picker("Theme", selection: $prefs.appearance) {
                        Text("System").tag(0)
                        Text("Dark").tag(1)
                        Text("Light").tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            SectionLabel("Style")
            GlassGroup {
                ToggleRow(symbol: "cube.fill", title: "Block style",
                          detail: "Flat stone greys, redstone red and bevelled buttons, like the game's blocks. It replaces the colour theme while it is on.",
                          isOn: $prefs.blockStyle)
            }
            SectionLabel("Colours")
            presetGrid
            GlassGroup {
                colourRow("First colour", "The accent: buttons, switches, the tab bar.", first: true)
                Sep(inset: 16)
                colourRow("Second colour", "The glow in the opposite corner and the second icon colour.", first: false)
                Sep(inset: 16)
                HStack(spacing: 12) {
                    Button { Haptics.tap(); prefs.swapColours() } label: {
                        Label("Swap", systemImage: "arrow.left.arrow.right").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .secondaryAction()
                    Button { Haptics.tap(); prefs.apply(ThemePreset.standard) } label: {
                        Label("Reset", systemImage: "arrow.counterclockwise").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .secondaryAction().disabled(prefs.activePreset == ThemePreset.standard && prefs.balance == ThemePreset.standard.balance)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                Sep(inset: 16)
                SliderRow(title: "Colour balance", detail: "How the two colours mix behind the launcher.",
                          value: $prefs.balance, leading: "First colour", trailing: "Second colour")
                Sep(inset: 16)
                SliderRow(title: "Backdrop colour", detail: "How strongly the colour shows.",
                          value: $prefs.intensity, valueText: "\(Int((prefs.intensity * 100).rounded())) %")
            }
            SectionLabel("App icon")
            GlassGroup {
                ToggleRow(symbol: "app.badge.fill", title: "Match the colour theme",
                          detail: "The home screen icon follows the theme. Pick one below to override.",
                          isOn: $prefs.matchIcon)
            }
            iconGrid
            Text("iOS shows a short notice each time the icon changes; an app cannot turn that off.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 20)
            SectionLabel("Performance")
            GlassGroup {
                ToggleRow(symbol: "gauge.with.dots.needle.33percent", title: "Lightweight visuals",
                          detail: "Flat shapes instead of Liquid Glass on lists. Easier on older phones and battery.",
                          isOn: $prefs.lightweight)
                Sep()
                ToggleRow(symbol: "battery.25percent", tone: .brand, title: "Also in Low Power Mode",
                          detail: "Switches to lightweight visuals by itself while Low Power Mode is on.",
                          isOn: $prefs.lightweightAuto)
                Sep()
                ToggleRow(symbol: "speedometer", tone: .brand, title: "High refresh rate",
                          detail: "Lets the game run above 60 FPS on a 120 Hz screen (iPhone 13 Pro and later). Set Max Framerate in the game's video settings. Uses more battery.",
                          isOn: $prefs.highRefresh)
            }
            SectionLabel("Feel")
            GlassGroup {
                ToggleRow(symbol: "hand.tap.fill", title: "Haptics", detail: "A light tap on buttons and tabs.", isOn: $prefs.haptics)
                Sep()
                ToggleRow(symbol: "wind", tone: .brand, title: "Reduce motion", detail: "No bounce on switches and tabs.", isOn: $prefs.reduceMotion)
                Sep()
                ToggleRow(symbol: "list.bullet", title: "Compact lists", detail: "Marketplace rows without the description line.", isOn: $prefs.compactLists)
            }
        }
    }

    private var preview: some View {
        HStack(spacing: 16) {
            BrandMark().frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 8) {
                Text("iMC Horizon").font(.system(.title3, design: .rounded).weight(.bold))
                HStack(spacing: 8) {
                    Capsule().fill(brand).frame(width: 54, height: 12)
                    Capsule().fill(brand2).frame(width: 54, height: 12)
                }
            }
            Spacer()
        }
        .padding(18).frame(maxWidth: .infinity)
        .glassCard(cornerRadius: 28, tint: brand.opacity(0.18))
    }

    private var presetGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(ThemePreset.all) { preset in presetButton(preset) }
        }
    }

    /// The nine icons, as the home screen will show them. The one showing (or wanted) has a ring.
    private var iconGrid: some View {
        let wanted = prefs.matchIcon ? AppIconTheme.nearest(prefs.colour1, prefs.colour2).id : prefs.iconChoice
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 14) {
            ForEach(ThemePreset.all) { preset in
                let selected = preset.id == wanted
                Button { Haptics.select(); AppIconTheme.choose(preset) } label: {
                    VStack(spacing: 8) {
                        IconPreview(preset: preset, size: 72)
                            .overlay(RoundedRectangle(cornerRadius: 72 * 0.2237, style: .continuous).strokeBorder(selected ? brand : Color.clear, lineWidth: 3).padding(-3))
                            .animation(Motion.spring, value: selected)
                        Text(preset.name).font(.caption.weight(selected ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.press)
                .accessibilityLabel("\(preset.name) icon")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }

    private func presetButton(_ preset: ThemePreset) -> some View {
        let selected = prefs.activePreset == preset
        return Button { Haptics.select(); prefs.apply(preset) } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(Palette.plain(hex: preset.first)).frame(width: 26, height: 26).offset(x: -8)
                    Circle().fill(Palette.plain(hex: preset.second)).frame(width: 26, height: 26).offset(x: 8)
                }
                .frame(width: 44, height: 28)
                Text(preset.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(brand) }
            }
            .padding(.horizontal, 12).padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .glassCard(cornerRadius: 18, tint: selected ? brand.opacity(0.25) : nil, interactive: true, repeated: true)
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func colourRow(_ title: String, _ detail: String, first: Bool) -> some View {
        let binding = Binding<Color>(
            get: { Palette.plain(hex: first ? prefs.colour1 : prefs.colour2) },
            set: { c in
                let hex = Palette.hex(from: c)
                if first { prefs.colour1 = hex } else { prefs.colour2 = hex }
            })
        return HStack(spacing: 14) {
            IconTile(symbol: "eyedropper.halffull", tone: first ? .brand : .brand2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            ColorPicker(title, selection: binding, supportsOpacity: false).labelsHidden()
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

// MARK: - Game

struct GameSettingsPage: View {
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        Page("Game") {
            SectionLabel("Start")
            GlassGroup {
                ToggleRow(symbol: "play.rectangle.fill", tone: .brand, title: "Play without closing the app",
                          detail: "Play doesn't close the app. Turn off if the game won't start. Needs a restart.",
                          isOn: $prefs.inProcessPlay)
                Sep()
                ToggleRow(symbol: "bolt.fill", title: "Open straight into the game",
                          detail: "Skips the launcher when the game files are ready.",
                          isOn: $prefs.opensGameDirectly)
                Sep()
                ToggleRow(symbol: "questionmark.circle.fill", tone: .brand, title: "Ask before Play",
                          detail: "Shows a question before the game starts.",
                          isOn: $prefs.confirmPlay)
            }
            SectionLabel("Updates")
            GlassGroup {
                ToggleRow(symbol: "arrow.down.app.fill", title: "Check for updates",
                          detail: "Asks GitHub for new versions when the launcher opens. Nothing about you is sent.",
                          isOn: $prefs.checkUpdates)
                ToggleRow(symbol: "testtube.2", title: "Include beta and alpha builds",
                          detail: "Test builds can break the game. Leave this off to be offered only full releases.",
                          isOn: $prefs.includeTestBuilds)
            }
            SectionLabel("Downloads")
            GlassGroup {
                ToggleRow(symbol: "sun.max.fill", title: "Keep the screen on while downloading",
                          detail: Features.gameDownload ? "Stops the phone locking, which would pause a download."
                                                        : Features.gameDownloadReason,
                          isOn: $prefs.keepAwake)
                    .disabled(!Features.gameDownload)
                    .opacity(Features.gameDownload ? 1 : 0.45)
            }
            SectionLabel("Account")
            GlassGroup {
                ToggleRow(symbol: "person.crop.square.fill", tone: .brand, title: "Show my Minecraft head",
                          detail: "Loads your skin from Mojang to show on the Account page.",
                          isOn: $prefs.showHead)
            }
        }
    }
}

// MARK: - Marketplace

struct MarketplaceSettingsPage: View {
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        Page("Marketplace") {
            SectionLabel("Sources")
            GlassGroup {
                ToggleRow(symbol: "globe", title: "Modrinth resource packs",
                          detail: "Makes Modrinth the first Packs tab. Horizon does not review its packs.",
                          isOn: $prefs.useModrinth)
            }
            SectionLabel("What to show")
            GlassGroup {
                ToggleRow(symbol: "puzzlepiece.extension.fill", tone: .brand, title: "Show mods",
                          detail: "Adds a Mods tab. Mods change the game.",
                          isOn: $prefs.showMods)
                Sep()
                ToggleRow(symbol: "sparkles", title: "Show shaders",
                          detail: "Adds a Shaders tab. Shaders have not been tested on a phone.",
                          isOn: $prefs.showShaders)
                Sep()
                ToggleRow(symbol: "square.grid.2x2.fill", tone: .brand, title: "Show everything else",
                          detail: "Adds an Everything tab, with kinds the app can't install yet.",
                          isOn: $prefs.showOtherKinds)
            }
            SectionLabel("Installing")
            GlassGroup {
                ToggleRow(symbol: "checkmark.shield.fill", title: "Ask before installing",
                          detail: "Shows what will happen and the download size first.",
                          isOn: $prefs.confirmInstalls)
            }
            SectionLabel("Project page")
            GlassGroup {
                ToggleRow(symbol: "rectangle.split.3x1.fill", title: "Classic project page",
                          detail: "Overview, Description and Media tabs instead of the store-style page.",
                          isOn: $prefs.classicProjectPage)
            }
        }
    }
}
