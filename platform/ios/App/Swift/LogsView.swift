import SwiftUI
import Charts

/// The logs the app and the game leave on the phone, read in the launcher. It opens on the last finished run (the files of
/// a run are kept at the next launch, see RunArchive) with a plain-language verdict first; "Live" shows the running app's
/// own files. The game log opens on its key lines: warnings, errors, progress and the end.
struct LogsView: View {
    enum Source: String, CaseIterable, Identifiable {
        case game = "Game log", session = "Session", crash = "Crash report", startup = "Start-up"
        var id: String { rawValue }
    }
    enum Level: String, CaseIterable, Identifiable { case key = "Key lines", warnings = "Warnings", errors = "Errors", all = "All"; var id: String { rawValue } }

    @State private var source: Source = .game
    @State private var level: Level = .key
    @State private var runs: [RunRecord] = []
    @State private var selection: String? = nil      // a run's id; nil is the live run
    @State private var picked = false
    @State private var titles: [String: String] = [:]     // each kept run's picker line, read once
    @State private var verdict: RunVerdict? = nil
    @State private var query = ""
    @State private var text = ""
    @State private var crash: CrashInfo? = nil
    @State private var stats: SessionStats? = nil
    @State private var path: String? = nil
    @State private var sharing: ShareItem? = nil
    @State private var confirmDelete = false
    @Environment(\.brand) private var brand
    @Environment(\.brand2) private var brand2

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                GlassStack(spacing: 16) {
                    LazyVStack(spacing: 14) {
                        controls
                        verdictCard
                        switch source {
                        case .crash: crashHeader
                        case .session: sessionHeader
                        default: EmptyView()
                        }
                        if source != .session || stats == nil { logBody(text) }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 40)
                }
            }
            .scrollIndicators(.hidden)
            .overlay(alignment: .bottomTrailing) {
                if source == .game || source == .startup {
                    Button { withAnimation(Motion.smooth) { proxy.scrollTo("end", anchor: .bottom) } } label: { Image(systemName: "arrow.down.to.line").appFont(.headline).frame(width: 44, height: 44) }
                        .secondaryAction().circleShape().padding(18)
                        .accessibilityLabel("Jump to the end")
                }
            }
        }
        .onAppear {
            runs = RunArchive.runs()
            titles = Dictionary(uniqueKeysWithValues: runs.map { ($0.id, runTitle($0)) })
            if !picked {
                selection = runs.first?.id; picked = true     // the last finished run, not the live one
                if let r = runs.first, RunReading.verdict(r).kind == .crashed { source = .crash }
            }
            reload()
        }
        .onChange(of: source) { _ in reload() }
        .onChange(of: selection) { _ in reload() }
        .sheet(item: $sharing) { ShareSheet(items: [$0.url]).ignoresSafeArea() }
        .alert(selectedRun == nil ? "Delete this file?" : "Delete this run?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { deleteSelected() }
            Button("Cancel", role: .cancel) {}
        } message: { Text(selectedRun == nil ? "It is written again the next time the app runs." : "Removes this run's log, session record and crash report from the phone.") }
    }

    // MARK: pieces

    private var selectedRun: RunRecord? { selection.flatMap { id in runs.first { $0.id == id } } }

    private var runPicker: some View {
        HStack {
            Text("Run").appFont(.subheadline, .semibold).foregroundStyle(.secondary)
            Spacer()
            Picker("Run", selection: $selection) {
                ForEach(runs) { r in Text(titles[r.id] ?? r.id).tag(Optional(r.id)) }
                Text("Live (this run)").tag(Optional<String>.none)
            }
            .pickerStyle(.menu)
        }
    }

    private func runTitle(_ r: RunRecord) -> String {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
        let kind = RunReading.verdict(r).headline
        return "\(f.string(from: r.started)) · \(kind)"
    }

    @ViewBuilder private var verdictCard: some View {
        if let v = verdict, selectedRun != nil {
            let bad = v.kind != .fine
            VStack(alignment: .leading, spacing: 8) {
                Label(v.headline, systemImage: bad ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .appFont(.headline).foregroundStyle(bad ? brand2 : brand)
                ForEach(Array(v.lines.enumerated()), id: \.offset) { _, l in
                    Text(l).appFont(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
                if let a = v.advice { Text(a).appFont(.subheadline, .medium).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 22, tint: (bad ? brand2 : brand).opacity(0.16))
        }
    }

    private func deleteSelected() {
        if let r = selectedRun {
            RunArchive.delete(r)
            runs = RunArchive.runs()
            titles = Dictionary(uniqueKeysWithValues: runs.map { ($0.id, runTitle($0)) })
            selection = runs.first?.id
        } else if let p = path {
            try? FileManager.default.removeItem(atPath: p)
        }
        reload()
    }

    private var controls: some View {
        VStack(spacing: 10) {
            runPicker
            Picker("Log", selection: $source) { ForEach(Source.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            if source == .game {
                Picker("Level", selection: $level) { ForEach(Level.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search the log", text: $query).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.press) }
                }
                .padding(.horizontal, 14).padding(.vertical, 10).glassCapsule()
            }
            HStack(spacing: 10) {
                Button { Haptics.tap(); if let u = RunReport.file(for: selectedRun) { sharing = ShareItem(url: u) } } label: { Label("Share this run", systemImage: "square.and.arrow.up").appFont(.subheadline, .semibold).frame(maxWidth: .infinity, minHeight: 36) }
                    .secondaryAction().disabled(selectedRun == nil && path == nil)
                Button { UIPasteboard.general.string = text; Haptics.success() } label: { Label("Copy", systemImage: "doc.on.doc").appFont(.subheadline, .semibold).frame(maxWidth: .infinity, minHeight: 36) }
                    .secondaryAction().disabled(text.isEmpty)
                Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash").appFont(.subheadline, .semibold).frame(width: 36, height: 36) }
                    .secondaryAction().circleShape().tint(brand2).disabled(path == nil)
                    .accessibilityLabel(selectedRun == nil ? "Delete this log" : "Delete this run")
            }
        }
    }

    @ViewBuilder private func logBody(_ raw: String) -> some View {
        let result = filtered(raw)
        let shown = result.text
        if shown.isEmpty {
            Text(emptyText).appFont(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity)
        } else {
            LongText(text: shown).padding(14).frame(maxWidth: .infinity, alignment: .leading).glassCard(cornerRadius: 20, repeated: true)
            if source == .game && result.kept < result.total {
                Text("Showing \(result.kept) of \(result.total) lines. Choose All for the whole log.").appFont(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
        }
    }

    private var emptyText: String {
        switch source {
        case .crash: return "No crash report. The game has not crashed since the files were last cleared."
        case .game: return query.isEmpty && level == .all ? "No game log in this run." : "No lines match."
        case .session: return "No session log yet. It is written while the app runs."
        case .startup: return "No start-up report yet."
        }
    }

    @ViewBuilder private var crashHeader: some View {
        if let c = crash {
            VStack(alignment: .leading, spacing: 8) {
                Label(c.headline, systemImage: "exclamationmark.triangle.fill").appFont(.headline).foregroundStyle(brand2)
                Text(DiagFiles.ago(c.date)).appFont(.footnote).foregroundStyle(.tertiary)
                Text(c.detail).appFont(.subheadline).fixedSize(horizontal: false, vertical: true)
                Text(c.advice).appFont(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 22, tint: brand2.opacity(0.18))
        }
    }

    @ViewBuilder private var sessionHeader: some View {
        if let s = stats {
            VStack(alignment: .leading, spacing: 14) {
                Text("Last session").appFont(.headline)
                HStack {
                    stat("Length", "\(Int(s.duration / 60)) min")
                    stat("Peak use", s.peakFootprint.map { "\(Int($0)) MB" } ?? "-")
                    stat("Least room", s.minAvailable.map { "\(Int($0)) MB" } ?? "-")
                }
                let step = max(1, s.samples.count / 300)
                let points = s.samples.enumerated().filter { $0.offset % step == 0 }.map { $0.element }
                Chart {
                    ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                        if let f = p.footprint { LineMark(x: .value("Minutes", p.t / 60), y: .value("MB", f), series: .value("Series", "In use")).foregroundStyle(by: .value("Series", "In use")) }
                        if let a = p.available, a > 0 { LineMark(x: .value("Minutes", p.t / 60), y: .value("MB", a), series: .value("Series", "Room left")).foregroundStyle(by: .value("Series", "Room left")) }
                    }
                }
                .chartForegroundStyleScale(["In use": brand, "Room left": brand2])
                .chartXAxisLabel("minutes")
                .chartYAxisLabel("MB")
                .frame(height: 180)
                Text(thermalLine(s)).appFont(.footnote).foregroundStyle(.secondary)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 22)
        } else {
            Text(emptyText).appFont(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity)
        }
    }

    private func thermalLine(_ s: SessionStats) -> String {
        let names = ["normal", "warm", "hot", "very hot"]
        return "Hottest: \(names[min(max(s.maxThermal, 0), 3)])." + (s.lowPowerSeen ? " Low Power Mode was on at some point." : "")
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).appFont(.title3, .semibold, design: .rounded).monospacedDigit()
            Text(label).appFont(.footnote).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: data

    /// The game log, cut to what the Level says. "Key lines" is what explains a run: every warning and error, the lines that
    /// report loading and progress, and the last 40 lines. A note under the log says how much of it that is.
    private func filtered(_ raw: String) -> (text: String, kept: Int, total: Int) {
        guard source == .game else { return (raw, 0, 0) }
        let lines = raw.components(separatedBy: "\n")
        let q = query.lowercased()
        func isError(_ l: String) -> Bool { l.contains("error") || l.contains("panick") || l.contains("fatal") }
        func isWarn(_ l: String) -> Bool { l.contains("warn") || isError(l) }
        func isMilestone(_ l: String) -> Bool {
            ["loader", "loading", "load core", "load pack", "finish", "released", "renderer: device", "pipelines ready", "bundle ready"].contains { l.contains($0) }
        }
        var kept: [String] = []
        for (i, line) in lines.enumerated() {
            let l = line.lowercased()
            if !q.isEmpty && !l.contains(q) { continue }
            switch level {
            case .all: kept.append(line)
            case .errors: if isError(l) { kept.append(line) }
            case .warnings: if isWarn(l) { kept.append(line) }
            case .key: if isWarn(l) || isMilestone(l) || i >= lines.count - 40 { kept.append(line) }
            }
        }
        return (kept.joined(separator: "\n"), kept.count, lines.count)
    }

    private func reload() {
        crash = nil; stats = nil; text = ""; path = nil
        let run = selectedRun
        verdict = run.map { RunReading.verdict($0) }
        func file(_ live: String, _ kept: String?) -> String { kept ?? live }
        switch source {
        case .crash:
            if let run {
                if let t = DiagFiles.tail(run.crash, maxBytes: 65_536), CrashFiles.isCrash(t) {
                    crash = CrashFiles.analyze(url: URL(fileURLWithPath: run.crash), date: run.started, text: t); text = t; path = run.crash
                }
            } else if let c = CrashFiles.newest() {
                crash = c; text = c.text; path = c.url.path
                LauncherFile.set("crashSeen", String(Int(c.date.timeIntervalSince1970)))   // the Play tab's banner goes away
            }
        case .game:
            let p = file(DiagFiles.path("home", "logs", "latest.log"), run?.gameLog)
            if let t = DiagFiles.tail(p) { text = t; path = p }
        case .session:
            let p = file(DiagFiles.path("session-log.csv"), run?.session)
            stats = SessionStats.read(path: p)
            if stats != nil { path = p }
        case .startup:
            let p = DiagFiles.path("diagnostics.txt")
            if let t = DiagFiles.text(p) { text = t; path = p }
        }
    }
}
