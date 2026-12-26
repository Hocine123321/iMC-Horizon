import Foundation
import UIKit

/// One earlier run of the app, kept in Documents/Horizon/runs/<stamp>/ so the next launch does not erase it:
/// game.log (the engine's latest.log), session.csv, crash.txt and run.txt (when it started, which build, how it ended).
struct RunRecord: Identifiable, Equatable {
    let id: String
    let folder: String
    let started: Date
    let app: String
    let endedUncleanly: Bool
    let played: Bool

    var gameLog: String { (folder as NSString).appendingPathComponent("game.log") }
    var session: String { (folder as NSString).appendingPathComponent("session.csv") }
    var crash: String { (folder as NSString).appendingPathComponent("crash.txt") }
}

/// Keeps the previous run's files before the new run replaces them. Called from main.m, before the crash reporter, the
/// session log and the engine start writing (they all overwrite their file at launch).
@objc(HZRunArchive) final class RunArchive: NSObject {
    /// Runs where Play was pressed matter most; a launch that only showed the launcher is kept in a smaller number.
    static let keepPlayed = 5
    static let keepOther = 2

    static var folder: String { DiagFiles.path("runs") }

    @objc(archiveLastRunAt:) static func archiveLastRun(at root: String) {
        let fm = FileManager.default
        let gameLog = (root as NSString).appendingPathComponent("home/logs/latest.log")
        let session = (root as NSString).appendingPathComponent("session-log.csv")
        let crash = (root as NSString).appendingPathComponent("crash.txt")
        // The first launch ever, or a clean install: nothing to keep.
        guard fm.fileExists(atPath: gameLog) || fm.fileExists(atPath: session) else { return }

        let sessionText = DiagFiles.tail(session, maxBytes: 4096) ?? ""
        let head = (DiagFiles.text(session).map { String($0.prefix(600)) }) ?? sessionText
        var started = DiagFiles.modified(session) ?? DiagFiles.modified(gameLog) ?? Date()
        if let s = value("# started:", in: head), let d = ISO8601DateFormatter().date(from: s) { started = d }
        let id = stamp(started)
        let dir = ((root as NSString).appendingPathComponent("runs") as NSString).appendingPathComponent(id)
        if fm.fileExists(atPath: dir) { return }     // this run was already kept (a launch that died before writing anything)

        let unclean = fm.fileExists(atPath: (root as NSString).appendingPathComponent(".running"))
        let log = DiagFiles.tail(gameLog, maxBytes: 1_000_000) ?? ""
        let sessionAll = DiagFiles.tail(session, maxBytes: 1_000_000) ?? ""
        let played = log.contains("the loader is released") || log.contains("loading screen shown") || log.contains("load core tables")
            || sessionAll.components(separatedBy: "\n").contains { row in
                let c = row.split(separator: ",", omittingEmptySubsequences: false)
                return c.count >= 12 && Double(c[0]) != nil && !c[11].isEmpty
            }

        do { try fm.createDirectory(atPath: dir, withIntermediateDirectories: true) } catch { return }
        for (from, name) in [(gameLog, "game.log"), (session, "session.csv"), (crash, "crash.txt")] where fm.fileExists(atPath: from) {
            try? fm.copyItem(atPath: from, toPath: (dir as NSString).appendingPathComponent(name))
        }
        let app = value("# app:", in: head) ?? "unknown"
        let note = "started: \(ISO8601DateFormatter().string(from: started))\napp: \(app)\nunclean: \(unclean ? "yes" : "no")\nplayed: \(played ? "yes" : "no")\n"
        try? note.write(toFile: (dir as NSString).appendingPathComponent("run.txt"), atomically: true, encoding: .utf8)
        prune(root: root)
    }

    /// The kept runs, newest first.
    static func runs() -> [RunRecord] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder) else { return [] }
        var out: [RunRecord] = []
        for name in names.sorted(by: >) where !name.hasPrefix(".") {
            let dir = (folder as NSString).appendingPathComponent(name)
            guard let note = DiagFiles.text((dir as NSString).appendingPathComponent("run.txt")) else { continue }
            let started = value("started:", in: note).flatMap { ISO8601DateFormatter().date(from: $0) } ?? DiagFiles.modified(dir) ?? Date()
            out.append(RunRecord(id: name, folder: dir, started: started, app: value("app:", in: note) ?? "unknown",
                                 endedUncleanly: value("unclean:", in: note) == "yes", played: value("played:", in: note) == "yes"))
        }
        return out
    }

    static func delete(_ run: RunRecord) { try? FileManager.default.removeItem(atPath: run.folder) }

    static func deleteAll() { try? FileManager.default.removeItem(atPath: folder) }

    private static func prune(root: String) {
        var played = 0, other = 0
        for run in runs() {
            if run.played { played += 1; if played > keepPlayed { delete(run) } }
            else { other += 1; if other > keepOther { delete(run) } }
        }
    }

    private static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date)
    }

    /// The text after `key` on the line that starts with it.
    fileprivate static func value(_ key: String, in text: String) -> String? {
        for l in text.components(separatedBy: "\n") where l.hasPrefix(key) {
            return String(l.dropFirst(key.count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
}

// MARK: - Reading a run

/// What a run came to, in words: the first thing the Logs screen shows.
struct RunVerdict {
    enum Kind { case fine, stalled, crashed, ended, background, failed }
    let kind: Kind
    let headline: String
    let lines: [String]
    let advice: String?
}

enum RunReading {
    static func verdict(_ run: RunRecord) -> RunVerdict {
        let log = DiagFiles.tail(run.gameLog, maxBytes: 1_000_000) ?? ""
        let crashText = DiagFiles.tail(run.crash, maxBytes: 65_536) ?? ""
        let stats = SessionStats.read(path: run.session)
        var facts: [String] = []
        if let s = stats {
            var f = "Recorded \(Int(s.duration)) s"
            if let p = s.peakFootprint { f += ", peak memory \(Int(p)) MB" }
            if let m = s.minAvailable { f += ", least room \(Int(m)) MB" }
            facts.append(f + ".")
        }
        let away = backgroundShare(run.session)

        if crashText.contains("=== FATAL SIGNAL") || crashText.contains("=== UNCAUGHT") {
            let c = CrashFiles.analyze(url: URL(fileURLWithPath: run.crash), date: run.started, text: crashText)
            return RunVerdict(kind: .crashed, headline: c.headline, lines: [c.detail] + facts, advice: c.advice)
        }

        // v3.17 and later log why a start failed; before that a failed start left only a frozen screen.
        for l in log.components(separatedBy: "\n").reversed() {
            for key in ["Horizon: the game could not start: ", "Horizon: the world resources failed to load: "] {
                if let r = l.range(of: key) {
                    let reason = String(l[r.upperBound...])
                    let stale = reason.contains("horizon-prepare")
                    return RunVerdict(kind: .failed, headline: "The game could not start",
                                      lines: [reason] + facts,
                                      advice: stale ? "These game files were prepared by an older Horizon and lack data this version needs. "
                                                        + (PhonePrepare.possible ? "Download and prepare them again on this phone (Download)." : "Prepare them again on a computer (see the preparation guide), then import the new folder.")
                                                    : "Share this run so it can be fixed.")
                }
            }
        }

        let loaded = log.contains("load pack tables")
        if run.played && !loaded {
            let stage = lastStage(in: log)
            var lines = ["Play was pressed, but the game files never finished loading."]
            lines.append(stage.map { "Last step reported: \($0)." } ?? "No progress line was logged (a build from before v3.15, or the loader never started).")
            if let turns = mainThreadStopped(in: log) { lines.append(turns) }
            if away > 0.8 { lines.append("The app was in the background for \(Int(away * 100))% of the run. iOS pauses an app that is not on screen, so a load looks frozen.") }
            if run.endedUncleanly { lines.append("The run then ended without a clean exit (closed, killed or crashed).") }
            return RunVerdict(kind: away > 0.8 ? .background : .stalled, headline: "Loading did not finish",
                              lines: lines + facts,
                              advice: away > 0.8 ? "Keep the app open on screen while it loads; do not switch to another app." : "Share this run so the step it stopped at can be fixed.")
        }

        // The files loaded but the game never reported its start: it stopped between the world resources and the title.
        if run.played && !log.contains("startup handoff") && log.contains("waiting for world resources") {
            let last = log.components(separatedBy: "\n").last { !$0.isEmpty }.map { "Last line in the game log: \($0)" }
            return RunVerdict(kind: .stalled, headline: "The game did not finish starting",
                              lines: ["The game files loaded, but the start never completed (the screen stays on the loading screen)."] + [last].compactMap { $0 } + facts,
                              advice: "Share this run so the step it stopped at can be fixed.")
        }

        if run.endedUncleanly {
            let crumb = DiagFiles.tail(run.crash, maxBytes: 65_536).flatMap { RunArchive.value("breadcrumb:", in: $0) }
            var lines = ["No crash was recorded: the system or the person ended the app."]
            if let crumb { lines.append("Last step reached: \(crumb).") }
            return RunVerdict(kind: .ended, headline: "The app was ended", lines: lines + facts,
                              advice: "If this repeats during play, memory is the usual cause: turn on Safe Mode and lower the render distance.")
        }

        if !run.played {
            return RunVerdict(kind: .fine, headline: "Launcher only", lines: ["Play was not pressed in this run."] + facts, advice: nil)
        }
        return RunVerdict(kind: .fine, headline: "Ran normally", lines: facts, advice: nil)
    }

    /// The stage of the last progress line, from either build's wording.
    private static func lastStage(in log: String) -> String? {
        for l in log.components(separatedBy: "\n").reversed() {
            if let r = l.range(of: "Horizon: start at ") ?? l.range(of: "Horizon: loader at ") {
                // "12345 ms: <stage> (main thread turns so far: N)"
                let rest = String(l[r.upperBound...])
                if let colon = rest.range(of: " ms: ") {
                    var stage = String(rest[colon.upperBound...])
                    if let p = stage.range(of: " (main thread") { stage = String(stage[..<p.lowerBound]) }
                    return "\(stage) after \(rest[..<colon.lowerBound]) ms"
                }
            }
            if let r = l.range(of: "Horizon: still loading after ") {
                let rest = String(l[r.upperBound...])
                if let colon = rest.range(of: " ms: ") {
                    var stage = String(rest[colon.upperBound...])
                    if let p = stage.range(of: " (ui ") { stage = String(stage[..<p.lowerBound]) }
                    return "\(stage) after \(rest[..<colon.lowerBound]) ms"
                }
            }
        }
        return nil
    }

    /// "main thread turns so far" is the same in the last two progress lines: the main thread stopped.
    private static func mainThreadStopped(in log: String) -> String? {
        var turns: [Int] = []
        for l in log.components(separatedBy: "\n") {
            guard let r = l.range(of: "main thread turns so far: ") else { continue }
            let digits = l[r.upperBound...].prefix { $0.isNumber }
            if let n = Int(digits) { turns.append(n) }
        }
        guard turns.count >= 2, turns[turns.count - 1] == turns[turns.count - 2] else { return nil }
        return "The main thread made no turns between the last two progress lines: it stopped (the stall is there, not in the loader)."
    }

    /// The share of the session samples taken while the app was in the background (column "foreground" = 0).
    private static func backgroundShare(_ path: String) -> Double {
        guard let text = DiagFiles.tail(path, maxBytes: 1_000_000) else { return 0 }
        var total = 0, away = 0
        for row in text.components(separatedBy: "\n") {
            let c = row.split(separator: ",", omittingEmptySubsequences: false)
            guard c.count >= 8, Double(c[0]) != nil else { continue }
            total += 1
            if c[7] == "0" { away += 1 }
        }
        return total < 3 ? 0 : Double(away) / Double(total)
    }
}

// MARK: - One file to share

enum RunReport {
    /// A single redacted text file for a kept run (`run`), or for the live files when `run` is nil.
    static func file(for run: RunRecord?) -> URL? {
        var names: [String] = [UIDevice.current.name]
        if let player = HZAccountStore.shared().account()?.name { names.append(player) }
        var out = "iMC Horizon run report (made \(Date()))\n\n\(BugReport.environmentLines)\n\n"
        let gameLogPath: String, sessionPath: String, crashPath: String
        if let run {
            let v = RunReading.verdict(run)
            out += "RUN: started \(run.started), app \(run.app)\nVERDICT: \(v.headline)\n" + v.lines.map { "- " + $0 }.joined(separator: "\n") + "\n\n"
            gameLogPath = run.gameLog; sessionPath = run.session; crashPath = run.crash
        } else {
            out += "RUN: the live run (not finished)\n\n"
            gameLogPath = DiagFiles.path("home", "logs", "latest.log"); sessionPath = DiagFiles.path("session-log.csv"); crashPath = DiagFiles.path("crash.txt")
        }
        if let s = DiagFiles.tail(crashPath, maxBytes: 30_000), CrashFiles.isCrash(s) { out += "=== CRASH REPORT ===\n\(s)\n\n" }
        if let s = DiagFiles.tail(gameLogPath, maxBytes: 150_000) { out += "=== GAME LOG (the end) ===\n\(s)\n\n" }
        if let s = DiagFiles.tail(sessionPath, maxBytes: 60_000) { out += "=== SESSION LOG (memory, heat, frames every 5 s) ===\n\(s)\n" }
        let cleaned = Redactor.clean(out, names: names)
        let stamp = run?.id ?? "live"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("iMC-run-\(stamp).txt")
        do { try cleaned.write(to: url, atomically: true, encoding: .utf8) } catch { return nil }
        return url
    }
}
