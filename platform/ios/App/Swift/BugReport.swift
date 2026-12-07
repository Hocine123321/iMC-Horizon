import SwiftUI
import UIKit

/// Takes what identifies the person or the phone out of diagnostic text before it leaves the app.
/// Pure text work, so it runs anywhere.
enum Redactor {
    /// Patterns, in the order they run. The order matters: paths and UUIDs go before the long-token rule.
    private static let rules: [(NSRegularExpression, String)] = {
        let specs: [(String, String)] = [
            (#"/(?:private/)?var/mobile/[^\s"'<>]*"#, "<phone-path>"),
            (#"/Users/[^\s"'<>/]+"#, "/Users/<user>"),
            (#"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#, "<email>"),
            (#"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b"#, "<uuid>"),
            (#"\b[0-9a-fA-F]{32}\b"#, "<uuid>"),
            (#"\b\d{1,3}(?:\.\d{1,3}){3}(?::\d{1,5})?\b"#, "<ip>"),
            (#"\b(?:[0-9a-fA-F]{1,4}:){3,7}[0-9a-fA-F]{1,4}\b"#, "<ip6>"),
            (#"\b[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)+:\d{2,5}\b"#, "<server>"),
            (#"eyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+"#, "<token>"),
            (#"[A-Za-z0-9_\-+=]{40,}"#, "<token>"),
        ]
        return specs.compactMap { spec in (try? NSRegularExpression(pattern: spec.0)).map { ($0, spec.1) } }
    }()

    /// `names` are words that must not appear at all (the signed-in player's name, the phone's name).
    static func clean(_ text: String, names: [String]) -> String {
        var out = text
        for name in names where name.count >= 3 {
            out = out.replacingOccurrences(of: name, with: "<name>", options: [.caseInsensitive])
        }
        for (re, with) in rules {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: with)
        }
        return out
    }
}

/// A bug report: the GitHub issues page, and, if the person wants, a zip of diagnostics with the personal parts removed.
enum BugReport {
    static var newIssueBase: String { "https://github.com/\(UpdateChecker.repo)/issues/new" }

    /// The phone's model identifier ("iPhone14,5"). Not a name the person gave it.
    static var machine: String {
        var info = utsname()
        uname(&info)
        return withUnsafePointer(to: &info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }

    /// What goes at the foot of the issue: the build and the phone, nothing personal.
    static var environmentLines: String {
        let info = Bundle.main.infoDictionary
        let tag = (info?["HZBuildTag"] as? String) ?? "dev"
        let version = (info?["CFBundleShortVersionString"] as? String) ?? "?"
        let build = (info?["CFBundleVersion"] as? String) ?? "?"
        let commit = (info?["HZCommit"] as? String) ?? "local"
        let inProcess = HZLauncherModel.shared()?.inProcessPlay == true ? "on" : "off"
        return """
        App: iMC Horizon \(tag) (\(version), build \(build), commit \(commit))
        iOS: \(UIDevice.current.systemVersion)  Device: \(machine)
        Play without closing the app: \(inProcess)
        """
    }

    /// The GitHub "new issue" page with a short template filled in.
    static func newIssueURL() -> URL {
        let body = """
        **What happened**


        **What you expected**


        **How to make it happen again**


        ---
        \(environmentLines)
        (Drag the diagnostics zip here if you made one.)
        """
        var parts = URLComponents(string: newIssueBase)!
        parts.queryItems = [URLQueryItem(name: "title", value: ""), URLQueryItem(name: "body", value: body)]
        return parts.url ?? URL(string: newIssueBase)!
    }

    /// Folder the zips are kept in, inside the Horizon folder, so the Files app shows them.
    static var folder: URL {
        URL(fileURLWithPath: (HZLauncherModel.shared()!.root as String), isDirectory: true).appendingPathComponent("bug-reports", isDirectory: true)
    }

    /// Builds the zip: the app's diagnostic files with the personal parts removed, a note on the build and the phone, and a
    /// README that says what was done. Returns nil if it could not be made. Reads and writes files: call off the main thread.
    static func makeZip() -> URL? {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("iMC-bug-report", isDirectory: true)
        try? fm.removeItem(at: work)
        do { try fm.createDirectory(at: work, withIntermediateDirectories: true) } catch { return nil }
        defer { try? fm.removeItem(at: work) }

        var names: [String] = [UIDevice.current.name]
        if let player = HZAccountStore.shared().account()?.name { names.append(player) }

        var included: [String] = []
        let files = HZLauncherModel.shared()?.diagnosticFiles() ?? []
        for url in files {
            guard let data = try? Data(contentsOf: url) else { continue }
            // A long log is cut to its end, which is the part that explains the last run.
            let limit = 300_000
            let slice = data.count > limit ? data.suffix(limit) : data
            guard let text = String(data: slice, encoding: .utf8) ?? String(data: slice, encoding: .isoLatin1) else { continue }
            var name = url.lastPathComponent
            if included.contains(name) { name = "other-" + name }
            let cleaned = Redactor.clean(text, names: names)
            do { try cleaned.write(to: work.appendingPathComponent(name), atomically: true, encoding: .utf8) } catch { continue }
            included.append(name + (data.count > limit ? " (the last part)" : ""))
        }

        let about = """
        iMC Horizon bug report (made on the phone, \(Date()))

        \(environmentLines)

        Files in this zip (\(included.count)):
        \(included.map { "- " + $0 }.joined(separator: "\n"))

        Before they were put here, these were removed from every file: the signed-in player's name, the phone's name, email
        addresses, UUIDs, IP addresses, server addresses with a port, tokens and long keys, and the phone's folder paths.
        Worlds, screenshots, saves, the account file and passwords are never included. Open the files and read them before
        you post the zip: you decide whether to share it.
        """
        do { try about.write(to: work.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8) } catch { return nil }

        // A folder read with .forUploading comes back as a zip: the system's own zip, no library needed.
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        stamp.locale = Locale(identifier: "en_US_POSIX")
        let dest = folder.appendingPathComponent("iMC-bug-report-\(stamp.string(from: Date())).zip")
        var result: URL? = nil
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: work, options: .forUploading, error: &coordinationError) { zipped in
            try? fm.removeItem(at: dest)
            if (try? fm.copyItem(at: zipped, to: dest)) != nil { result = dest }
        }
        return result
    }
}

/// Settings > Report a bug.
struct ReportBugPage: View {
    @Environment(\.brand) private var brand
    @State private var attach = LauncherFile.flag("bugZip", default: true)
    @State private var working = false
    @State private var zip: ShareItem? = nil
    @State private var note: String? = nil

    var body: some View {
        Page("Report a bug") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Something wrong?").font(.headline)
                Text("This opens GitHub Issues with a short form, in your browser. You need a GitHub account to post there.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading).glassCard(cornerRadius: 24)

            GlassGroup {
                ToggleRow(symbol: "doc.zipper", title: "Make a diagnostics zip",
                          detail: "Optional. A zip of crash reports, logs and the start-up report, with your name, the phone's name, addresses and tokens taken out. It is saved in the Horizon folder (bug-reports) and the share sheet opens so you can save it or attach it to the issue. Off, only GitHub opens.",
                          isOn: Binding(get: { attach }, set: { attach = $0; LauncherFile.set("bugZip", String($0)) }))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("What the zip holds").font(.subheadline.weight(.semibold))
                Text("Crash reports, the game log (its last part), the session log (memory, heat, frame times) and the start-up report. Never worlds, screenshots, the account file or passwords. You can read it before posting, and you can cancel the share sheet to post without it.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)

            Button { start() } label: {
                HStack(spacing: 8) {
                    if working { ProgressView() }
                    Label(attach ? "Make the zip and open GitHub" : "Open GitHub Issues", systemImage: "ladybug.fill")
                        .font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 48)
            }
            .primaryAction()
            .disabled(working)

            if let note {
                Text(note).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
        }
        .sheet(item: $zip, onDismiss: { openGitHub() }) { ShareSheet(items: [$0.url]).ignoresSafeArea() }
    }

    private func start() {
        Haptics.tap()
        note = nil
        guard attach else { openGitHub(); return }
        working = true
        DispatchQueue.global(qos: .userInitiated).async {
            let url = BugReport.makeZip()
            DispatchQueue.main.async {
                working = false
                if let url {
                    note = "Saved as \(url.lastPathComponent) in the Horizon folder, bug-reports. GitHub opens after the share sheet closes."
                    zip = ShareItem(url: url)       // the sheet's dismissal opens GitHub
                } else {
                    note = "The zip could not be made. GitHub opens without it."
                    openGitHub()
                }
            }
        }
    }

    private func openGitHub() {
        UIApplication.shared.open(BugReport.newIssueURL())
    }
}
