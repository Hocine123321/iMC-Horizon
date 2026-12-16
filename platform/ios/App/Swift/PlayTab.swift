import SwiftUI

enum PlayRoute: Hashable { case download, files, account, diagnostics, updates, prepare }

/// The first tab: the state of the game, one big Play button, the way to the files, and what the phone has left.
struct PlayTab: View {
    @ObservedObject var state: LauncherState
    @Environment(\.brand) private var brand
    @Environment(\.brand2) private var brand2
    @Environment(\.blockStyle) private var blockStyle
    var open: (PlayRoute) -> Void

    @ObservedObject private var verify = FilesVerification.shared
    @ObservedObject private var updates = UpdateChecker.shared
    @State private var noticeShift = 0
    @State private var confirmPlay = false
    // The Update banner shows by itself when a newer release exists (UpdateChecker.swift).

    var body: some View {
        ScrollView {
            GlassStack(spacing: 18) {
                VStack(spacing: 16) {
                    header
                    heroCard
                    noticeSlot
                    HStack(spacing: 14) {
                        tile("Download", "arrow.down.circle.fill", Features.gameDownload ? "Get the game files from Mojang." : "Not available yet.", .brand, enabled: Features.gameDownload) { open(.download) }
                        tile("Game files", "folder.fill", "Import or check a prepared folder.", .brand) { open(.files) }
                    }
                    storageCard
                    footer
                }
                .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 40)
                .animation(Motion.smooth, value: filesCardShown)
            }
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .alert("Start the game?", isPresented: $confirmPlay) {
            Button(HZIsInProcessPlay() ? "Play" : "Close app and play") { state.play() }
            Button("Cancel", role: .cancel) { state.cancelPlay() }
        } message: {
            Text(playMessage)
        }
        .alert("Could not start", isPresented: $state.startFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The game could not be started. Check Game files, then try again.")
        }
    }

    /// The Play confirmation: what is wrong with the game files first, then what Play does.
    private var playMessage: String {
        var text = ""
        if let stale = verify.staleWarning {
            text += stale.kind == .outdated
                ? "Your game files are out of date, so the game may stop at the title screen. " + stale.summary + " "
                : "Your game files may be out of date, so the game may stop at the title screen. "
        }
        if verify.failed != nil { text += "Some game files look missing or changed, so the game may stop at the title screen. " }
        text += HZIsInProcessPlay() ? "The game loads now." : "iMC Horizon closes now. Open it again and the game starts."
        return text
    }

    // MARK: one notice at a time

    private enum Notice { case files, crash, stale, update }

    /// What wants attention, most urgent first: the game files, then a crash report, then a newer release.
    private var notices: [Notice] {
        var list: [Notice] = []
        if state.isReady, filesCardShown { list.append(.files) }
        if state.hasCrash { list.append(.crash) }
        if state.isReady, verify.staleWarning != nil { list.append(.stale) }
        if updates.hasUpdate { list.append(.update) }
        return list
    }

    /// Only the most urgent notice is drawn; a chip under it says how many more wait and shows the next on a tap.
    @ViewBuilder private var noticeSlot: some View {
        let list = notices
        if !list.isEmpty {
            VStack(spacing: 8) {
                switch list[noticeShift % list.count] {
                case .files: filesCard.transition(.opacity.combined(with: .scale(scale: 0.97)))
                case .crash: crashCard
                case .stale: staleCard
                case .update: UpdateBanner { open(.updates) }
                }
                if list.count > 1 {
                    Button { Haptics.select(); withAnimation(Motion.quick) { noticeShift += 1 } } label: {
                        Text("\(list.count - 1) more notice\(list.count == 2 ? "" : "s")")
                            .font(.footnote.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 6)
                            .glassCapsule(interactive: true)
                    }
                    .buttonStyle(.press)
                }
            }
        }
    }

    // MARK: pieces

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            BrandMark().frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text("MINECRAFT \(GameVersion.minecraft)  ·  JAVA")
                    .font(.caption.weight(.semibold)).tracking(1.4).foregroundStyle(.secondary)
                if blockStyle {
                    Text("iMC Horizon").font(.pixel(34, relativeTo: .largeTitle))
                } else {
                    Text("iMC Horizon").font(.system(.largeTitle, design: .rounded).weight(.bold))
                }
            }
            Spacer(minLength: 0)
            Button { Haptics.tap(); open(.account) } label: {
                Image(systemName: state.accountName == nil ? "person.crop.circle" : "person.crop.circle.fill")
                    .font(.title2).frame(width: 46, height: 46)
            }
            .secondaryAction().circleShape()
            .accessibilityLabel(state.accountName.map { "Account, signed in as \($0)" } ?? "Account, not signed in")
        }
    }

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Circle().fill(dotColor).frame(width: 12, height: 12)
                Text(title).font(blockStyle ? .pixel(24, relativeTo: .title3) : .title3.weight(.semibold))
            }
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            if state.isReady {
                Button { Haptics.tap(); tapPlay() } label: {
                    Label("Play", systemImage: "play.fill")
                        .font(.title2.weight(.bold)).frame(maxWidth: .infinity, minHeight: 58)
                }
                .primaryAction().tint(brand).controlSize(.large)
                Text(state.accountName.map { "Playing as \($0)" } ?? "Not signed in: the game starts offline.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Button { Haptics.tap(); open(.files) } label: {
                    Label("Import game files", systemImage: "square.and.arrow.down")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                }
                .primaryAction().tint(brand).controlSize(.large)
                // The steps for making the folder on a computer: read from GitHub, so they are never out of date.
                Button { Haptics.tap(); open(.prepare) } label: {
                    Label("How to prepare the files", systemImage: "questionmark.circle")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 40)
                }
                .secondaryAction()
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { if blockStyle { StoneChecker().clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)) } }
        .glassCard(cornerRadius: 32, tint: blockStyle ? nil : brand.opacity(0.22))
        .animation(Motion.smooth, value: state.isReady)
    }

    // MARK: game files verification

    /// The card is there while the files are being verified, when they failed, and when the last start did not finish.
    private var filesCardShown: Bool { verify.isRunning || verify.failed != nil || state.trouble != nil }

    private var filesCard: some View {
        let resources = HZLauncherModel.shared()!.resources as String
        return VStack(alignment: .leading, spacing: 12) {
            if case .running(let fraction, let name) = verify.phase {
                HStack(spacing: 14) {
                    IconTile(symbol: "checkmark.shield.fill", tone: .brand, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Checking your game files").font(.body.weight(.semibold))
                        Text("Once, the first time they are found. The game can start while this runs, but a missing file would stop it.")
                            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                ProgressView(value: fraction).tint(brand).animation(Motion.smooth, value: fraction)
                if !name.isEmpty { Text(name).font(.caption.monospaced()).foregroundStyle(.tertiary).lineLimit(1) }
            } else if let report = verify.failed {
                HStack(alignment: .top, spacing: 14) {
                    IconTile(symbol: "exclamationmark.triangle.fill", tone: .warn, size: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Some game files are missing").font(.body.weight(.semibold))
                        Text("The game waits at the title screen for a file it cannot find. Import the game files again to get them back.")
                            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(report.serious.prefix(4).enumerated()), id: \.offset) { _, p in
                        Text("• " + p.line).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if report.serious.count > 4 { Text("and \(report.serious.count - 4) more").font(.caption).foregroundStyle(.tertiary) }
                }
                HStack(spacing: 10) {
                    Button { Haptics.tap(); open(.files) } label: { Text("Import again").frame(maxWidth: .infinity) }.primaryAction()
                    Button { Haptics.tap(); verify.start(resources: resources) } label: { Text("Check again").frame(maxWidth: .infinity) }.secondaryAction()
                }
            } else if let trouble = state.trouble {
                let checked = verify.report
                HStack(alignment: .top, spacing: 14) {
                    IconTile(symbol: "questionmark.circle.fill", tone: .warn, size: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("The last start did not finish").font(.body.weight(.semibold))
                        Text(checked == nil
                             ? "The game \(trouble.ending) \(trouble.stoppedAt). A game file that did not get across is a common cause. Verify the game files to find out."
                             : "The game \(trouble.ending) \(trouble.stoppedAt), but every game file checked out. Try again; if it repeats, share the logs from Diagnostics.")
                            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 10) {
                    if checked == nil {
                        Button { Haptics.tap(); verify.start(resources: resources) } label: { Text("Verify game files").frame(maxWidth: .infinity) }.primaryAction()
                    } else {
                        Button { Haptics.tap(); open(.diagnostics) } label: { Text("Diagnostics").frame(maxWidth: .infinity) }.primaryAction()
                    }
                    Button { Haptics.tap(); state.dismissTrouble() } label: { Text("Not now").frame(maxWidth: .infinity) }.secondaryAction()
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 24, tint: Palette.warn.opacity(verify.isRunning ? 0 : 0.14))
        .animation(Motion.smooth, value: verify.phase)
    }

    /// Shown when the prepared folder was made by an older preparer than this build expects (or does not say), with what differs.
    @ViewBuilder private var staleCard: some View {
        if let stale = verify.staleWarning {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    IconTile(symbol: "arrow.triangle.2.circlepath", tone: .brand, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(stale.kind == .outdated ? "Your game files are out of date" : "Your game files may be out of date")
                            .font(.body.weight(.semibold))
                        Text(stale.summary + (onPhone
                             ? " Download the game files again to prepare them on this phone, or the game may stop at the title screen."
                             : " Prepare the folder again on your computer and import it, or the game may stop at the title screen."))
                            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 10) {
                    Button { Haptics.tap(); open(onPhone ? .download : .prepare) } label: {
                        Text(onPhone ? "Prepare again" : "How to prepare").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .primaryAction().tint(brand)
                    Button { Haptics.tap(); withAnimation(Motion.smooth) { verify.dismissStaleWarning() } } label: {
                        Text("Dismiss").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .secondaryAction()
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 24, tint: brand2.opacity(0.22), repeated: true)
        }
    }

    /// Whether the files can be made again on this phone (the tables pack is published and the bridge can assemble).
    private var onPhone: Bool { TablesPackPin.published && PhoneAssembler.available && Features.gameDownload }

    private var crashCard: some View {
        Button { Haptics.tap(); open(.diagnostics) } label: {
            HStack(spacing: 14) {
                IconTile(symbol: "exclamationmark.triangle.fill", tone: .brand, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("The game stopped unexpectedly").font(.body.weight(.semibold))
                    Text("There is a crash report. Open Diagnostics to read it or run a check.")
                        .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(16).frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .glassCard(cornerRadius: 24, tint: brand2.opacity(0.22), interactive: true, repeated: true)
    }

    /// A tile that opens a page. `enabled: false` greys it out and it does nothing (a feature that is written but not usable yet).
    private func tile(_ title: String, _ symbol: String, _ detail: String, _ tone: IconTile.Tone, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 12) {
                IconTile(symbol: symbol, tone: tone, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16).frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading).contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .glassCard(cornerRadius: 26, interactive: enabled, repeated: true)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityHint(enabled ? "" : Features.gameDownloadReason)
    }

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("On this phone").font(.headline)
            HStack(alignment: .top) {
                stat("Game files", state.isReady ? ByteText.string(state.resourceBytes) : "None")
                Divider().frame(height: 36)
                stat("Free space", ByteText.string(state.freeBytes))
            }
            // Enough room to download Minecraft and prepare it (the download plan says about 673 MB, and the
            // download needs room for the old and new copy while it works).
            let need: Int64 = 2_500_000_000
            if !state.isReady && Features.gameDownload {
                MixBar(fraction: min(1, Double(state.freeBytes) / Double(need)))
                Text(state.freeBytes >= need ? "Enough room to download the game."
                                             : "Downloading needs about \(ByteText.string(need)) free.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 26, repeated: true)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(.title3, design: .rounded).weight(.semibold))
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "?"
        return Text("Launcher \(version)  ·  Built on Horizon  ·  Not affiliated with Mojang or Microsoft")
            .font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center).padding(.top, 4)
    }

    private func tapPlay() {
        if Prefs.shared.confirmPlay || verify.staleWarning != nil { confirmPlay = true } else { state.play() }
    }

    // MARK: words

    private var dotColor: Color {
        switch state.files {
        case .ready: return Palette.ok
        case .damaged: return brand2
        case .missing: return Palette.warn
        case .checking: return .gray
        }
    }
    private var title: String {
        switch state.files {
        case .checking: return "Checking the game files"
        case .missing: return "No game files yet"
        case .damaged: return "Game files need attention"
        case .ready: return "Ready to play"
        }
    }
    private var detail: String {
        switch state.files {
        case .checking: return "One moment."
        case .missing: return Features.gameDownload ? "Download them from Mojang, or import a folder you prepared on a computer." : "Import a folder you prepared on a computer (Game files)."
        case .damaged(let why): return why + " Import them again."
        case .ready: return "Everything the game needs is on this phone."
        }
    }
}
