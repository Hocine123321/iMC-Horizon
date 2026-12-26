import SwiftUI
import UIKit

/// The game download, kept alive for the whole app (not per screen), so leaving the page does not lose track of a
/// run in progress. The steps and the safety rules are the Objective-C HZDownloader's; this only drives and shows it.
/// The game files are prepared on the phone. Preparing them on a computer is the fallback, so it is brought up only when
/// that cannot be done: this build has no way to, or the last try failed.
enum PhonePrepare {
    static var possible: Bool { TablesPackPin.published && PhoneAssembler.available }
    static var failed: Bool { LauncherFile.flag("prepareFailed", default: false) }
    static func note(failed: Bool) { LauncherFile.set("prepareFailed", String(failed)) }
    static var suggestComputer: Bool { !possible || failed }
}

@MainActor
final class DownloadCenter: ObservableObject {
    static let shared = DownloadCenter()

    enum Phase { case idle, gate, looking, checking, downloading, fetchingPack, assembling, verifying, done, failed, cancelled }

    @Published var phase: Phase = .idle
    @Published var detail = ""
    @Published var fileLine = ""
    @Published var error: String? = nil
    @Published var refusal: String? = nil
    @Published var bytesDone: UInt64 = 0
    @Published var bytesTotal: UInt64 = 0
    @Published var filesDone = 0
    @Published var filesTotal = 0
    @Published var speed: String? = nil
    @Published var timeLeft: String? = nil
    /// 0...1 while the preparation runs its own steps (pack, assemble); nil while bytes are coming in.
    @Published var stepFraction: Double? = nil
    /// Set once the prepared files pass the check and there is room to ask: the bytes the files from Mojang hold.
    /// The page asks "Free up N?"; `freeUpNow()` removes them, `keepMojangFiles()` keeps them.
    @Published var offerFree: Int64? = nil
    /// True after the download folder was removed (by the player's yes, or without asking when space was low).
    @Published var mojangFilesRemoved = false
    /// What is on the phone, read from disk (so a restart does not forget it): the Mojang files are downloaded, and the prepared
    /// game files pass the launcher's check.
    @Published var downloaded = false
    @Published var prepared = false

    let version = GameVersion.minecraft
    private var downloader: HZDownloader?
    private var rate = HZDownloadRate()
    private var prepareTask: Task<Void, Never>?
    private var model: HZLauncherModel { HZLauncherModel.shared()! }

    /// The Prepare button: files are here, the game is not ready, nothing is running.
    var canPrepare: Bool { downloaded && !prepared && !busy }

    func refreshState() {
        guard !busy else { return }
        var problem: NSString?
        prepared = model.checkFiles(&problem) == .ready
        downloaded = DownloadedGame.isDownloaded(gameFolder: gameFolder, version: version)
    }

    /// The Prepare button: the steps the download runs by itself after the last file (tables pack, assemble, check), for files
    /// that are already here. No account check: nothing is downloaded from Mojang.
    func prepareNow() {
        guard canPrepare else { return }
        refusal = nil; error = nil
        UIApplication.shared.isIdleTimerDisabled = Prefs.shared.keepAwake
        if TablesPackPin.published && PhoneAssembler.available { prepare() } else { cannotPrepare() }
    }

    var busy: Bool { [.gate, .looking, .checking, .downloading, .fetchingPack, .assembling, .verifying].contains(phase) }
    var gameFolder: String { (model.root as NSString).appendingPathComponent("minecraft") }
    var fraction: Double { if let f = stepFraction { return f }; return bytesTotal > 0 ? min(1, Double(bytesDone) / Double(bytesTotal)) : 0 }

    func start() {
        guard !busy else { return }
        refusal = nil
        error = nil
        guard HZAccountStore.shared().account() != nil else {
            refusal = "Sign in first. Open Account and sign in with the Microsoft account that owns Minecraft: Java Edition."
            return
        }
        phase = .gate
        detail = "Asking Microsoft and Mojang that this account owns Minecraft: Java Edition."
        // A fresh answer when the services can be reached; offline, the last answer stands (HZMayDownload).
        HZAccountClient.shared().recheck { [weak self] reachable, owns, problem in
            Task { @MainActor in
                guard let self else { return }
                let now = HZAccountStore.shared().account()
                if !HZMayDownload(now != nil, now?.owns ?? false, reachable, owns) {
                    self.phase = .idle
                    if !reachable {
                        self.refusal = "Could not check your account and it has not passed before. Connect to the internet and try again."
                    } else if let problem {
                        self.refusal = "Could not confirm that this account owns Minecraft: Java Edition (\(problem)). Try again."
                    } else {
                        self.refusal = "This account does not own Minecraft: Java Edition, so the game cannot be downloaded."
                    }
                    Haptics.warning()
                    return
                }
                self.begin()
            }
        }
    }

    private func begin() {
        let d = HZDownloader(root: gameFolder, version: version)
        downloader = d
        phase = .looking
        bytesDone = 0; bytesTotal = 0; filesDone = 0; filesTotal = 0
        speed = nil; timeLeft = nil; fileLine = ""
        offerFree = nil; mojangFilesRemoved = false
        UIApplication.shared.isIdleTimerDisabled = Prefs.shared.keepAwake
        rate = HZDownloadRate()
        d.start { [weak self] p in
            Task { @MainActor in self?.apply(p) }
        }
    }

    func stop() {
        detail = "Stopping..."
        downloader?.cancel()
        prepareTask?.cancel()
    }

    private func apply(_ p: HZDownloadProgress) {
        // HZDownloadPhase: 0 idle, 1 looking, 2 checking, 3 downloading, 4 done, 5 failed, 6 cancelled
        switch p.phase.rawValue {
        case 1: phase = .looking; detail = p.message
        case 2: phase = .checking; detail = p.message
        case 3: phase = .downloading; detail = "Keep the app open. Stopping is safe: finished files are kept."; fileLine = p.message
        case 4:
            detail = p.message
            DownloadedGame.markDone(gameFolder: gameFolder, version: version)
            downloaded = true
            if TablesPackPin.published && PhoneAssembler.available { prepare() } else { cannotPrepare() }
        case 5: phase = .failed; error = p.error ?? "Unknown error."; finish(); Haptics.warning()
        case 6: phase = .cancelled; detail = p.message; finish()
        default: break
        }
        if p.bytesTotal > 0 {
            bytesDone = p.bytesDone; bytesTotal = p.bytesTotal
            filesDone = Int(p.filesDone); filesTotal = Int(p.filesTotal)
            // Speed and time left only while files are really coming in, and only once there is enough to be honest.
            if p.phase.rawValue == 3 {
                rate.noteBytes(p.bytesDone, at: ProcessInfo.processInfo.systemUptime)
                speed = rate.speedText()
                timeLeft = rate.timeLeftText(remaining: p.bytesTotal > p.bytesDone ? p.bytesTotal - p.bytesDone : 0)
            }
        }
    }

    /// After the game files are here: the tables pack, then the Rust stages, then the check. The folder only looks prepared
    /// when the last step wrote its manifest (horizon-prepare writes it last), so a stop or a kill leaves it unprepared.
    private func prepare() {
        stepFraction = 0
        prepareTask = Task { @MainActor in
            let pack = URL(fileURLWithPath: gameFolder).appendingPathComponent(TablesPackPin.fileName)
            defer { try? FileManager.default.removeItem(at: pack) }
            do {
                guard TablesPackPin.version == version else {
                    throw TablesPackError.versionMismatch(pack: TablesPackPin.version, app: version)
                }
                phase = .fetchingPack
                detail = "Downloading the tables for the game files."
                _ = try await TablesPack.fetch(to: pack) { f in Task { @MainActor in self.stepFraction = f } }
                try Task.checkCancellation()
                phase = .assembling
                stepFraction = 0
                detail = "Preparing the game files. Keep the app open."
                let free = LauncherState.freeSpace(at: LauncherFile.root)
                try await PhoneAssembler.run(gameFolder: gameFolder, serverJar: (gameFolder as NSString).appendingPathComponent("versions/\(version)/\(version)-server.jar"), pack: pack, resources: model.resources as String, freeBytes: free) { f, line in
                    Task { @MainActor in self.stepFraction = f; if !line.isEmpty { self.fileLine = line } }
                }
                try Task.checkCancellation()
                phase = .verifying
                detail = "Checking the prepared files."
                let report = await FilesVerification.shared.verified(resources: model.resources as String)
                guard let report, report.ok else {
                    throw TablesPackError.assembleFailed("The prepared game files did not pass the check. " + (report?.summary ?? ""))
                }
                phase = .done
                detail = "The game files are ready."
                prepared = true
                PhonePrepare.note(failed: false)
                finish(); Haptics.success()
                // Only here, after the prepared files passed the check: the game is ready without the download folder.
                switch FreeUpSpace.decide(enabled: Prefs.shared.freeUpAfterInstall,
                                          freeBytes: LauncherState.freeSpace(at: LauncherFile.root)) {
                case .keep: break
                case .ask:
                    let held = FreeUpSpace.size(gameFolder: gameFolder)
                    if held > 0 { offerFree = held }
                case .removeNow:
                    freeUp(because: "This phone is low on space")
                }
            } catch {
                // A stop reaches here as a CancellationError, or as a cancelled URLSession request.
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    phase = .cancelled; detail = "Stopped. Nothing was left half prepared."; finish(); refreshState()
                    return
                }
                // A download of the tables pack that failed says nothing about the phone; a failure past it does.
                if phase == .assembling || phase == .verifying { PhonePrepare.note(failed: true) }
                phase = .failed
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                finish(); Haptics.warning(); refreshState()
            }
        }
    }

    /// The player's yes to the offer.
    func freeUpNow() { offerFree = nil; freeUp(because: nil) }

    /// The player's no: the files stay, and the offer is not made again for this install.
    func keepMojangFiles() { offerFree = nil }

    /// Removes the download folder. The game is already prepared and checked, so a failure here only leaves the files in place.
    private func freeUp(because reason: String?) {
        var freeNote = ""
        StorageStore.shared.invalidate()
        do {
            let freed = try FreeUpSpace.remove(gameFolder: gameFolder)
            mojangFilesRemoved = true
            downloaded = false
            freeNote = (reason.map { $0 + ", so " } ?? "") + "the files downloaded from Mojang were removed (\(ByteText.string(freed)) freed). Repairing or updating the game downloads them again."
        } catch {
            freeNote = "The files downloaded from Mojang could not be removed: \(error.localizedDescription) The game is ready."
        }
        detail = "The game files are ready. " + freeNote.prefix(1).uppercased() + freeNote.dropFirst()
    }

    /// This build cannot prepare the downloaded files (no published tables pack, or no bridge). The files are here, but the game
    /// is not ready, so this says so instead of "finished".
    private func cannotPrepare() {
        phase = .failed
        error = "The game files were downloaded, but this build cannot prepare them on the phone. Update the app, or import a folder prepared on a computer (Game files)."
        finish(); Haptics.warning(); refreshState()
    }

    private func finish() {
        StorageStore.shared.invalidate()
        UIApplication.shared.isIdleTimerDisabled = false
        fileLine = ""; speed = nil; timeLeft = nil; stepFraction = nil
    }
}

struct DownloadPage: View {
    @ScaledMetric(relativeTo: .largeTitle) private var percentSize: CGFloat = 34
    @ObservedObject private var d = DownloadCenter.shared
    @Environment(\.brand) private var brand
    @Environment(\.brand2) private var brand2
    @State private var free: Int64 = 0

    var body: some View {
        Page("Download") {
            hero
            if d.busy && d.phase != .gate || d.bytesTotal > 0 { progressCard }
            if let why = d.refusal { notice(why) }
            actions
            if d.phase == .failed && PhonePrepare.suggestComputer {
                NavigationLink(destination: PrepareGuidePage()) {
                    Label("Prepare on a computer instead", systemImage: "desktopcomputer")
                        .appFont(.subheadline, .semibold).frame(maxWidth: .infinity, minHeight: 40)
                }
                .secondaryAction()
            }
            infoCard
        }
        .onAppear { free = LauncherState.freeSpace(at: LauncherFile.root); d.refreshState() }
        .alert("Free up \(ByteText.string(d.offerFree ?? 0))?", isPresented: Binding(get: { d.offerFree != nil }, set: { if !$0 { d.keepMojangFiles() } })) {
            Button("Free up space") { d.freeUpNow() }
            Button("Keep them", role: .cancel) { d.keepMojangFiles() }
        } message: {
            Text("The game is prepared and checked. The files downloaded from Mojang are only needed to repair or update it. If you remove them, repairing or updating downloads them again.")
        }
    }

    private var title: String {
        switch d.phase {
        case .idle: return d.prepared ? "The game files are ready" : d.downloaded ? "Downloaded, not prepared yet" : "Download Minecraft \(d.version)"
        case .gate: return "Checking your account..."
        case .looking: return "Preparing the download..."
        case .checking: return "Checking what is already here..."
        case .downloading: return "Downloading Minecraft \(d.version)"
        case .fetchingPack: return "Downloading the tables..."
        case .assembling: return "Preparing the game files..."
        case .verifying: return "Checking the game files..."
        case .done: return "Download finished"
        case .failed: return "The download stopped"
        case .cancelled: return "Stopped"
        }
    }

    private var subtitle: String {
        switch d.phase {
        case .idle:
            if d.prepared { return "Everything the game needs is on this phone." }
            if d.downloaded { return "The game is downloaded. Tap Prepare to make it playable on this phone." }
            return "The game files come straight from Mojang's servers to this phone. Your account must own Minecraft: Java Edition."
        case .failed: return (d.error ?? "") + "\n\nStart again to carry on: files that finished are kept."
        default: return d.detail
        }
    }

    private var hero: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(LinearGradient(colors: [brand, brand.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 76, height: 76)
                Image(systemName: icon).font(.system(size: 34, weight: .semibold)).foregroundStyle(.white)
            }
            Text(title).appFont(.title2, .bold, design: .rounded).multilineTextAlignment(.center)
            Text(subtitle).appFont(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(22).frame(maxWidth: .infinity)
        .glassCard(cornerRadius: 32, tint: brand.opacity(0.16))
    }

    private var icon: String {
        switch d.phase {
        case .done: return "checkmark"
        case .failed: return "exclamationmark"
        case .cancelled: return "pause.fill"
        case .idle: return d.prepared ? "checkmark" : d.downloaded ? "gearshape.2" : "arrow.down"
        case .assembling, .verifying: return "gearshape.2"
        default: return "arrow.down.circle"
        }
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Int((d.fraction * 100).rounded())) %").appFont(size: percentSize, .bold, design: .rounded).monospacedDigit()
                Spacer()
                if let speed = d.speed { Text(speed).appFont(.subheadline, .semibold).monospacedDigit() }
            }
            MixBar(fraction: d.fraction, height: 12)
            if d.stepFraction == nil { HStack {
                Text("\(ByteText.string(Int64(clamping: d.bytesDone))) of \(ByteText.string(Int64(clamping: d.bytesTotal)))")
                Spacer()
                if let left = d.timeLeft { Text(left) }
            }
            .appFont(.footnote).foregroundStyle(.secondary).monospacedDigit() }
            if d.filesTotal > 0 {
                Text("\(d.filesDone) of \(d.filesTotal) files").appFont(.footnote).foregroundStyle(.secondary)
            }
            if !d.fileLine.isEmpty {
                Text(d.fileLine).font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary).lineLimit(2)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 26)
    }

    private func notice(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: "exclamationmark.triangle.fill", tone: .warn, size: 36)
            Text(text).appFont(.subheadline).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22, tint: Palette.warn.opacity(0.18))
    }

    private var actions: some View {
        VStack(spacing: 12) {
            if d.canPrepare {
                Button { Haptics.tap(); d.prepareNow() } label: {
                    Text("Prepare").appFont(.headline).frame(maxWidth: .infinity, minHeight: 52)
                }
                .primaryAction().tint(brand).controlSize(.large)
            }
            if d.canPrepare || d.prepared && !d.busy {
                Button { Haptics.tap(); d.start() } label: {
                    Text(startTitle).appFont(.headline).frame(maxWidth: .infinity, minHeight: 46)
                }
                .secondaryAction().tint(brand2).disabled(d.busy)
            } else {
                Button { Haptics.tap(); d.start() } label: {
                    Text(startTitle).appFont(.headline).frame(maxWidth: .infinity, minHeight: 52)
                }
                .primaryAction().tint(brand).controlSize(.large).disabled(d.busy)
            }
            if d.busy && d.phase != .gate {
                Button(role: .cancel) { d.stop() } label: {
                    Text("Stop").appFont(.headline).frame(maxWidth: .infinity, minHeight: 46)
                }
                .secondaryAction().tint(brand2)
            }
        }
    }

    private var startTitle: String {
        switch d.phase {
        case .done: return d.mojangFilesRemoved ? "Download again" : "Check again"
        case .failed: return "Try again"
        case .cancelled: return "Continue"
        case .gate: return "Checking..."
        case .looking, .checking, .downloading: return "Downloading..."
        case .fetchingPack, .assembling, .verifying: return "Preparing..."
        case .idle: return d.downloaded || d.prepared ? "Download again" : "Download"
        }
    }

    private var infoCard: some View {
        GlassGroup {
            RowLabel(symbol: "arrow.down.to.line.circle.fill", tone: .brand, title: "Size", detail: "About 673 MB for the game itself.", chevron: false)
            Sep()
            RowLabel(symbol: "externaldrive.fill", tone: free > 2_500_000_000 ? .ok : .warn, title: "Free space",
                     detail: "\(ByteText.string(free)) free. The download needs about 2.5 GB while it works.", chevron: false)
            Sep()
            RowLabel(symbol: "wifi", tone: .brand, title: "Connection",
                     detail: "Use Wi-Fi. A stopped download carries on where it left off.", chevron: false)
            Sep()
            RowLabel(symbol: "checkmark.shield.fill", tone: .brand, title: "Checked on arrival",
                     detail: "Every file is verified against the size and SHA-1 Mojang lists before it is kept.", chevron: false)
        }
    }
}
