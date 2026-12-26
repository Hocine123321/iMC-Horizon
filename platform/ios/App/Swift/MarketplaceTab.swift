import SwiftUI
import UIKit

// MARK: - Rows

/// How far Update all has got, and afterwards how it went.
struct UpdateRun: Equatable {
    var total: Int
    var done = 0            // packs dealt with, updated or not
    var updated = 0
    var name = ""
    var fraction = 0.0      // of the download in progress
    var failed: [String] = []
    var stopped = false
    var finished = false
}

struct MarketRow: Identifiable, Hashable {
    enum State { case get, installed, update, unavailable }
    enum Payload { case horizon(HZMarketProject), modrinth(HZModrinthProject) }

    let id: String
    let title: String
    let kind: String
    let source: String
    let summary: String
    var state: State
    var stateText: String
    var iconURL: URL?
    let payload: Payload

    static func == (a: MarketRow, b: MarketRow) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

enum MarketKind {
    static func symbol(_ kind: String) -> String {
        switch kind {
        case "resourcepack": return "paintpalette.fill"
        case "mod": return "puzzlepiece.extension.fill"
        case "native-mod": return "cpu.fill"
        case "shader", "shaderpack": return "sun.max.fill"
        case "modpack": return "shippingbox.fill"
        case "datapack": return "doc.zipper"
        default: return "cube.fill"
        }
    }
    static func tone(_ kind: String) -> IconTile.Tone {
        switch kind {
        case "resourcepack": return .brand
        case "mod", "modpack": return .brand
        case "shader", "shaderpack": return .warn
        case "datapack": return .ok
        default: return .neutral
        }
    }
    static func name(_ kind: String) -> String {
        switch kind {
        case "mod": return "Mod"
        case "native-mod": return "Native mod"
        case "resourcepack": return "Resource pack"
        case "shader": return "Shader"
        case "modpack": return "Modpack"
        case "shaderpack": return "Shader pack"
        case "datapack": return "Data pack"
        default: return kind
        }
    }
}

// MARK: - The list's controller

@MainActor
final class MarketController: ObservableObject {
    enum Tab: Int, CaseIterable, Identifiable {
        case packs, modrinth, mods, shaders, all, installed
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .packs: return "Resource packs"
            case .modrinth: return "Modrinth"
            case .mods: return "Mods"
            case .shaders: return "Shaders"
            case .all: return "Everything"
            case .installed: return "Installed"
            }
        }
    }

    /// How the list is ordered. "Default" is Modrinth's own (relevance for a search, downloads for none); the registry's
    /// tabs only have Most downloaded and Name. Kept in launcher.txt as `market.sort`.
    enum Sort: String, CaseIterable, Identifiable {
        case automatic, downloads, newest, updated, follows, name
        var id: String { rawValue }
        var title: String {
            switch self {
            case .automatic: return "Default"
            case .downloads: return "Most downloaded"
            case .newest: return "Newest"
            case .updated: return "Recently updated"
            case .follows: return "Most followed"
            case .name: return "Name (A-Z)"
            }
        }
    }
    static let modrinthSorts: [Sort] = [.automatic, .downloads, .newest, .updated, .follows]
    static let localSorts: [Sort] = [.downloads, .name]
    /// The categories Modrinth lists for resource packs, for its filter menu.
    static let modrinthCategories = ["vanilla-like", "realistic", "simplistic", "themed", "decoration", "combat", "cursed", "modded", "tweaks", "utility",
                                     "blocks", "entities", "environment", "equipment", "fonts", "gui", "items", "audio", "locale", "models", "core-shaders",
                                     "8x-", "16x", "32x", "48x", "64x", "128x", "256x", "512x+"]

    @Published private(set) var sort: Sort = Sort(rawValue: LauncherFile.get("market.sort") ?? "") ?? .automatic
    @Published private(set) var category: String? = nil
    @Published private(set) var localCategories: [String] = []

    /// The order in effect on this tab (a sort the tab does not have counts as its first one).
    var effectiveSort: Sort {
        let options = tab == .modrinth ? Self.modrinthSorts : Self.localSorts
        return options.contains(sort) ? sort : options[0]
    }
    var sortOptions: [Sort] { tab == .modrinth ? Self.modrinthSorts : Self.localSorts }
    var categoryOptions: [String] { tab == .modrinth ? Self.modrinthCategories : localCategories }

    func setSort(_ s: Sort) {
        guard s != sort else { return }
        sort = s
        LauncherFile.set("market.sort", s.rawValue)
        page = 0
        if tab == .modrinth { searchModrinth(force: true) } else { refilter() }
    }

    func setCategory(_ c: String?) {
        guard c != category else { return }
        category = c
        page = 0
        if tab == .modrinth { searchModrinth(force: true) } else { refilter() }
    }

    static func categoryTitle(_ c: String) -> String {
        switch c {
        case "8x-": return "8x or smaller"
        case "512x+": return "512x or larger"
        case "core-shaders": return "Core shaders"
        case "gui": return "GUI"
        default: return c.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }
    private var modrinthSortName: String? {
        let s = effectiveSort
        return s == .automatic || s == .name ? nil : s.rawValue
    }
    private var searchKey: String { "\(modrinthSortName ?? "")|\(category ?? "")" }
    private var modrinthKeyLoaded = ""

    /// Modrinth is the front of the page (it only has resource packs, the kind that works best with Horizon); with its switch off,
    /// the registry's resource packs are.
    @Published var tab: Tab = Prefs.shared.useModrinth ? .modrinth : .packs
    @Published var query = ""
    @Published private(set) var rows: [MarketRow] = []
    @Published private(set) var tabs: [Tab] = [.modrinth, .packs, .installed]
    @Published private(set) var banner: String? = nil
    @Published private(set) var loading = false
    @Published private(set) var loadingModrinth = false
    @Published private(set) var modrinthError: String? = nil
    @Published private(set) var modrinthTotal = 0
    /// The page being shown, from 0. Modrinth's pages are 30 results fetched from its server; the other tabs are cut here.
    @Published private(set) var page = 0
    @Published private(set) var localCount = 0
    /// Newest version number of each installed Modrinth pack, looked up when the Installed tab opens (not kept between runs).
    @Published private(set) var modrinthNewest: [String: String] = [:]
    private var modrinthCheckedAt: Date? = nil
    /// Every installed pack with a newer version, whatever the Installed tab's page, search or category shows.
    @Published private(set) var updates: [MarketRow] = []
    @Published private(set) var checkingUpdates = false
    /// Update all, while it runs and until its result is put away.
    @Published private(set) var updateRun: UpdateRun? = nil
    private var updatingJob: MarketDetailController? = nil
    private var stopAsked = false
    static let localPageSize = 25
    static let modrinthPageSize = 30
    private(set) var index: HZMarketIndex? = nil

    let game = GameVersion.minecraft
    private var modrinthHits: [HZModrinthProject] = []
    private var modrinthQuery: String? = nil
    private var modrinthPageLoaded = 0
    private var modrinthPending = false
    private var searchTask: Task<Void, Never>? = nil
    private let client: HZMarketClient
    private let modrinth = HZModrinthClient()

    private var model: HZLauncherModel { HZLauncherModel.shared()! }
    private func installer() -> HZMarketInstaller { HZMarketInstaller(home: model.home) }

    init() {
        let dir = (HZLauncherModel.shared()!.root as NSString).appendingPathComponent("marketplace")
        client = HZMarketClient(cacheDirectory: dir)
        rebuildTabs()
        load(force: false)
    }

    // MARK: tabs

    func rebuildTabs() {
        let p = Prefs.shared
        var t: [Tab] = p.useModrinth ? [.modrinth, .packs] : [.packs]
        if p.showMods { t.append(.mods) }
        if p.showShaders { t.append(.shaders) }
        if p.showOtherKinds { t.append(.all) }
        t.append(.installed)
        tabs = t
        if !t.contains(tab) { tab = t[0] }
        if tab == .modrinth && modrinthHits.isEmpty { searchModrinth(force: false) }
        if tab == .installed { checkModrinthUpdates() }
        refilter()
    }

    func select(_ t: Tab) {
        guard t != tab else { return }
        if (t == .modrinth) != (tab == .modrinth) { category = nil }   // the two sources name their categories differently
        tab = t
        page = 0
        if t == .modrinth && modrinthHits.isEmpty { searchModrinth(force: false) }
        if t == .installed { checkModrinthUpdates() }
        refilter()
    }

    // MARK: updates

    /// Asks Modrinth for the newest version of each installed Modrinth pack, one after another, at most every ten
    /// minutes. A pack whose lookup fails is simply not marked.
    func checkModrinthUpdates() {
        guard Prefs.shared.useModrinth else { return }
        if let at = modrinthCheckedAt, Date().timeIntervalSince(at) < 600 { return }
        let ids = installer().installed().filter { $0.source == "modrinth" }.map { $0.projectId }
        guard !ids.isEmpty else { return }
        modrinthCheckedAt = Date()
        checkingUpdates = true
        Task { [weak self] in
            defer { self?.checkingUpdates = false }
            for id in ids {
                guard let self else { return }
                let stub = HZModrinthProject(); stub.projectId = id; stub.slug = id; stub.title = id; stub.summary = ""; stub.author = ""; stub.license = ""
                let number: String? = await withCheckedContinuation { cont in
                    self.modrinth.newestVersion(of: stub) { v, _ in
                        cont.resume(returning: v.map { $0.number.isEmpty ? $0.versionId : $0.number })
                    }
                }
                if let number { self.modrinthNewest[id] = number; self.refilter() }
            }
        }
    }

    /// Installs every pack that has an update, one after another, with the same checks as the project page. A pack that
    /// fails is noted and the rest carry on.
    func updateAll() {
        guard updateRun?.finished != false else { return }
        let todo = updates
        guard !todo.isEmpty else { return }
        stopAsked = false
        updateRun = UpdateRun(total: todo.count)
        Task { [weak self] in
            for row in todo {
                guard let self, !self.stopAsked else { break }
                self.updateRun?.name = row.title
                self.updateRun?.fraction = 0
                let job = MarketDetailController(row: row, index: self.index)
                self.updatingJob = job
                await job.lookUp()
                if self.stopAsked { break }
                if job.canInstall {
                    job.install()
                    // Stop cancels the download, not this task: a cancelled task would not sleep here.
                    while job.busy {
                        self.updateRun?.fraction = job.progress
                        try? await Task.sleep(nanoseconds: 200_000_000)
                    }
                    if job.statusIsError {
                        if self.stopAsked { break }
                        self.updateRun?.failed.append("\(row.title): \(job.status ?? "it could not be installed.")")
                    } else {
                        self.updateRun?.updated += 1
                    }
                } else {
                    self.updateRun?.failed.append("\(row.title): \(job.refusal ?? "no newer version can be installed.")")
                }
                self.updateRun?.done += 1
                self.refilter()
            }
            guard let self else { return }
            self.updatingJob = nil
            self.updateRun?.stopped = self.stopAsked
            self.updateRun?.finished = true
            self.refilter()
        }
    }

    func stopUpdates() {
        stopAsked = true
        updatingJob?.onDisappear()      // cancels a download in progress
    }

    func dismissUpdateRun() { updateRun = nil }

    private func updatable(_ inst: HZMarketInstaller) -> [MarketRow] {
        var list = (index?.projects ?? []).filter { inst.installedEntry(project: $0.projectId) != nil }.map { row($0, inst) }
        let kept = ModrinthMeta.all()
        list += inst.installed().filter { $0.source == "modrinth" }.map { installedRow($0, kept) }
        return list.filter { $0.state == .update }
    }

    /// A Modrinth pack that is on the phone, from the app's own record of it.
    private func installedRow(_ e: HZInstalledEntry, _ kept: [String: ModrinthMeta.Entry]) -> MarketRow {
        let meta = kept[e.projectId] ?? ModrinthMeta.Entry()
        let mp = HZModrinthProject()
        mp.projectId = e.projectId; mp.title = e.title; mp.slug = e.projectId
        mp.summary = meta.summary; mp.author = meta.author; mp.license = meta.license
        mp.iconURL = meta.icon.isEmpty ? nil : meta.icon
        let newer = modrinthNewest[e.projectId].map { VersionOrder.isUpdate(installed: e.version, newest: $0) } ?? false
        return MarketRow(id: "m:" + e.projectId, title: e.title, kind: "resourcepack", source: "Modrinth", summary: meta.summary,
                         state: newer ? .update : .installed,
                         stateText: newer ? "Update" : (e.version.isEmpty ? "Installed" : "v" + e.version),
                         iconURL: ModrinthMeta.iconURL(meta), payload: .modrinth(mp))
    }

    // MARK: pages

    var pageCount: Int {
        if tab == .modrinth { return max(1, Int((Double(modrinthTotal) / Double(Self.modrinthPageSize)).rounded(.up))) }
        return max(1, Int((Double(localCount) / Double(Self.localPageSize)).rounded(.up)))
    }

    func goTo(_ p: Int) {
        let target = min(max(0, p), pageCount - 1)
        guard target != page else { return }
        page = target
        if tab == .modrinth { searchModrinth(force: true) } else { refilter() }
    }

    // MARK: loading

    func load(force: Bool) {
        guard !loading else { return }
        loading = true
        refilter()
        client.load(force: force) { [weak self] r in
            Task { @MainActor in
                guard let self else { return }
                self.loading = false
                if let idx = r.index {
                    self.index = idx
                    if r.source.rawValue == 2 {   // HZMarketOffline
                        let when = r.fetched.map { DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short) } ?? ""
                        self.banner = "Offline. Showing the copy from \(when)."
                    } else { self.banner = nil }
                } else {
                    self.index = nil
                    self.banner = r.error ?? "The Marketplace could not be loaded."
                }
                self.refilter()
            }
        }
    }

    func reload() {
        load(force: true)
        if tab == .modrinth { searchModrinth(force: true) }
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Searches Modrinth for what is typed. If a search is already running, the newer text is searched as soon as it
    /// returns (an answer for older text is never shown), so typing quickly cannot leave stale results.
    func searchModrinth(force: Bool) {
        guard Prefs.shared.useModrinth else { return }
        let q = trimmedQuery, wantedPage = page
        if loadingModrinth { modrinthPending = true; return }
        let key = searchKey
        if !force && q == (modrinthQuery ?? "") && wantedPage == modrinthPageLoaded && key == modrinthKeyLoaded && !modrinthHits.isEmpty { return }
        loadingModrinth = true; modrinthError = nil; modrinthQuery = q; modrinthPageLoaded = wantedPage; modrinthKeyLoaded = key; modrinthPending = false
        refilter()
        modrinth.searchText(q, offset: UInt(wantedPage * Self.modrinthPageSize), sort: modrinthSortName, category: category) { [weak self] projects, total, error in
            Task { @MainActor in
                guard let self else { return }
                self.loadingModrinth = false
                let stale = q != self.trimmedQuery || wantedPage != self.page || key != self.searchKey
                if !stale {
                    self.modrinthHits = projects ?? []
                    // A pack installed before this was kept: its icon and text are here now.
                    let inst = self.installer()
                    ModrinthMeta.remember(self.modrinthHits.filter { inst.installedEntry(modrinth: $0.projectId) != nil })
                    self.modrinthTotal = Int(total)
                    self.modrinthError = error
                }
                if stale || self.modrinthPending { self.modrinthPending = false; self.searchModrinth(force: false); return }
                self.refilter()
            }
        }
    }

    /// Modrinth is searched on its server, a moment after typing stops.
    func queryChanged() {
        page = 0
        if tab == .modrinth {
            searchTask?.cancel()
            searchTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                self?.searchModrinth(force: false)
            }
        }
        refilter()
    }

    // MARK: rows

    private func iconURL(registry: String?) -> URL? {
        guard let s = registry, !s.isEmpty, HZMarketIndex.isRegistryImageURL(s) else { return nil }
        return URL(string: s)
    }

    private func iconURL(modrinth s: String?) -> URL? {
        guard let s, let u = URL(string: s), u.scheme == "https", u.host == "cdn.modrinth.com" else { return nil }
        return u
    }

    private func row(_ p: HZMarketProject, _ inst: HZMarketInstaller) -> MarketRow {
        let have = inst.installedEntry(project: p.projectId)
        let v = index?.installableVersion(of: p, game: game)
        let refusal: String? = (v != nil && index != nil) ? HZMarketInstaller.refusal(for: p, version: v!, index: index!) : "No version for \(game)"
        var state = MarketRow.State.unavailable
        var text = ""
        if let have {
            state = .installed
            text = have.version.isEmpty ? "Installed" : "v" + have.version
            if refusal == nil, let v, VersionOrder.isUpdate(installed: have.version, newest: v.version) { state = .update; text = "Update" }
        } else if refusal == nil {
            state = .get; text = "Get"
        } else {
            text = p.support.rawValue == 1 ? "Desktop only" : ((p.key ?? "").isEmpty ? "Unavailable" : "Signed")
        }
        return MarketRow(id: "h:" + p.projectId, title: p.name, kind: p.kind, source: "Horizon", summary: p.summary,
                         state: state, stateText: text, iconURL: iconURL(registry: p.icon), payload: .horizon(p))
    }

    private func row(_ p: HZModrinthProject, _ inst: HZMarketInstaller) -> MarketRow {
        let have = inst.installedEntry(modrinth: p.projectId)
        var state = MarketRow.State.get
        var text = "Get"
        if let have {
            state = .installed; text = have.version.isEmpty ? "Installed" : "v" + have.version
            if let newest = modrinthNewest[p.projectId], VersionOrder.isUpdate(installed: have.version, newest: newest) { state = .update; text = "Update" }
        }
        return MarketRow(id: "m:" + p.projectId, title: p.title, kind: "resourcepack", source: "Modrinth", summary: p.summary,
                         state: state, stateText: text, iconURL: iconURL(modrinth: p.iconURL), payload: .modrinth(p))
    }

    func refilter() {
        let inst = installer()
        let q = trimmedQuery.lowercased()
        var out: [MarketRow] = []
        if tab == .modrinth {
            out = modrinthHits.map { row($0, inst) }
        } else {
            var list: [HZMarketProject] = []
            var seen = Set<String>()
            for p in index?.projects ?? [] {
                switch tab {
                case .installed: if inst.installedEntry(project: p.projectId) == nil { continue }
                case .packs: if p.kind != "resourcepack" { continue }
                case .mods: if p.kind != "mod" && p.kind != "native-mod" { continue }
                case .shaders: if p.kind != "shader" && p.kind != "shaderpack" { continue }
                case .all: if !HZPrefs.isKindVisible(p.kind) { continue }
                case .modrinth: continue
                }
                seen.formUnion(p.categories)
                if let cat = category, !p.categories.contains(cat) { continue }
                if !q.isEmpty {
                    let hay = ([p.name, p.summary, p.projectId, p.categories.joined(separator: " "), p.authors.joined(separator: " ")]
                        .joined(separator: " ")).lowercased()
                    if !q.split(separator: " ").allSatisfy({ hay.contains($0) }) { continue }
                }
                list.append(p)
            }
            let byName = effectiveSort == .name
            list.sort { a, b in
                if !byName && a.downloads != b.downloads { return a.downloads > b.downloads }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
            let cats = seen.sorted()
            if cats != localCategories { localCategories = cats }
            if let cat = category, !cats.contains(cat) { category = nil }   // this tab has none of it: show everything
            out = list.map { row($0, inst) }
            // The Installed tab also lists Modrinth packs the app put on the phone.
            if tab == .installed {
                let kept = ModrinthMeta.all()   // icon, summary and author kept when the pack was installed or seen
                for e in inst.installed() where e.source == "modrinth" {
                    if !q.isEmpty && !e.title.lowercased().contains(q) { continue }
                    out.append(installedRow(e, kept))
                }
                updates = updatable(inst)
            }
        }
        if tab != .modrinth {
            // The other tabs are cut into pages here.
            localCount = out.count
            let pages = max(1, Int((Double(out.count) / Double(Self.localPageSize)).rounded(.up)))
            if page >= pages { page = pages - 1 }
            let start = page * Self.localPageSize
            out = Array(out[min(start, out.count)..<min(start + Self.localPageSize, out.count)])
        }
        rows = out
    }

    var footer: String? {
        let busy = tab == .modrinth ? loadingModrinth : loading
        if busy { return "Loading..." }
        if tab == .modrinth, let e = modrinthError { return e }
        if rows.isEmpty {
            if tab == .installed { return "Nothing installed yet." }
            if index == nil && tab != .modrinth { return banner ?? "The Marketplace could not be loaded." }
            return "Nothing matches."
        }
        if tab == .modrinth {
            let from = page * Self.modrinthPageSize + 1
            return "Showing \(from) to \(from + rows.count - 1) of \(modrinthTotal) resource packs for Minecraft \(game) on Modrinth."
        }
        if localCount > Self.localPageSize {
            let from = page * Self.localPageSize + 1
            return "Showing \(from) to \(from + rows.count - 1) of \(localCount)." + (banner.map { " " + $0 } ?? "")
        }
        return banner
    }
}

// MARK: - The tab

struct MarketplaceTab: View {
    @StateObject private var c = MarketController()
    @ObservedObject private var prefs = Prefs.shared
    @Environment(\.brand) private var brand
    @State private var confirmUpdateAll = false

    private var signature: String { "\(prefs.useModrinth)\(prefs.showMods)\(prefs.showShaders)\(prefs.showOtherKinds)" }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
              ScrollView {
                GlassStack(spacing: 14) {
                    LazyVStack(spacing: 12) {
                        chips.id("top")
                        if c.tab == .installed && (!c.updates.isEmpty || c.updateRun != nil || c.checkingUpdates) { updateBar }
                        filterBar
                        if c.pageCount > 1 { PagerBar(page: c.page, pages: c.pageCount, goTo: { c.goTo($0) }) }
                        ForEach(c.rows) { row in
                            NavigationLink(value: row) { MarketRowView(row: row, compact: prefs.compactLists) }
                                .buttonStyle(.press)
                        }
                        if let footer = c.footer {
                            Text(footer).appFont(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                                .padding(.horizontal, 24).padding(.top, 10)
                        }
                        if c.pageCount > 1 && !c.rows.isEmpty { PagerBar(page: c.page, pages: c.pageCount, goTo: { c.goTo($0) }) }
                    }
                    .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 40)
                }
              }
              // A new page starts at the top.
              .onChange(of: c.page) { _ in withAnimation(Motion.smooth) { proxy.scrollTo("top", anchor: .top) } }
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .refreshable { c.reload() }
            .screenBackground()
            .navigationTitle("Marketplace")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $c.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { Haptics.tap(); c.reload() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("Refresh")
                }
            }
            .navigationDestination(for: MarketRow.self) { MarketDetailPage(row: $0, index: c.index) }
        }
        .alert("Update \(c.updates.count) pack\(c.updates.count == 1 ? "" : "s")?", isPresented: $confirmUpdateAll) {
            Button("Update") { c.updateAll() }
            Button("Cancel", role: .cancel) {}
        } message: { Text(updateNames + "\n\nEach is downloaded and checked as from its own page, and replaces the old version.") }
        .onChange(of: c.query) { _ in c.queryChanged() }
        .onChange(of: signature) { _ in c.rebuildTabs() }
        .onAppear { c.refilter() }
    }

    /// Sort and category, two menus under the chips.
    private var filterBar: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Sort", selection: Binding(get: { c.effectiveSort }, set: { c.setSort($0) })) {
                    ForEach(c.sortOptions) { Text($0.title).tag($0) }
                }
            } label: { menuLabel("arrow.up.arrow.down", c.effectiveSort.title, on: false) }
            if !c.categoryOptions.isEmpty {
                Menu {
                    Button("Any category") { c.setCategory(nil) }
                    ForEach(c.categoryOptions, id: \.self) { cat in Button(MarketController.categoryTitle(cat)) { c.setCategory(cat) } }
                } label: { menuLabel("tag", c.category.map { MarketController.categoryTitle($0) } ?? "Category", on: c.category != nil) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }

    private func menuLabel(_ symbol: String, _ text: String, on: Bool) -> some View {
        Label(text, systemImage: symbol).appFont(.footnote, .semibold).lineLimit(1)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .glassCapsule(tint: on ? brand.opacity(0.45) : nil, interactive: true)
    }

    private var updateNames: String {
        let names = c.updates.prefix(5).map { $0.title }.joined(separator: ", ")
        return c.updates.count > 5 ? names + " and \(c.updates.count - 5) more." : names + "."
    }

    /// Over the Installed list: what can be updated, then how far Update all has got, then how it went.
    private var updateBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let run = c.updateRun, !run.finished {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Updating \(min(run.done + 1, run.total)) of \(run.total)").appFont(.subheadline, .semibold).monospacedDigit()
                        Text(run.name).appFont(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button { Haptics.tap(); c.stopUpdates() } label: {
                        Text("Stop").appFont(.subheadline, .semibold).padding(.horizontal, 12).padding(.vertical, 7)
                    }
                    .secondaryAction()
                }
                MixBar(fraction: (Double(run.done) + min(1, run.fraction)) / Double(max(1, run.total)), height: 10)
            } else if let run = c.updateRun {
                HStack(spacing: 12) {
                    Image(systemName: run.failed.isEmpty && !run.stopped ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(run.failed.isEmpty && !run.stopped ? Palette.ok : Palette.warn)
                    Text((run.stopped ? "Stopped. " : "") + "\(run.updated) of \(run.total) updated")
                        .appFont(.subheadline, .semibold)
                    Spacer(minLength: 8)
                    Button { Haptics.tap(); c.dismissUpdateRun() } label: {
                        Text("Done").appFont(.subheadline, .semibold).padding(.horizontal, 12).padding(.vertical, 7)
                    }
                    .secondaryAction()
                }
                ForEach(run.failed, id: \.self) { line in
                    Text(line).appFont(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !c.updates.isEmpty {
                    Button { Haptics.tap(); c.updateAll() } label: {
                        Text("Try the rest again").appFont(.subheadline, .semibold).frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .secondaryAction()
                }
            } else if !c.updates.isEmpty {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(c.updates.count) update\(c.updates.count == 1 ? "" : "s") available").appFont(.subheadline, .semibold)
                        Text(updateNames).appFont(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button { Haptics.tap(); confirmUpdateAll = true } label: {
                        Text("Update all").appFont(.subheadline, .bold).padding(.horizontal, 14).padding(.vertical, 7)
                    }
                    .primaryAction().tint(brand)
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Checking for updates...").appFont(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22, tint: brand.opacity(0.14))
        .animation(Motion.smooth, value: c.updateRun?.done)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(c.tabs) { t in
                    let on = c.tab == t
                    Button { Haptics.select(); c.select(t) } label: {
                        Text(t.title).appFont(.subheadline, on ? .bold : .medium)
                            .lineLimit(1).fixedSize()
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            .glassCapsule(tint: on ? brand.opacity(0.55) : nil, interactive: true)
                    }
                    .buttonStyle(.press)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 6)
        }
        // A fixed height and a margin below: the row is its own band, and the first card starts under it
        // instead of sliding beneath the chips (owner's screenshot, 2026-11-12). The side padding is inside the
        // scroll view so the chips can scroll to the screen edge while the first one lines up with the cards.
        .frame(height: 50)
        .padding(.horizontal, -20)
        .padding(.bottom, 6)
    }
}

/// First, previous, "Page 2 of 14", next, last. The page number is a menu, to jump straight to a page.
struct PagerBar: View {
    let page: Int
    let pages: Int
    let goTo: (Int) -> Void

    var body: some View {
        HStack(spacing: 10) {
            button("backward.end.fill", "First page", enabled: page > 0) { goTo(0) }
            button("chevron.left", "Previous page", enabled: page > 0) { goTo(page - 1) }
            Menu {
                ForEach(jumpTargets, id: \.self) { p in Button("Page \(p + 1)") { goTo(p) } }
            } label: {
                Text("Page \(page + 1) of \(pages)").appFont(.subheadline, .semibold).monospacedDigit()
                    .padding(.horizontal, 14).padding(.vertical, 9).glassCapsule(interactive: true)
            }
            button("chevron.right", "Next page", enabled: page < pages - 1) { goTo(page + 1) }
            button("forward.end.fill", "Last page", enabled: page < pages - 1) { goTo(pages - 1) }
        }
        .frame(maxWidth: .infinity)
    }

    /// Every page when there are few; otherwise a spread of them, the neighbours of this one included.
    private var jumpTargets: [Int] {
        if pages <= 24 { return Array(0..<pages) }
        var set = Set<Int>([0, pages - 1, page])
        for i in 1..<12 { set.insert(i * pages / 12) }
        for d in -2...2 where page + d >= 0 && page + d < pages { set.insert(page + d) }
        return set.sorted()
    }

    private func button(_ symbol: String, _ label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.select(); action() } label: {
            Image(systemName: symbol).appFont(.subheadline, .bold).frame(width: 38, height: 38)
                .glassCircle(interactive: true, repeated: true)
        }
        .buttonStyle(.press).disabled(!enabled).opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}

/// A project's picture: its icon from the registry or Modrinth when it has one, otherwise a tile for its kind.
struct ProjectIcon: View {
    let kind: String
    let url: URL?
    var size: CGFloat = 52

    var body: some View {
        if let url {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    IconTile(symbol: MarketKind.symbol(kind), tone: MarketKind.tone(kind), size: size)
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        } else {
            IconTile(symbol: MarketKind.symbol(kind), tone: MarketKind.tone(kind), size: size)
        }
    }
}

struct MarketRowView: View {
    let row: MarketRow
    let compact: Bool
    @Environment(\.brand) private var brand

    var body: some View {
        HStack(spacing: 14) {
            ProjectIcon(kind: row.kind, url: row.iconURL, size: compact ? 44 : 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).appFont(.body, .semibold).foregroundStyle(.primary).lineLimit(1)
                Text("\(MarketKind.name(row.kind))  ·  \(row.source)").appFont(.caption).foregroundStyle(.secondary)
                if !compact && !row.summary.isEmpty {
                    Text(row.summary).appFont(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            pill
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .glassCard(cornerRadius: 22, interactive: true, repeated: true)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(row.title), \(MarketKind.name(row.kind)), \(row.stateText)")
    }

    @ViewBuilder private var pill: some View {
        switch row.state {
        case .get:
            Text(row.stateText).appFont(.footnote, .bold).foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(Capsule().fill(brand))
        case .installed:
            Text(row.stateText).appFont(.footnote, .semibold).foregroundStyle(brand)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(brand.opacity(0.18)))
        case .update:
            Text(row.stateText).appFont(.footnote, .bold).foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(Capsule().fill(brand))
        case .unavailable:
            Text(row.stateText).appFont(.footnote, .medium).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
        }
    }
}
