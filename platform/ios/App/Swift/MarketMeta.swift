import Foundation

/// What the Installed tab knows about a Modrinth pack beyond the install record: its icon, summary, author and licence.
/// The install record is shared with the desktop launcher (`installed.rs`) and is not extended; this is a file of the
/// phone launcher's own, `marketplace/modrinth-meta.json`, filled when a pack is installed or seen in a search.
enum ModrinthMeta {
    struct Entry: Codable, Equatable {
        var title = "", icon = "", summary = "", author = "", license = ""
    }

    private static var path: String { (LauncherFile.root as NSString).appendingPathComponent("marketplace/modrinth-meta.json") }

    /// Everything kept, by Modrinth project id. An unreadable file is the same as none.
    static func all() -> [String: Entry] {
        guard let data = FileManager.default.contents(atPath: path),
              let entries = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return entries
    }

    /// The icon, only if it is on Modrinth's CDN over https (the same rule the search rows use).
    static func iconURL(_ e: Entry) -> URL? {
        guard let u = URL(string: e.icon), u.scheme == "https", u.host == "cdn.modrinth.com" else { return nil }
        return u
    }

    /// Keeps what these projects say. A field that comes back empty never wipes one already kept (the Installed tab's
    /// own stubs are empty). Writes only when something changed.
    static func remember(_ projects: [HZModrinthProject]) {
        var d = all()
        var changed = false
        for p in projects where !p.projectId.isEmpty {
            var e = d[p.projectId] ?? Entry()
            let old = e
            if !p.title.isEmpty { e.title = p.title }
            if let icon = p.iconURL, !icon.isEmpty { e.icon = icon }
            if !p.summary.isEmpty { e.summary = p.summary }
            if !p.author.isEmpty { e.author = p.author }
            if !p.license.isEmpty { e.license = p.license }
            if e != old || d[p.projectId] == nil { d[p.projectId] = e; changed = true }
        }
        if changed { write(d) }
    }

    static func forget(_ id: String) {
        var d = all()
        guard d.removeValue(forKey: id) != nil else { return }
        write(d)
    }

    private static func write(_ d: [String: Entry]) {
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(d) { try? data.write(to: URL(fileURLWithPath: path), options: .atomic) }
    }
}

/// Whether an installed version should be offered a newer one. Versions are not always semver ("1.2", "v3", "2024.05-fix"),
/// so: equal is no update; when both are plain dotted numbers (an optional leading "v"), only a bigger newest is an update;
/// otherwise a plain mismatch is, because the source lists the newest it has. Mirrored in tests/market_install_check.py.
enum VersionOrder {
    static func isUpdate(installed: String, newest: String) -> Bool {
        let a = installed.trimmingCharacters(in: .whitespaces), b = newest.trimmingCharacters(in: .whitespaces)
        if a.isEmpty || b.isEmpty || a == b { return false }
        if let x = numbers(a), let y = numbers(b) {
            for i in 0..<max(x.count, y.count) {
                let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
                if p != q { return q > p }
            }
            return false
        }
        return true
    }

    private static func numbers(_ s: String) -> [Int]? {
        var t = Substring(s)
        if t.first == "v" || t.first == "V" { t = t.dropFirst() }
        let parts = t.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var out: [Int] = []
        for p in parts { guard let n = Int(p), n >= 0 else { return nil }; out.append(n) }
        return out
    }
}
