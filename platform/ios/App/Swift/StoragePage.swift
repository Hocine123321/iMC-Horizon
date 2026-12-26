import SwiftUI

/// The parts the Storage page splits the app's disk use into.
enum StorageKind: String, CaseIterable, Identifiable {
    case app, gameFiles, download, worlds, resourcePacks, shaderPacks, mods, screenshots, logs, cache, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .app: return "The app itself"
        case .gameFiles: return "Game files"
        case .download: return "Minecraft download"
        case .worlds: return "Worlds"
        case .resourcePacks: return "Resource packs"
        case .shaderPacks: return "Shader packs"
        case .mods: return "Mods"
        case .screenshots: return "Screenshots"
        case .logs: return "Logs and reports"
        case .cache: return "Cache"
        case .other: return "Settings and other"
        }
    }

    var detail: String {
        switch self {
        case .app: return "iMC Horizon as installed."
        case .gameFiles: return "The prepared game. Needed to play."
        case .download: return "Files from Mojang, only used to prepare the game. Safe to delete."
        case .worlds: return "Your singleplayer worlds."
        case .resourcePacks: return "Installed resource packs."
        case .shaderPacks: return "Installed shader packs."
        case .mods: return "Installed mods."
        case .screenshots: return "Pictures taken in the game."
        case .logs: return "Game logs, crash reports and past runs."
        case .cache: return "Temporary files. They come back when needed."
        case .other: return "Options, controls, accounts and everything else."
        }
    }

    var colour: Color {
        switch self {
        case .app: return .gray
        case .gameFiles: return .red
        case .download: return .orange
        case .worlds: return .green
        case .resourcePacks: return .yellow
        case .shaderPacks: return .purple
        case .mods: return .pink
        case .screenshots: return .teal
        case .logs: return .blue
        case .cache: return .cyan
        case .other: return .brown
        }
    }

    /// The folder (inside the Horizon folder) the row opens in the file manager, where there is one.
    var folder: String? {
        switch self {
        case .gameFiles: return "resources"
        case .download: return "minecraft"
        case .worlds: return "home/saves"
        case .resourcePacks: return "home/resourcepacks"
        case .shaderPacks: return "home/shaderpacks"
        case .mods: return "home/horizon-mods"
        case .screenshots: return "home/screenshots"
        case .logs: return "home/logs"
        default: return nil
        }
    }

    /// Which part a file belongs to, by its path inside the Horizon folder. Mirrored by tests/storage_rules.py.
    static func of(_ path: String) -> StorageKind {
        let parts = path.split(separator: "/").map(String.init)
        guard let first = parts.first else { return .other }
        switch first {
        case "resources", "resources.importing": return .gameFiles
        case "minecraft", "prepare": return .download
        case "runs", "bug-reports": return .logs
        case "marketplace": return .cache
        case "home":
            guard parts.count > 1 else { return .other }
            switch parts[1] {
            case "saves": return .worlds
            case "resourcepacks": return .resourcePacks
            case "shaderpacks": return .shaderPacks
            case "horizon-mods", "mods": return .mods
            case "screenshots": return .screenshots
            case "logs", "crash-reports": return .logs
            default: return .other
            }
        default:
            let report = first.hasPrefix("session-log") || first.hasPrefix("crash")
                || ["diagnostics.txt", "start-trouble.txt", "verify-report.json"].contains(first)
            return parts.count == 1 && report ? .logs : .other
        }
    }
}

/// Measures the app's disk use. Blocking: call it off the main thread.
enum StorageMeter {
    static func measure(root: String) -> [StorageKind: Int64] {
        let tally = Tally()
        let home = NSHomeDirectory() as NSString
        // One job for each top folder, run side by side: most of the files are under two or three of them.
        struct Job { let folder: String; let prefix: String; let kind: (String) -> StorageKind }
        var jobs: [Job] = []
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [] {
            jobs.append(Job(folder: (root as NSString).appendingPathComponent(name), prefix: name, kind: { StorageKind.of($0) }))
        }
        jobs.append(Job(folder: Bundle.main.bundlePath, prefix: "", kind: { _ in .app }))
        jobs.append(Job(folder: home.appendingPathComponent("Library"), prefix: "", kind: { $0.hasPrefix("Caches/") ? .cache : .other }))
        jobs.append(Job(folder: NSTemporaryDirectory(), prefix: "", kind: { _ in .cache }))
        DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
            let job = jobs[i]
            var found: [StorageKind: Int64] = [:]
            walk(job.folder, prefix: job.prefix) { rel, bytes in found[job.kind(rel), default: 0] += bytes }
            tally.add(found)
        }
        return tally.sizes
    }

    /// The jobs' sums, put together.
    private final class Tally: @unchecked Sendable {
        private(set) var sizes: [StorageKind: Int64] = [:]
        private let lock = NSLock()
        func add(_ found: [StorageKind: Int64]) {
            lock.lock(); defer { lock.unlock() }
            for (kind, bytes) in found { sizes[kind, default: 0] += bytes }
        }
    }

    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileSizeKey]

    /// Every regular file under `folder` (or `folder` itself when it is a file) with the space it takes on disk. Links
    /// are not followed. The sizes are asked for with the listing, which is much faster than one question per file.
    private static func walk(_ folder: String, prefix: String, _ visit: (String, Int64) -> Void) {
        let top = URL(fileURLWithPath: folder)
        guard let own = try? top.resourceValues(forKeys: keys) else { return }
        if own.isRegularFile == true { visit(prefix, Int64(own.totalFileAllocatedSize ?? own.fileSize ?? 0)); return }
        guard own.isDirectory == true,
              let en = FileManager.default.enumerator(at: top, includingPropertiesForKeys: Array(keys),
                                                      options: [.producesRelativePathURLs]) else { return }
        for case let url as URL in en {
            autoreleasepool {
                guard let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true else { return }
                let rel = prefix.isEmpty ? url.relativePath : prefix + "/" + url.relativePath
                visit(rel, Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0))
            }
        }
    }
}

/// The last measurement, kept for the run of the app: opening Storage again shows it at once. It is measured again when
/// pulled down, or after the app itself changed the files (`invalidate`).
final class StorageStore: ObservableObject {
    static let shared = StorageStore()
    @Published private(set) var sizes: [StorageKind: Int64]? = nil
    @Published private(set) var measuring = false
    private var stale = true
    private var again = false

    func invalidate() { stale = true }
    func measureIfNeeded() { if stale { measure() } }

    /// Main thread only.
    func measure() {
        if measuring { again = true; return }
        measuring = true; stale = false
        let root = LauncherFile.root
        DispatchQueue.global(qos: .userInitiated).async {
            let measured = StorageMeter.measure(root: root)
            DispatchQueue.main.async {
                self.sizes = measured
                self.measuring = false
                if self.again { self.again = false; self.measure() }
            }
        }
    }
}

/// How much space the app uses and which parts are the biggest, laid out like iOS's iPhone Storage screen.
struct StoragePage: View {
    @ObservedObject private var store = StorageStore.shared
    @State private var free: Int64 = 0
    @State private var capacity: Int64 = 0

    private var sizes: [StorageKind: Int64]? { store.sizes }
    private var rows: [(kind: StorageKind, bytes: Int64)] {
        (sizes ?? [:]).filter { $0.value > 0 }.map { (kind: $0.key, bytes: $0.value) }.sorted { $0.bytes > $1.bytes }
    }
    private var total: Int64 { rows.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        Page("Storage") {
            summary
            if sizes != nil {
                Text(store.measuring ? "Measuring again..." : "Pull down to measure again.")
                    .appFont(.footnote).foregroundStyle(.tertiary)
            }
            if !rows.isEmpty {
                GlassGroup {
                    ForEach(Array(rows.enumerated()), id: \.element.kind) { index, row in
                        if index > 0 { Sep(inset: 40) }
                        rowView(row.kind, row.bytes)
                    }
                }
            }
        }
        .onAppear { reload(again: false) }
        .refreshable { reload(again: true) }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("iMC Horizon").appFont(.title3, .semibold)
                Spacer(minLength: 8)
                Text(sizes == nil ? "Measuring..." : "\(ByteText.string(total)) used").appFont(.headline).foregroundStyle(.secondary)
            }
            bar
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(rows, id: \.kind) { row in
                    HStack(spacing: 6) {
                        Circle().fill(row.kind.colour).frame(width: 9, height: 9)
                        Text(row.kind.title).appFont(.caption).lineLimit(1)
                    }
                }
            }
            if capacity > 0 {
                Text("\(ByteText.string(free)) free of \(ByteText.string(capacity)) on this phone.")
                    .appFont(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 28)
        .accessibilityElement(children: .combine)
    }

    private var bar: some View {
        GeometryReader { geo in
            HStack(spacing: 1.5) {
                ForEach(rows, id: \.kind) { row in
                    Rectangle().fill(row.kind.colour)
                        .frame(width: max(1.5, geo.size.width * CGFloat(row.bytes) / CGFloat(max(1, total))))
                }
            }
            .frame(width: geo.size.width, alignment: .leading)
        }
        .frame(height: 22)
        .background(Color.primary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .accessibilityHidden(true)
    }

    @ViewBuilder private func rowView(_ kind: StorageKind, _ bytes: Int64) -> some View {
        let folder = kind.folder.flatMap { exists($0) ? $0 : nil }
        let content = HStack(spacing: 12) {
            Circle().fill(kind.colour).frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title).appFont(.body, .semibold).foregroundStyle(.primary)
                Text(kind.detail).appFont(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(ByteText.string(bytes)).appFont(.subheadline).foregroundStyle(.secondary)
            if folder != nil { Image(systemName: "chevron.right").appFont(.footnote, .semibold).foregroundStyle(.tertiary) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())

        if let folder {
            NavigationLink(value: FolderRoute(path: folder)) { content }.buttonStyle(.press)
        } else {
            content
        }
    }

    private func exists(_ folder: String) -> Bool {
        FileManager.default.fileExists(atPath: (LauncherFile.root as NSString).appendingPathComponent(folder))
    }

    private func reload(again: Bool) {
        let root = LauncherFile.root
        free = LauncherState.freeSpace(at: root)
        capacity = ((try? FileManager.default.attributesOfFileSystem(forPath: root))?[.systemSize] as? NSNumber)?.int64Value ?? 0
        if again { store.measure() } else { store.measureIfNeeded() }
    }
}
