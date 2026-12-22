import SwiftUI
import UIKit

// MARK: - The classic page (Settings > Marketplace > Project page)

// The first layout, kept as a setting: a title card, the install button, and an Overview / Description / Media picker.
// It shares `MarketDetailController` with the store-style page, so only the drawing differs.

struct MarketDetailPageClassic: View {
    @StateObject private var c: MarketDetailController
    @ObservedObject private var prefs = Prefs.shared
    @Environment(\.brand) private var brand
    @Environment(\.brand2) private var brand2
    @State private var confirmInstall = false
    @State private var confirmRemove = false
    @State private var part: Part = .overview
    @State private var showChecks = false

    /// The page's sections. A section with nothing in it is not offered; with only Overview there is no picker.
    private enum Part: String, CaseIterable, Identifiable {
        case overview = "Overview", description = "Description", media = "Media"
        var id: String { rawValue }
    }

    init(row: MarketRow, index: HZMarketIndex?) {
        _c = StateObject(wrappedValue: MarketDetailController(row: row, index: index))
    }

    var body: some View {
        Page("") {
            header
            actionCard
            if c.project?.kind == "mod" && c.installedVersion != nil {
                GlassGroup {
                    ToggleRow(symbol: "power", tone: .brand, title: "Turned on", detail: "Mods change the game. Restart the game after changing this.",
                              isOn: Binding(get: { c.modEnabled }, set: { c.setModEnabled($0) }))
                }
            }
            if parts.count > 1 {
                Picker("Section", selection: Binding(get: { current }, set: { part = $0 })) {
                    ForEach(parts) { Text($0 == .media ? "Media (\(c.images.count + c.videos.count))" : $0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            switch current {
            case .overview:
                if let p = c.project { horizonOverview(p) } else if let mp = c.mproject { modrinthOverview(mp) }
            case .description:
                descriptionPart
            case .media:
                MediaGrid(images: c.images, videos: c.videos)
            }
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

    private var hasDescription: Bool {
        if let p = c.project { return !p.details.isEmpty || !(c.version?.changelog ?? "").isEmpty }
        return c.loadingDescription || !(c.longDescription ?? "").isEmpty || c.descriptionProblem != nil
    }

    private var parts: [Part] {
        var list: [Part] = [.overview]
        if hasDescription { list.append(.description) }
        if !c.images.isEmpty || !c.videos.isEmpty { list.append(.media) }
        return list
    }

    /// The chosen section, or Overview if that one has gone away (a description that failed to load, say).
    private var current: Part { parts.contains(part) ? part : .overview }

    // MARK: header and action

    private var header: some View {
        HStack(spacing: 16) {
            ProjectIcon(kind: c.row.kind, url: c.row.iconURL, size: 84)
            VStack(alignment: .leading, spacing: 5) {
                Text(c.title).appFont(.title2, .bold, design: .rounded).fixedSize(horizontal: false, vertical: true)
                Text(c.byline).appFont(.subheadline).foregroundStyle(.secondary)
                Text("\(MarketKind.name(c.row.kind))  ·  \(c.row.source)").appFont(.caption, .semibold).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 28, tint: brand.opacity(0.14))
    }

    private var actionCard: some View {
        VStack(spacing: 12) {
            Button {
                Haptics.tap()
                if prefs.confirmInstalls { confirmInstall = true } else { c.install() }
            } label: {
                Label(c.buttonTitle, systemImage: c.installedVersion != nil && !c.canInstall ? "checkmark.circle.fill" : (c.refusal == nil ? "arrow.down.circle.fill" : "nosign"))
                    .appFont(.headline).frame(maxWidth: .infinity, minHeight: 52)
            }
            .primaryAction().tint(brand).controlSize(.large).disabled(!c.canInstall)
            if c.busy { MixBar(fraction: c.progress, height: 10) }
            if c.installedVersion != nil {
                Button(role: .destructive) { confirmRemove = true } label: {
                    Label("Remove", systemImage: "trash").appFont(.subheadline, .semibold).frame(maxWidth: .infinity, minHeight: 42)
                }
                .secondaryAction().tint(brand2).disabled(c.busy)
            }
            Text(statusLine).appFont(.footnote).foregroundStyle(statusColour).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
        }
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

    // MARK: Horizon

    private func horizonOverview(_ p: HZMarketProject) -> some View {
        let v = c.version
        let revoked: HZMarketRevoked? = {
            guard let index = c.index else { return nil }
            if v != nil { return nil }
            return index.revocation(for: p.projectId, sha256: nil) ?? index.revocation(for: p.projectId, sha256: p.versions.first?.file.sha256)
        }()
        return VStack(spacing: 16) {
            if !p.summary.isEmpty { textCard(nil, p.summary, big: true) }
            if p.support.rawValue == 1 {
                notice("This is a native mod. It changes the game's Rust source before the game is compiled, so it needs a desktop build and cannot be added on a phone.", warn: true)
            }
            if let r = revoked {
                notice("Taken down by the registry" + (r.date.isEmpty ? "" : " on " + r.date) + ": " + r.reason, warn: false)
            }
            GlassGroup {
                fact("Type", MarketKind.name(p.kind))
                Sep(inset: 16); fact("Licence", p.license)
                if !p.categories.isEmpty { Sep(inset: 16); fact("Categories", p.categories.joined(separator: ", ")) }
                if let v { Sep(inset: 16); fact("Version", "\(v.version) for Minecraft \(v.game), \(ByteText.string(Int64(clamping: v.file.size)))") }
                Sep(inset: 16); fact("Popularity", "\(p.downloads) downloads, \(p.stars) stars")
                Sep(inset: 16); fact("Signed", (p.key ?? "").isEmpty ? "No. The registry's fingerprint of the file is checked." : "Yes. This app cannot check signatures yet, so it will not install it.")
                Sep(inset: 16); fact("Source", p.source)
            }
            checksCard("The file must come from the registry's release address, match the size and SHA-256 the registry lists, not be taken down, and be a ZIP. The game checks the content itself when it reads it. The app does not review what is inside.")
        }
    }

    // MARK: Modrinth

    private func modrinthOverview(_ p: HZModrinthProject) -> some View {
        VStack(spacing: 16) {
            if !p.summary.isEmpty { textCard(nil, p.summary, big: true) }
            GlassGroup {
                fact("Type", "Resource pack")
                Sep(inset: 16); fact("Source", "Modrinth")
                if !p.license.isEmpty { Sep(inset: 16); fact("Licence", p.license) }
                if p.downloads > 0 { Sep(inset: 16); fact("Popularity", "\(p.downloads) downloads") }
                if let v = c.mversion {
                    Sep(inset: 16); fact("Version", "\(v.number) for Minecraft \(GameVersion.minecraft), \(ByteText.string(Int64(clamping: v.file.size)))")
                    Sep(inset: 16); fact("File", v.file.name)
                } else if c.looking {
                    Sep(inset: 16); fact("Version", "Looking up the newest version...")
                } else if let problem = c.versionProblem {
                    Sep(inset: 16); fact("Version", problem)
                }
                if let page = URL(string: "https://modrinth.com/resourcepack/\(p.slug)"), p.slug.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil {
                    Sep(inset: 16)
                    Link(destination: page) {
                        RowLabel(symbol: "safari.fill", title: "Open on Modrinth", detail: "modrinth.com/\u{2026}/\(p.slug)")
                    }.buttonStyle(.press)
                }
            }
            checksCard("The file must come from Modrinth's file server, match the size and SHA-512 Modrinth lists, be a ZIP whose paths are all plain, and have pack.mcmeta at its root. Modrinth packs are not reviewed by Horizon.")
        }
    }

    /// The Description section: the long text (open in full here, the section is the place to read it) and the changelog.
    @ViewBuilder private var descriptionPart: some View {
        if let p = c.project {
            if !p.details.isEmpty { DescriptionCard(title: "Description", source: p.details, startExpanded: true) }
            if let log = c.version?.changelog, !log.isEmpty { DescriptionCard(title: "Changelog", source: log, limit: 400) }
        } else {
            if c.loadingDescription || !(c.longDescription ?? "").isEmpty {
                DescriptionCard(title: "Description", source: c.longDescription ?? "", loading: c.loadingDescription, startExpanded: true)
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

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).appFont(.subheadline).foregroundStyle(.secondary).frame(width: 92, alignment: .leading)
            Text(value).appFont(.subheadline).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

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
