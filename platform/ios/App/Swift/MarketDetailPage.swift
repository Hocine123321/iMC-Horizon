import SwiftUI
import UIKit

/// One project's page: what it is, the install button with its progress, and what the app checks. Horizon's
/// registry projects and Modrinth resource packs share it; the Objective-C installer and fetcher do the work.
@MainActor
final class MarketDetailController: ObservableObject {
    let row: MarketRow
    let index: HZMarketIndex?
    let game = GameVersion.minecraft

    private(set) var project: HZMarketProject?
    private(set) var version: HZMarketVersion?
    private(set) var mproject: HZModrinthProject?
    private(set) var mversion: HZModrinthVersion?

    @Published var looking = false
    @Published var versionProblem: String? = nil
    @Published var busy = false
    @Published var progress = 0.0
    @Published var status: String? = nil
    @Published var statusIsError = false
    @Published var installedVersion: String? = nil
    @Published var modEnabled = false
    @Published var longDescription: String? = nil
    @Published var loadingDescription = false
    @Published var descriptionProblem: String? = nil
    @Published var images: [MarketImage] = []
    @Published var videos: [MarketVideo] = []

    private var fetcher: HZMarketFetcher?
    private var model: HZLauncherModel { HZLauncherModel.shared()! }
    private func installer() -> HZMarketInstaller { HZMarketInstaller(home: model.home) }

    init(row: MarketRow, index: HZMarketIndex?) {
        self.row = row
        self.index = index
        switch row.payload {
        case .horizon(let p):
            project = p
            if let index { version = index.installableVersion(of: p, game: game) }
            images = p.screenshots.enumerated().compactMap { i, address in
                HZMarketIndex.isRegistryImageURL(address) ? URL(string: address).map { MarketImage(id: i, url: $0, title: "", caption: "") } : nil
            }
            videos = MediaScan.videos(in: p.details)
        case .modrinth(let p):
            mproject = p
            looking = true
        }
        readInstalled()
    }

    func onAppear() {
        guard let mp = mproject else { return }
        if installedVersion != nil { ModrinthMeta.remember([mp]) }   // an empty stub changes nothing
        if longDescription == nil && !loadingDescription {
            loadingDescription = true
            HZModrinthClient().details(of: mp) { [weak self] body, gallery, err in
                Task { @MainActor in
                    guard let self else { return }
                    self.loadingDescription = false
                    self.longDescription = body
                    self.descriptionProblem = body == nil ? err : nil
                    self.images = gallery.enumerated().compactMap { i, g in
                        URL(string: g.url).map { MarketImage(id: i, url: $0, title: g.title, caption: g.caption) }
                    }
                    self.videos = MediaScan.videos(in: body ?? "")
                }
            }
        }
        guard mversion == nil, versionProblem == nil else { return }
        looking = true
        HZModrinthClient().newestVersion(of: mp) { [weak self] v, err in
            Task { @MainActor in
                guard let self else { return }
                self.looking = false; self.mversion = v; self.versionProblem = err
                self.objectWillChange.send()
            }
        }
    }

    func onDisappear() { if busy { fetcher?.cancel() } }   // leaving the page stops a download in progress

    /// The newest version only, without the page's description and pictures (Update all).
    func lookUp() async {
        guard let mp = mproject, mversion == nil else { return }
        looking = true
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            HZModrinthClient().newestVersion(of: mp) { [weak self] v, err in
                Task { @MainActor in
                    self?.looking = false; self?.mversion = v; self?.versionProblem = err
                    cont.resume()
                }
            }
        }
    }

    // MARK: facts

    var title: String { project?.name ?? mproject?.title ?? row.title }
    var byline: String {
        if let p = project { return p.authors.isEmpty ? "Horizon registry" : "by " + p.authors.joined(separator: ", ") }
        if let a = mproject?.author, !a.isEmpty { return "by " + a }
        return "Modrinth"
    }
    var available: String? {
        if let v = version { return v.version }
        if let v = mversion { return v.number.isEmpty ? v.versionId : v.number }
        return nil
    }
    var size: UInt64 { version?.file.size ?? mversion?.file.size ?? 0 }

    var refusal: String? {
        if let p = project {
            guard let v = version, let index else { return "No version of this project for Minecraft \(game) is available." }
            return HZMarketInstaller.refusal(for: p, version: v, index: index)
        }
        if looking { return "Looking up the newest version..." }
        return mversion != nil ? nil : (versionProblem ?? "No version of this pack can be installed.")
    }

    var explanation: String {
        guard let p = project else { return "Choose it in the game's resource pack list." }
        switch p.kind {
        case "mod": return modEnabled ? "Installed and turned on. Restart the game to see it." : "Installed, but turned off. Turn it on in the game, under Mods."
        case "shader": return "Choose it in the game's video settings. Shaders have not been tested on a phone."
        default: return "Choose it in the game's resource pack list."
        }
    }

    var confirmText: String {
        if let p = project {
            return p.kind == "mod" ? "Mods change the game. It is checked against the registry's fingerprint, then turned on."
                                   : "The file is checked against the registry's fingerprint before it is installed."
        }
        return "This pack comes from Modrinth, not from Horizon's reviewed registry. The app checks the file against the fingerprint Modrinth lists and that it is a plain resource pack, but it does not review the pack."
    }

    var buttonTitle: String {
        guard let have = installedVersion else { return refusal == nil && available != nil ? "Install" : "Can't install" }
        if have == available { return "Installed" }
        if refusal == nil, let a = available { return "Update to \(a)" }
        return "Installed"
    }
    var canInstall: Bool { refusal == nil && available != nil && !busy && installedVersion != available }

    func readInstalled() {
        let inst = installer()
        if let p = project {
            installedVersion = inst.installedEntry(project: p.projectId)?.version
            modEnabled = p.kind == "mod" && inst.isModEnabled(p.projectId)
        } else if let mp = mproject {
            installedVersion = inst.installedEntry(modrinth: mp.projectId)?.version
        }
    }

    // MARK: actions

    func install() {
        guard canInstall else { return }
        let need = size * 2 + (10 << 20)
        let free = LauncherState.freeSpace(at: LauncherFile.root)
        if free > 0 && UInt64(free) < need {
            fail("Not enough space. This needs about \(ByteText.string(Int64(need))) free."); return
        }
        busy = true; progress = 0; status = "Downloading..."; statusIsError = false
        let f = HZMarketFetcher()
        fetcher = f
        let staging = installer().stagingDirectory()
        let onProgress: (Double) -> Void = { [weak self] x in Task { @MainActor in self?.progress = x } }
        let onDone: (String?, String?) -> Void = { [weak self] path, error in
            Task { @MainActor in
                guard let self else { return }
                guard let path else { self.fetcher = nil; self.busy = false; self.fail(error ?? "The download failed."); return }
                self.status = "Checking the file..."
                // Hashing and moving are off the main thread; a 600 KB file is quick but a 60 MB one is not.
                let project = self.project, version = self.version, index = self.index
                let mproject = self.mproject, mversion = self.mversion
                let home: String = HZLauncherModel.shared()!.home
                DispatchQueue.global(qos: .userInitiated).async {
                    let inst = HZMarketInstaller(home: home)
                    var problem: String?
                    if let project, let version, let index {
                        problem = inst.placeDownloaded(path, project: project, version: version, index: index)
                    } else if let mproject, let mversion {
                        problem = inst.placeModrinthDownloaded(path, project: mproject, version: mversion)
                    } else {
                        problem = "There is nothing to install."
                    }
                    DispatchQueue.main.async {
                        self.fetcher = nil; self.busy = false
                        StorageStore.shared.invalidate()
                        self.readInstalled()
                        if let problem { self.fail(problem) } else {
                            self.status = nil; Haptics.success()
                            if let mp = self.mproject { ModrinthMeta.remember([mp]) }
                        }
                    }
                }
            }
        }
        if let v = version {
            f.fetch(v.file, stagingDir: staging, progress: onProgress, done: onDone)
        } else if let v = mversion {
            f.fetchURL(v.file.url, size: v.file.size, stagingDir: staging, redirectHosts: ["cdn.modrinth.com"], progress: onProgress, done: onDone)
        }
    }

    func remove() {
        let inst = installer()
        var problem: String?
        if let p = project { problem = inst.removeProject(p.projectId) }
        else if let mp = mproject { problem = inst.removeModrinth(mp.projectId); if problem == nil { ModrinthMeta.forget(mp.projectId) } }
        StorageStore.shared.invalidate()
        readInstalled()
        if let problem { fail(problem) } else { status = nil }
    }

    func setModEnabled(_ on: Bool) {
        guard let p = project else { return }
        if let problem = installer().setMod(p.projectId, enabled: on) { fail(problem) }
        readInstalled()
    }

    private func fail(_ message: String) {
        status = message; statusIsError = true; Haptics.warning()
    }
}

// MARK: - The page

/// The page follows an App Store product page: a centred hero (large icon, source, big title, the author in the theme
/// colour, a row of facts), one wide pill for the action, a Preview row that scrolls sideways, the long text, then a
/// Details card of icon boxes with one fact each.
struct MarketDetailPageStore: View {
    @StateObject private var c: MarketDetailController
    @ObservedObject private var prefs = Prefs.shared
    @Environment(\.brand) private var brand
    @Environment(\.brand2) private var brand2
    @State private var confirmInstall = false
    @State private var confirmRemove = false
    @State private var showChecks = false
    // These grow with the player's text size, so large text does not clip the title, the figure or the icon boxes.
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 32
    @ScaledMetric(relativeTo: .largeTitle) private var bigFigure: CGFloat = 40
    @ScaledMetric(relativeTo: .title3) private var iconBox: CGFloat = 48
    @ScaledMetric(relativeTo: .title3) private var heroIcon: CGFloat = 120

    init(row: MarketRow, index: HZMarketIndex?) {
        _c = StateObject(wrappedValue: MarketDetailController(row: row, index: index))
    }

    var body: some View {
        Page("") {
            hero
            actionBlock
            if c.project?.kind == "mod" && c.installedVersion != nil {
                GlassGroup {
                    ToggleRow(symbol: "power", tone: .brand, title: "Turned on", detail: "Mods change the game. Restart the game after changing this.",
                              isOn: Binding(get: { c.modEnabled }, set: { c.setModEnabled($0) }))
                }
            }
            warnings
            if !summary.isEmpty { textCard(nil, summary, big: true) }
            if !c.images.isEmpty || !c.videos.isEmpty { MediaSection(images: c.images, videos: c.videos) }
            if hasDescription { descriptionPart }
            detailsCard
            checksCard(checksText)
        }
        .onAppear { c.onAppear(); c.readInstalled() }
        .onDisappear { c.onDisappear() }
        .alert("Install \(c.title)?", isPresented: $confirmInstall) {
            Button("Install") { c.install() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(c.confirmText + (c.size > 0 ? "\n\nThe download is \(ByteText.string(Int64(clamping: c.size)))." : ""))
        }
        .alert("Remove \(c.title)?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { c.remove() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The file is deleted from the Horizon folder.") }
    }

    private var summary: String { c.project?.summary ?? c.mproject?.summary ?? "" }
    private var downloads: Int { Int(clamping: c.project?.downloads ?? c.mproject?.downloads ?? 0) }

    private var hasDescription: Bool {
        if let p = c.project { return !p.details.isEmpty || !(c.version?.changelog ?? "").isEmpty }
        return c.loadingDescription || !(c.longDescription ?? "").isEmpty || c.descriptionProblem != nil
    }

    /// 1234 -> "1.2K", 2_500_000 -> "2.5M": the short form a store page uses.
    static func short(_ n: Int) -> String {
        func one(_ x: Double, _ unit: String) -> String {
            let t = (x * 10).rounded(.down) / 10
            return (t == t.rounded() ? String(Int(t)) : String(format: "%.1f", t)) + unit
        }
        if n >= 1_000_000 { return one(Double(n) / 1_000_000, "M") }
        if n >= 1_000 { return one(Double(n) / 1_000, "K") }
        return String(n)
    }

    // MARK: hero

    private var hero: some View {
        VStack(spacing: 10) {
            ProjectIcon(kind: c.row.kind, url: c.row.iconURL, size: min(heroIcon, 180))
                .shadow(color: brand.opacity(0.35), radius: 18, y: 8)
                .padding(.bottom, 8)
            Text(c.row.source).appFont(.headline, .bold).foregroundStyle(brand)
            Text(c.title).appFont(size: titleSize, .heavy, design: .rounded)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Text(c.byline).appFont(.title3, .semibold).foregroundStyle(brand).multilineTextAlignment(.center)
            metaRow.padding(.top, 6)
        }
        .padding(.vertical, 24).padding(.horizontal, 16).frame(maxWidth: .infinity)
        .background(
            LinearGradient(colors: [brand.opacity(0.32), brand.opacity(0.0)], startPoint: .top, endPoint: .bottom)
                .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        )
    }

    /// Downloads, the kind and the first category, with dots between: the store page's rating, age and genre line.
    private var metaRow: some View {
        var items: [(String, String)] = []
        if downloads > 0 { items.append(("arrow.down.circle.fill", Self.short(downloads))) }
        items.append((MarketKind.symbol(c.row.kind), MarketKind.name(c.row.kind)))
        if let first = c.project?.categories.first, !first.isEmpty { items.append(("tag.fill", first.capitalized)) }
        return HStack(spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if index > 0 { Circle().fill(brand).frame(width: 5, height: 5).accessibilityHidden(true) }
                Label(item.1, systemImage: item.0).appFont(.subheadline, .bold).labelStyle(.titleAndIcon).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: action

    private var actionBlock: some View {
        VStack(spacing: 14) {
            Button {
                Haptics.tap()
                if prefs.confirmInstalls { confirmInstall = true } else { c.install() }
            } label: {
                Text(c.buttonTitle).appFont(.title3, .bold).frame(maxWidth: .infinity, minHeight: 56)
            }
            .primaryAction().tint(brand).controlSize(.large).buttonBorderShape(.capsule).disabled(!c.canInstall)
            if c.busy { MixBar(fraction: c.progress, height: 10) }
            if c.installedVersion != nil {
                Button(role: .destructive) { confirmRemove = true } label: {
                    Label("Remove", systemImage: "trash").appFont(.subheadline, .semibold).frame(maxWidth: .infinity, minHeight: 42)
                }
                .secondaryAction().tint(brand2).buttonBorderShape(.capsule).disabled(c.busy)
            }
            Text(statusLine).appFont(.footnote).foregroundStyle(statusColour).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
            if let page = modrinthPage {
                Link(destination: page) {
                    Label("View on Modrinth", systemImage: "arrow.up.right").labelStyle(TrailingIcon()).appFont(.headline).foregroundStyle(brand)
                }
            }
        }
        .padding(.horizontal, 8)
    }

    /// The label then its icon, as in "View in App Store ↗".
    private struct TrailingIcon: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) { configuration.title; configuration.icon.appFont(.subheadline, .bold) }
        }
    }

    private var modrinthPage: URL? {
        guard let p = c.mproject, p.slug.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil else { return nil }
        return URL(string: "https://modrinth.com/resourcepack/\(p.slug)")
    }

    private var statusLine: String {
        if let s = c.status { return s }
        if c.installedVersion != nil && c.installedVersion == c.available { return c.explanation }
        if let have = c.installedVersion, c.canInstall { return "Installed: \(have)." }
        if c.canInstall { return c.explanation }
        return c.refusal ?? "There is nothing to install."
    }

    private var statusColour: Color {
        if c.statusIsError { return brand2 }
        if c.refusal != nil && c.installedVersion == nil && c.status == nil { return Palette.warn }
        return .secondary
    }

    // MARK: warnings

    @ViewBuilder private var warnings: some View {
        if let p = c.project {
            if p.support.rawValue == 1 {
                notice("This is a native mod. It changes the game's Rust source before the game is compiled, so it needs a desktop build and cannot be added on a phone.", warn: true)
            }
            if c.version == nil, let index = c.index,
               let r = index.revocation(for: p.projectId, sha256: nil) ?? index.revocation(for: p.projectId, sha256: p.versions.first?.file.sha256) {
                notice("Taken down by the registry" + (r.date.isEmpty ? "" : " on " + r.date) + ": " + r.reason, warn: false)
            }
        }
    }

    // MARK: details

    /// One fact of the Details card: an icon box (a symbol, or short text such as "26.3") and the words beside it.
    private struct Detail: Identifiable {
        let id = UUID()
        var symbol: String? = nil
        var badge: String? = nil
        let text: String
    }

    private var details: [Detail] {
        var out: [Detail] = []
        if let p = c.project {
            out.append(Detail(symbol: MarketKind.symbol(p.kind), text: MarketKind.name(p.kind)))
            if !p.license.isEmpty { out.append(Detail(symbol: "doc.text.fill", text: p.license)) }
            if !p.categories.isEmpty { out.append(Detail(symbol: "tag.fill", text: p.categories.map { $0.capitalized }.joined(separator: ", "))) }
            if let v = c.version {
                out.append(Detail(badge: v.game, text: "Version \(v.version), \(ByteText.string(Int64(clamping: v.file.size)))"))
            }
            if p.stars > 0 { out.append(Detail(symbol: "star.fill", text: "\(p.stars) stars")) }
            let signed = !(p.key ?? "").isEmpty
            out.append(Detail(symbol: signed ? "xmark.seal.fill" : "checkmark.seal.fill",
                              text: signed ? "Signed. This app cannot check signatures yet, so it will not install it." : "Checked against the registry's fingerprint"))
            out.append(Detail(symbol: "globe", text: p.source))
        } else if let p = c.mproject {
            out.append(Detail(symbol: "paintpalette.fill", text: "Resource pack"))
            if !p.license.isEmpty { out.append(Detail(symbol: "doc.text.fill", text: p.license)) }
            if let v = c.mversion {
                out.append(Detail(badge: GameVersion.minecraft, text: "Version \(v.number.isEmpty ? v.versionId : v.number), \(ByteText.string(Int64(clamping: v.file.size)))"))
                out.append(Detail(symbol: "doc.zipper", text: v.file.name))
            } else if c.looking {
                out.append(Detail(symbol: "clock.fill", text: "Looking up the newest version..."))
            } else if let problem = c.versionProblem {
                out.append(Detail(symbol: "exclamationmark.triangle.fill", text: problem))
            }
            out.append(Detail(symbol: "globe", text: "Modrinth"))
        }
        return out
    }

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Details").appFont(.title2, .heavy, design: .rounded).padding(.horizontal, 4)
            VStack(spacing: 0) {
                if downloads > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 18) {
                        Text(Self.short(downloads)).appFont(size: bigFigure, .heavy, design: .rounded).frame(minWidth: 70, alignment: .leading)
                        Text("\(downloads) downloads").appFont(.headline).foregroundStyle(brand)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 16)
                    .accessibilityElement(children: .combine)
                }
                ForEach(Array(details.enumerated()), id: \.element.id) { index, d in
                    if index > 0 || downloads > 0 { Sep(inset: 20) }
                    detailRow(d)
                }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 32)
        }
    }

    private func detailRow(_ d: Detail) -> some View {
        HStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.85), lineWidth: 2.5)
                if let symbol = d.symbol {
                    Image(systemName: symbol).appFont(.title3, .bold)
                } else if let badge = d.badge {
                    Text(badge).appFont(size: badge.count > 3 ? 13 : 18, .heavy, design: .rounded).minimumScaleFactor(0.6).lineLimit(1)
                }
            }
            .frame(width: iconBox, height: iconBox).accessibilityHidden(true)
            Text(d.text).appFont(.headline).foregroundStyle(brand).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }

    private var checksText: String {
        c.project != nil
            ? "The file must come from the registry's release address, match the size and SHA-256 the registry lists, not be taken down, and be a ZIP. The game checks the content itself when it reads it. The app does not review what is inside."
            : "The file must come from Modrinth's file server, match the size and SHA-512 Modrinth lists, be a ZIP whose paths are all plain, and have pack.mcmeta at its root. Modrinth packs are not reviewed by Horizon."
    }

    /// The Description section: the long text and the changelog, folded until opened.
    @ViewBuilder private var descriptionPart: some View {
        if let p = c.project {
            if !p.details.isEmpty { DescriptionCard(title: "Description", source: p.details) }
            if let log = c.version?.changelog, !log.isEmpty { DescriptionCard(title: "Changelog", source: log, limit: 400) }
        } else {
            if c.loadingDescription || !(c.longDescription ?? "").isEmpty {
                DescriptionCard(title: "Description", source: c.longDescription ?? "", loading: c.loadingDescription)
            } else if let why = c.descriptionProblem {
                textCard("Description", "Could not load it: \(why)")
            }
        }
    }

    /// What the app verifies before it installs: kept short on the page, one tap to read.
    private func checksCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { Haptics.select(); withAnimation(Motion.quick) { showChecks.toggle() } } label: {
                HStack {
                    Text("What the app checks").appFont(.headline)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").appFont(.subheadline, .semibold).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showChecks ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showChecks {
                Text(text).appFont(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 24)
    }

    // MARK: pieces

    private func textCard(_ title: String?, _ body: String, big: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).appFont(.headline) }
            Text(body).appFont(big ? .body : .subheadline, big ? .medium : nil).foregroundStyle(big ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 24)
    }

    private func notice(_ text: String, warn: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: "exclamationmark.triangle.fill", tone: warn ? .warn : .bad, size: 36)
            Text(text).appFont(.subheadline).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22, tint: (warn ? Palette.warn : Palette.red).opacity(0.18))
    }
}

/// The page a project opens: the store-style one, or the first layout when Settings asks for it (Prefs.classicProjectPage).
struct MarketDetailPage: View {
    let row: MarketRow
    let index: HZMarketIndex?
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        if prefs.classicProjectPage { MarketDetailPageClassic(row: row, index: index) }
        else { MarketDetailPageStore(row: row, index: index) }
    }
}
