import SwiftUI
import UIKit

/// The "How to prepare the game files" page. The text is not in the app: it is `docs/PC_PREPARATION_GUIDE.md` from the
/// repository's main branch, fetched when the page opens, so a fix to the guide reaches every build without a release.
/// The last copy that arrived is kept on the phone and shown while the new one loads, and when the network is down.
@MainActor
final class PrepareGuide: ObservableObject {
    static let shared = PrepareGuide()

    /// The only address this page ever fetches, and the page it links to.
    static let source = URL(string: "https://raw.githubusercontent.com/Hocine123321/iMC-Horizon/main/docs/PC_PREPARATION_GUIDE.md")!
    static let page = URL(string: "https://github.com/Hocine123321/iMC-Horizon/blob/main/docs/PC_PREPARATION_GUIDE.md")!
    /// A guide is a few KB; anything much larger is not the guide.
    static let maxBytes = 256 * 1024

    @Published private(set) var text: String? = nil
    @Published private(set) var fetched: Date? = nil
    @Published private(set) var loading = false
    /// Set when the last fetch failed. With a kept copy the page still shows it; without one this is all there is.
    @Published private(set) var problem: String? = nil

    private var cachePath: String { (LauncherFile.root as NSString).appendingPathComponent("prepare-guide.md") }

    private init() { readKept() }

    private func readKept() {
        let fm = FileManager.default
        guard let data = fm.contents(atPath: cachePath), let s = Self.accept(data) else { return }
        text = s
        fetched = (try? fm.attributesOfItem(atPath: cachePath))?[.modificationDate] as? Date
    }

    /// The text of a fetched file, or nil when it is not a usable guide (empty, too big, not UTF-8, or an HTML page
    /// such as a proxy's login screen).
    nonisolated static func accept(_ data: Data) -> String? {
        guard !data.isEmpty, data.count <= maxBytes, let s = String(data: data, encoding: .utf8) else { return nil }
        let head = s.prefix(200).lowercased()
        if head.contains("<!doctype") || head.contains("<html") { return nil }
        guard s.contains("#") else { return nil }   // it is Markdown with at least one heading
        return s
    }

    /// Fetches now. A kept copy stays on screen the whole time; it is replaced only by a file that passes `accept`.
    func refresh() {
        guard !loading else { return }
        loading = true; problem = nil
        let request: URLRequest = {
            var r = URLRequest(url: Self.source)
            r.timeoutInterval = 15
            r.cachePolicy = .reloadIgnoringLocalCacheData
            r.setValue("iMC-Horizon-launcher", forHTTPHeaderField: "User-Agent")
            return r
        }()
        Task { [weak self] in
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                guard http.statusCode == 200 else {
                    throw NSError(domain: "guide", code: http.statusCode,
                                  userInfo: [NSLocalizedDescriptionKey: "GitHub answered \(http.statusCode)."])
                }
                guard let s = Self.accept(data) else {
                    throw NSError(domain: "guide", code: 0, userInfo: [NSLocalizedDescriptionKey: "What came back was not the guide."])
                }
                self?.keep(data, text: s)
            } catch {
                self?.fail((error as NSError).localizedDescription)
            }
        }
    }

    private func keep(_ data: Data, text s: String) {
        try? FileManager.default.createDirectory(atPath: LauncherFile.root, withIntermediateDirectories: true)
        try? data.write(to: URL(fileURLWithPath: cachePath), options: .atomic)
        text = s; fetched = Date(); loading = false; problem = nil
    }

    private func fail(_ why: String) {
        loading = false
        problem = why
    }
}

struct PrepareGuidePage: View {
    @ObservedObject private var guide = PrepareGuide.shared
    @Environment(\.brand) private var brand

    var body: some View {
        Page("How to prepare") {
            if let text = guide.text {
                statusLine
                VStack(alignment: .leading, spacing: 10) {
                    MarkdownView(blocks: MarkdownLite.parse(text))
                }
                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: 24)
            } else if guide.loading {
                HStack(spacing: 10) { ProgressView(); Text("Loading the guide...").foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
            } else {
                VStack(spacing: 10) {
                    IconTile(symbol: "wifi.exclamationmark", tone: .warn, size: 56)
                    Text("The guide could not be loaded").font(.system(.title3, design: .rounded).weight(.bold))
                    Text((guide.problem ?? "No connection.") + " It is read from GitHub when this page opens, so it needs a connection the first time.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    Button { Haptics.tap(); guide.refresh() } label: {
                        Label("Try again", systemImage: "arrow.clockwise").font(.headline).frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .primaryAction().tint(brand)
                }
                .padding(22).frame(maxWidth: .infinity)
                .glassCard(cornerRadius: 28)
            }
            Link(destination: PrepareGuide.page) {
                Label("Open on GitHub", systemImage: "arrow.up.right.square").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.bordered).tint(brand)
        }
        .onAppear { guide.refresh() }
        .refreshable { guide.refresh() }
    }

    /// Whether the text on screen is fresh, still loading, or the copy kept from before.
    @ViewBuilder private var statusLine: some View {
        if guide.loading {
            Label("Checking for a newer version of the guide...", systemImage: "arrow.triangle.2.circlepath")
                .font(.footnote).foregroundStyle(.secondary)
        } else if guide.problem != nil, let when = guide.fetched {
            Label("Offline. Showing the copy from \(when.formatted(date: .abbreviated, time: .shortened)).", systemImage: "wifi.slash")
                .font(.footnote).foregroundStyle(.secondary)
        } else if let when = guide.fetched {
            Label("From GitHub, \(when.formatted(date: .abbreviated, time: .shortened)).", systemImage: "checkmark.circle")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
