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
        var sizes: [StorageKind: Int64] = [:]
        let home = NSHomeDirectory() as NSString
        walk(root) { rel, bytes in sizes[StorageKind.of(rel), default: 0] += bytes }
        walk(Bundle.main.bundlePath) { _, bytes in sizes[.app, default: 0] += bytes }
        walk(home.appendingPathComponent("Library")) { rel, bytes in
            sizes[rel.hasPrefix("Caches/") ? .cache : .other, default: 0] += bytes
        }
        walk(NSTemporaryDirectory()) { _, bytes in sizes[.cache, default: 0] += bytes }
        return sizes
    }

    /// Every regular file under `folder` with the space it takes on disk. Links are not followed.
    private static func walk(_ folder: String, _ visit: (String, Int64) -> Void) {
        guard let en = FileManager.default.enumerator(atPath: folder) else { return }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        for case let rel as String in en {
            autoreleasepool {
                let url = URL(fileURLWithPath: (folder as NSString).appendingPathComponent(rel))
                guard let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true else { return }
                visit(rel, Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0))
            }
        }
    }
}

/// How much space the app uses and which parts are the biggest, laid out like iOS's iPhone Storage screen.
struct StoragePage: View {
    @State private var sizes: [StorageKind: Int64]? = nil
    @State private var free: Int64 = 0
    @State private var capacity: Int64 = 0

    private var rows: [(kind: StorageKind, bytes: Int64)] {
        (sizes ?? [:]).filter { $0.value > 0 }.map { (kind: $0.key, bytes: $0.value) }.sorted { $0.bytes > $1.bytes }
    }
    private var total: Int64 { rows.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        Page("Storage") {
            summary
            if !rows.isEmpty {
                GlassGroup {
                    ForEach(Array(rows.enumerated()), id: \.element.kind) { index, row in
                        if index > 0 { Sep(inset: 40) }
                        rowView(row.kind, row.bytes)
                    }
                }
            }
        }
        .onAppear { reload() }
        .refreshable { reload() }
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

    private func reload() {
        let root = LauncherFile.root
        free = LauncherState.freeSpace(at: root)
        capacity = ((try? FileManager.default.attributesOfFileSystem(forPath: root))?[.systemSize] as? NSNumber)?.int64Value ?? 0
        DispatchQueue.global(qos: .userInitiated).async {
            let measured = StorageMeter.measure(root: root)
            DispatchQueue.main.async { sizes = measured }
        }
    }
}
