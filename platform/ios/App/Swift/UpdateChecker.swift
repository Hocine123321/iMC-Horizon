import SwiftUI
import UIKit

/// One published release of the app (a GitHub release named v3.N).
struct AppRelease: Identifiable, Equatable {
    let tag: String
    let minor: Int
    let notes: String
    let page: URL
    let ipa: URL?
    let published: Date?
    /// "alpha" or "beta" for a build published as a test build, nil for a full release.
    let channel: String?
    var id: String { tag }
}

/// Looks at the repository's GitHub releases and says whether a newer one than this build exists, with what is new in it.
///
/// The app is not on the App Store, so an update is a new IPA that the person installs the way they installed this one; this
/// only tells them it exists and what changed. One plain GET to api.github.com (no account, no identifier of the phone) when
/// the launcher opens, at most every 15 minutes, and only when Settings > Game > Check for updates is on.
///
/// Versions: releases are v3.0, v3.1, ... (ios-app.yml). This build's own tag is `HZBuildTag` in Info.plist. A local or
/// unpublished build ("dev", "v3.N-dev") is never told it is out of date. A build from the old numbering (v67 and before)
/// is older than every v3.N.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()
    static let repo = "Hocine123321/iMC-Horizon"
    static var releasesPage: URL { URL(string: "https://github.com/\(repo)/releases")! }

    enum State: Equatable { case idle, checking, upToDate, available, devBuild, failed(String) }

    @Published private(set) var state: State = .idle
    /// Releases newer than this build, newest first (at most five).
    @Published private(set) var newer: [AppRelease] = []
    @Published private(set) var checkedAt: Date? = nil

    private var lastStart = Date.distantPast

    /// This build's tag as stamped by CI ("v3.1"), or "dev" for a local build.
    static var installedTag: String {
        ((Bundle.main.infoDictionary?["HZBuildTag"] as? String).flatMap { $0.isEmpty ? nil : $0 }) ?? "dev"
    }

    /// The minor number of this build: 1 for "v3.1", -1 for the old numbering ("v67"), nil for a build that is not a release.
    static var installedMinor: Int? { ReleaseParsing.minor(ofTag: installedTag, allowOld: true) }

    var hasUpdate: Bool { state == .available }

    /// Checks now. `force` is the Check now button: it ignores both the setting's silence and the 15 minute rest.
    func check(force: Bool = false) {
        if !force {
            guard Prefs.shared.checkUpdates else { return }
            if state == .checking { return }
            if state != .idle, Date().timeIntervalSince(lastStart) < 900 { return }
        } else if state == .checking {
            return
        }
        guard let installed = Self.installedMinor else {
            state = .devBuild
            newer = []
            return
        }
        lastStart = Date()
        state = .checking
        // A let, built in one go: the Task below must not capture a var.
        let request: URLRequest = {
            var r = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases?per_page=30")!)
            r.timeoutInterval = 15
            r.cachePolicy = .reloadIgnoringLocalCacheData
            r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            r.setValue("iMC-Horizon-launcher", forHTTPHeaderField: "User-Agent")
            return r
        }()
        // A Task made here runs on the main actor, so the state can be set straight from it.
        Task { [weak self] in
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                guard http.statusCode == 200 else {
                    throw NSError(domain: "update", code: http.statusCode,
                                  userInfo: [NSLocalizedDescriptionKey: http.statusCode == 403
                                             ? "GitHub is limiting requests from this network. Try again later."
                                             : "GitHub answered \(http.statusCode)."])
                }
                self?.finish(ReleaseParsing.parse(data), installed: installed)
            } catch {
                self?.state = .failed((error as NSError).localizedDescription)
                self?.checkedAt = Date()
            }
        }
    }

    private func finish(_ releases: [AppRelease], installed: Int) {
        // Test builds (alpha, beta) are offered only to a person who turned them on; everyone else sees full releases.
        let testBuilds = Prefs.shared.includeTestBuilds
        newer = Array(releases.filter { $0.minor > installed && (testBuilds || $0.channel == nil) }.prefix(5))
        state = newer.isEmpty ? .upToDate : .available
        checkedAt = Date()
    }
}

/// Reading a /releases answer. Pure, and outside the main actor, so it can run anywhere.
enum ReleaseParsing {
    /// The minor number of a tag: 1 for "v3.1"; -1 for the old numbering ("v67") when `allowOld`; nil otherwise.
    static func minor(ofTag tag: String, allowOld: Bool) -> Int? {
        if let m = firstGroup(#"^v3\.([0-9]+)$"#, in: tag), let n = Int(m) { return n }
        if allowOld, matches(#"^v[0-9]+$"#, tag) { return -1 }
        return nil
    }

    private static func matches(_ pattern: String, _ s: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return false }
        return re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    private static func firstGroup(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    /// The v3.N releases in the answer, newest first. Drafts and other tags are ignored.
    static func parse(_ data: Data) -> [AppRelease] {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        let iso = ISO8601DateFormatter()
        var out: [AppRelease] = []
        for item in list {
            if (item["draft"] as? Bool) == true { continue }
            guard let tag = item["tag_name"] as? String,
                  let minor = minor(ofTag: tag, allowOld: false),
                  let htmlURL = item["html_url"] as? String, let page = URL(string: htmlURL),
                  page.scheme == "https", page.host == "github.com" else { continue }
            var ipa: URL? = nil
            for asset in (item["assets"] as? [[String: Any]]) ?? [] {
                if let name = asset["name"] as? String, name.hasSuffix(".ipa"),
                   let u = (asset["browser_download_url"] as? String).flatMap({ URL(string: $0) }), u.scheme == "https" {
                    ipa = u
                    break
                }
            }
            // A prerelease is a test build: "alpha" unless its title says beta. A full release has no channel.
            var channel: String? = nil
            if (item["prerelease"] as? Bool) == true {
                let title = ((item["name"] as? String) ?? "").lowercased()
                channel = title.contains("beta") ? "beta" : "alpha"
            }
            out.append(AppRelease(tag: tag, minor: minor, notes: (item["body"] as? String) ?? "", page: page, ipa: ipa,
                                  published: (item["published_at"] as? String).flatMap { iso.date(from: $0) },
                                  channel: channel))
        }
        return out.sorted { $0.minor > $1.minor }
    }

    /// The release notes without the lines CI adds for the install and the commit, which the app says in its own words.
    static func whatsNew(_ notes: String) -> String {
        let drop = ["Unsigned IPA", "Commit ", "What's new"]
        let kept = notes.components(separatedBy: "\n").filter { line in
            !drop.contains(where: { line.hasPrefix($0) })
        }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - The page

/// Settings > Updates, and where the Play tab's banner leads.
struct UpdatePage: View {
    @ObservedObject private var checker = UpdateChecker.shared
    @ObservedObject private var prefs = Prefs.shared
    @Environment(\.brand) private var brand

    var body: some View {
        Page("Updates") {
            statusCard
            ForEach(checker.newer) { release in releaseCard(release) }
            if checker.hasUpdate {
                Text("iMC Horizon is not on the App Store. Download the new IPA from its release page and install it the same way as this one (AltStore, SideStore, Sideloadly or similar). Your worlds and settings stay in the Horizon folder.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            SectionLabel("Settings")
            GlassGroup {
                ToggleRow(symbol: "arrow.down.app.fill", title: "Check for updates",
                          detail: "Asks GitHub for new versions when the launcher opens. Nothing about you is sent.",
                          isOn: $prefs.checkUpdates)
                Sep()
                ToggleRow(symbol: "testtube.2", title: "Include beta and alpha builds",
                          detail: "Test builds can break the game. Leave this off to be offered only full releases.",
                          isOn: $prefs.includeTestBuilds)
            }
            Button { Haptics.tap(); checker.check(force: true) } label: {
                Label("Check now", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
            }
            .secondaryAction()
            .disabled(checker.state == .checking)
        }
        .onAppear { checker.check() }
    }

    private var installed: String {
        let v = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "?"
        return "\(UpdateChecker.installedTag)  ·  \(v)"
    }

    private var statusCard: some View {
        HStack(spacing: 14) {
            IconTile(symbol: statusSymbol, tone: statusTone, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(statusTitle).font(.headline)
                Text(statusDetail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if checker.state == .checking { ProgressView() }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 24)
    }

    private var statusSymbol: String {
        switch checker.state {
        case .available: return "arrow.down.app.fill"
        case .upToDate: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        default: return "arrow.triangle.2.circlepath"
        }
    }

    private var statusTone: IconTile.Tone {
        switch checker.state {
        case .available: return .brand
        case .upToDate: return .ok
        case .failed: return .warn
        default: return .neutral
        }
    }

    private var statusTitle: String {
        switch checker.state {
        case .idle: return Prefs.shared.checkUpdates ? "Not checked yet" : "Update checks are off"
        case .checking: return "Checking..."
        case .upToDate: return "You are up to date"
        case .available: return "\(checker.newer.first?.tag ?? "A new version") is available"
        case .devBuild: return "A development build"
        case .failed: return "Could not check"
        }
    }

    private var statusDetail: String {
        switch checker.state {
        case .idle: return "Installed: \(installed). The launcher asks GitHub's releases for a newer one when it opens."
        case .checking: return "Installed: \(installed)."
        case .upToDate:
            let when = checker.checkedAt.map { " Checked \(DiagFiles.ago($0))." } ?? ""
            return "Installed: \(installed)." + when
        case .available: return "Installed: \(installed). What is new is below."
        case .devBuild: return "This build is not a published release (\(UpdateChecker.installedTag)), so it is never compared with the releases."
        case .failed(let why): return why
        }
    }

    private func releaseCard(_ r: AppRelease) -> some View {
        let notes = ReleaseParsing.whatsNew(r.notes)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(r.tag).font(.title3.weight(.bold))
                if let c = r.channel {
                    Text(c.uppercased()).font(.caption2.weight(.bold)).padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Capsule().fill(Color.orange.opacity(0.25))).foregroundStyle(.orange)
                }
                Spacer(minLength: 8)
                if let d = r.published { Text(d, style: .date).font(.caption).foregroundStyle(.secondary) }
            }
            Text("What's new").font(.subheadline.weight(.semibold))
            if notes.isEmpty {
                Text("This release has no notes.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                MarkdownView(blocks: MarkdownLite.parse(notes))
            }
            HStack(spacing: 10) {
                Button { Haptics.tap(); UIApplication.shared.open(r.page) } label: {
                    Label("Release page", systemImage: "safari").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 40)
                }
                .secondaryAction()
                if let ipa = r.ipa {
                    Button { Haptics.tap(); UIApplication.shared.open(ipa) } label: {
                        Label("Get the IPA", systemImage: "arrow.down.circle.fill").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .primaryAction()
                }
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 24)
    }
}

/// The Play tab's notice that a newer release exists. Shown only then.
struct UpdateBanner: View {
    @ObservedObject private var checker = UpdateChecker.shared
    var open: () -> Void

    var body: some View {
        if checker.hasUpdate, let latest = checker.newer.first {
            Button { Haptics.tap(); open() } label: {
                HStack(spacing: 14) {
                    IconTile(symbol: "arrow.down.app.fill", tone: .brand, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Update \(latest.tag) is available").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        Text("Tap to see what's new.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: 22, interactive: true)
            }
            .buttonStyle(.press)
        }
    }
}
