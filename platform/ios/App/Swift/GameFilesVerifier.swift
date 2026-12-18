import Combine
import Foundation
import CryptoKit

/// One thing the verification found wrong with the prepared game files. `optional` ones (the title panorama, the sounds...) are
/// what a preparation may leave out when the player's asset store lacks them: the game starts without them, so they are
/// reported but do not fail the check. Everything else is something the game reads before it can start.
struct GameFileProblem: Codable, Equatable {
    enum Kind: String, Codable { case missing, empty, changed, short }
    var kind: Kind
    var name: String
    var isOptional = false

    /// One line for a person: "model-states.json is missing."
    var line: String {
        switch kind {
        case .missing: return "\(name) is missing."
        case .empty: return "\(name) is empty."
        case .changed: return "\(name) is not the file that was prepared (changed or cut short)."
        case .short: return name
        }
    }
}

/// What a verification found, kept in `verify-report.json` so it is still there after the app is closed.
struct VerifyReport: Codable, Equatable {
    var signature: String
    var date: Date
    var checked: Int
    var hashedBytes: Int64
    var problems: [GameFileProblem]

    var serious: [GameFileProblem] { problems.filter { !$0.isOptional } }
    var notes: [GameFileProblem] { problems.filter { $0.isOptional } }
    /// The files are complete as far as the game needs them.
    var ok: Bool { serious.isEmpty }

    /// A sentence for a card: "2 game files are missing or changed: block-tags.json, facts.json."
    var summary: String {
        let r = serious
        guard !r.isEmpty else { return notes.isEmpty ? "Every game file is there and unchanged." : "The game files are complete. \(notes.count) optional part\(notes.count == 1 ? " is" : "s are") not there." }
        let names = r.prefix(3).map { $0.kind == .short ? $0.line : $0.name }.joined(separator: ", ")
        let more = r.count > 3 ? " and \(r.count - 3) more" : ""
        return "\(r.count) problem\(r.count == 1 ? "" : "s") in the game files: \(names)\(more)."
    }
}

/// The check the launcher makes of the prepared game files. The engine's own test only asks that `horizon-resources.json`
/// be valid JSON (and no top-level .json be empty), so one file that did not get across (a missing table, a half-copied one)
/// let the game start and then wait at the title screen for something that was never coming. This reads the manifest the
/// preparation wrote and checks the folder against it: every table whose hash it records is there and has that hash, the
/// parts a preparation adds after (packs, panorama, fonts, languages, sounds) are there, and the folder holds about as many
/// files as the manifest says it made. Blocking and slow on a big folder: call it off the main thread.
enum GameFilesVerifier {
    /// Tables whose hash the manifest keeps under a key of their own (the others are objects of `<kind>_files_sha256`).
    private static let namedHashes: [(key: String, file: String)] = [
        ("collision_sha256", "cached-collision.nbt"),
        ("model_states_sha256", "model-states.json"),
        ("facts_sha256", "facts.json"),
        ("block_tags_sha256", "block-tags.json"),
    ]

    /// The parts `horizon-prepare --check` calls extras: each is a file the preparation may leave out.
    private static let extras: [String] = [
        "assets/minecraft/resourcepacks/programmer_art.zip",
        "assets/minecraft/resourcepacks/high_contrast.zip",
        "assets/minecraft/font/unifont.zip",
        "assets/pack.mcmeta",
        "assets/minecraft/sounds.json",
    ]

    /// A plain file name of the resources folder: nothing that could point out of it.
    nonisolated static func plain(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && !name.contains("\\") && !name.hasPrefix(".")
    }

    /// The hashes a manifest records: (file, sha256 in lower case).
    nonisolated static func expectedHashes(_ manifest: [String: Any]) -> [(file: String, sha: String)] {
        var out: [(file: String, sha: String)] = []
        for (key, value) in manifest {
            guard key.hasSuffix("_files_sha256"), let map = value as? [String: Any] else { continue }
            for (file, sha) in map { if plain(file), let s = sha as? String { out.append((file, s.lowercased())) } }
        }
        for (key, file) in namedHashes { if let s = manifest[key] as? String { out.append((file, s.lowercased())) } }
        return out.sorted { $0.file < $1.file }
    }

    /// A PNG's width and height (the big-endian words at bytes 16 and 20), or nil when it is not a PNG.
    nonisolated static func pngSize(_ header: Data) -> (UInt32, UInt32)? {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard header.count >= 24, Array(header.prefix(8)) == signature else { return nil }
        func word(_ at: Int) -> UInt32 { header[at..<at + 4].reduce(0) { ($0 << 8) | UInt32($1) } }
        return (word(16), word(20))
    }

    nonisolated static func run(resources: String, signature: String, progress: ((Double, String) -> Void)? = nil) -> VerifyReport {
        let fm = FileManager.default
        func path(_ rel: String) -> String { (resources as NSString).appendingPathComponent(rel) }
        func report(_ problems: [GameFileProblem], checked: Int = 0, bytes: Int64 = 0) -> VerifyReport {
            VerifyReport(signature: signature, date: Date(), checked: checked, hashedBytes: bytes, problems: problems)
        }

        // The manifest itself.
        progress?(0, "horizon-resources.json")
        guard let data = fm.contents(atPath: path("horizon-resources.json")), !data.isEmpty else {
            return report([GameFileProblem(kind: .missing, name: "horizon-resources.json")])
        }
        guard let manifest = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return report([GameFileProblem(kind: .changed, name: "horizon-resources.json")])
        }

        var problems: [GameFileProblem] = []
        var checked = 1
        var hashedBytes: Int64 = 0

        // Every table the manifest has a hash for: there, not empty, and the file that was prepared.
        let expected = expectedHashes(manifest)
        var sizes: [String: Int64] = [:]
        var total: Int64 = 0
        for item in expected {
            let size = ((try? fm.attributesOfItem(atPath: path(item.file)))?[.size] as? NSNumber)?.int64Value
            if let size { sizes[item.file] = size; total += size }
        }
        var done: Int64 = 0
        var lastShown = -1.0
        for item in expected {
            checked += 1
            guard let size = sizes[item.file] else { problems.append(GameFileProblem(kind: .missing, name: item.file)); continue }
            if size == 0 { problems.append(GameFileProblem(kind: .empty, name: item.file)); continue }
            let sha = sha256(of: path(item.file)) { n in
                done += n
                let f = total > 0 ? min(0.9, 0.9 * Double(done) / Double(total)) : 0
                if f - lastShown >= 0.01 { lastShown = f; progress?(f, item.file) }
            }
            hashedBytes += size
            if sha != item.sha { problems.append(GameFileProblem(kind: .changed, name: item.file)) }
        }

        // What a preparation adds after the tables (the title panorama has to be six equal square faces and an overlay).
        progress?(0.92, "Packs, fonts, sounds")
        for rel in extras {
            checked += 1
            if !fm.fileExists(atPath: path(rel)) { problems.append(GameFileProblem(kind: .missing, name: rel, isOptional: true)) }
        }
        checked += 7
        var faces = Set<[UInt32]>()
        var panoramaOK = true
        for face in 0..<6 {
            let file = path("assets/minecraft/textures/gui/title/background/panorama_\(face).png")
            guard let h = FileHandle(forReadingAtPath: file) else { panoramaOK = false; break }
            let head = (try? h.read(upToCount: 24)) ?? Data()
            try? h.close()
            guard let (w, hgt) = pngSize(head), w > 1, w == hgt else { panoramaOK = false; break }
            faces.insert([w, hgt])
        }
        if !panoramaOK || faces.count != 1 || !fm.fileExists(atPath: path("assets/minecraft/textures/gui/title/background/panorama_overlay.png")) {
            problems.append(GameFileProblem(kind: .missing, name: "assets/minecraft/textures/gui/title/background (the title panorama)", isOptional: true))
        }

        // About as many files as the preparation made. The count is a lower bound that leaves room for names that differ only
        // by case (the phone's file system folds them into one), so a few missing files pass here: the tables above are what
        // catches those. Many missing files are a folder that only partly got across.
        progress?(0.95, "Counting files")
        if let made = (manifest["resource_files"] as? NSNumber)?.intValue, made > 0 {
            var found = fm.fileExists(atPath: path("pack.png")) ? 1 : 0
            for folder in ["assets", "data"] {
                guard let en = fm.enumerator(at: URL(fileURLWithPath: path(folder)), includingPropertiesForKeys: [.isRegularFileKey], options: []) else { continue }
                for case let url as URL in en where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { found += 1 }
            }
            checked += found
            let slack = max(50, made / 200)
            if found + slack < made {
                problems.append(GameFileProblem(kind: .short, name: "About \(made - found) of the \(made) game files did not get across (found \(found))."))
            }
        }
        progress?(1, "")
        return report(problems, checked: checked, bytes: hashedBytes)
    }

    /// A file's SHA-256 as lower-case hex, read a megabyte at a time (the collision table is large). `read` gets each chunk's size.
    nonisolated static func sha256(of path: String, read: (Int64) -> Void) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while true {
            let chunk: Data? = autoreleasepool { try? h.read(upToCount: 1 << 20) }
            guard let c = chunk, !c.isEmpty else { break }
            hasher.update(data: c)
            read(Int64(c.count))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// The verification the launcher shows: one at a time, run the first time these game files are sensed (and again whenever
/// they are replaced, which changes the manifest's signature), when the start-up watch asks for it, and from Diagnostics.
@MainActor
final class FilesVerification: ObservableObject {
    static let shared = FilesVerification()

    enum Phase: Equatable {
        case idle
        case running(Double, String)
        case done(VerifyReport)
    }

    @Published private(set) var phase: Phase = .idle

    var isRunning: Bool { if case .running = phase { return true } else { return false } }
    /// The last report, when it is for the files that are there now.
    var report: VerifyReport? { if case .done(let r) = phase { return r } else { return nil } }
    /// Only a failed report: something the game needs is missing or changed.
    var failed: VerifyReport? { if let r = report, !r.ok { return r } else { return nil } }

    private var reportPath: String { (LauncherFile.root as NSString).appendingPathComponent("verify-report.json") }

    private func load() -> VerifyReport? {
        guard let d = FileManager.default.contents(atPath: reportPath) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(VerifyReport.self, from: d)
    }

    private func save(_ r: VerifyReport) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(r) { try? d.write(to: URL(fileURLWithPath: reportPath), options: .atomic) }
    }

    /// Called whenever the files were looked at and found ready. A report kept for exactly these files is shown as it was;
    /// files never verified (the first time they are sensed, or after they were replaced) are verified now.
    func noticeFiles(resources: String) {
        guard let sig = LauncherState.manifestSignature(resources) else { return }
        refreshFreshness(resources: resources, signature: sig)
        guard !isRunning else { return }
        if let r = report, r.signature == sig { return }
        if let r = load(), r.signature == sig { phase = .done(r); return }
        start(resources: resources)
    }

    /// Verifies now (a person asked, or the files are new).
    func start(resources: String) {
        guard !isRunning, let sig = LauncherState.manifestSignature(resources) else { return }
        phase = .running(0, "")
        Task.detached(priority: .utility) {
            let result = GameFilesVerifier.run(resources: resources, signature: sig) { f, name in
                Task { @MainActor in
                    if case .running = FilesVerification.shared.phase { FilesVerification.shared.phase = .running(f, name) }
                }
            }
            await MainActor.run { FilesVerification.shared.finish(result) }
        }
    }

    /// Verifies these files now and waits for the report; nil when there is no manifest to verify. A report kept for older
    /// files never answers for these: the phase is reset before the run starts.
    func verified(resources: String) async -> VerifyReport? {
        guard LauncherState.manifestSignature(resources) != nil else { return nil }
        if !isRunning { phase = .idle }
        start(resources: resources)
        guard isRunning else { return nil }
        return await withCheckedContinuation { continuation in
            var token: AnyCancellable?
            token = $phase.sink { phase in
                if case .done(let report) = phase {
                    token?.cancel()
                    continuation.resume(returning: report)
                }
            }
        }
    }

    /// A verification made somewhere else (the Diagnostics check) is the answer here too.
    func adopt(_ r: VerifyReport) { finish(r) }

    private func finish(_ r: VerifyReport) {
        save(r)
        phase = .done(r)
        if r.ok { Haptics.success() } else { Haptics.warning() }
    }

    // MARK: how current the files are

    /// Whether the prepared folder was made by the preparer this build expects (`GameFilesFreshness`): two small files, read
    /// once per manifest signature, off the main thread.
    @Published private(set) var freshness: FilesFreshness?
    private var freshnessSignature: String?

    /// What the Play tab warns about: files that are out of date (or may be) and that the person has not dismissed.
    var staleWarning: FilesFreshness? {
        guard let f = freshness, f.needsAction, LauncherFile.get("staleNoticeDismissed") != f.dismissalKey else { return nil }
        return f
    }

    func dismissStaleWarning() {
        guard let f = freshness else { return }
        LauncherFile.set("staleNoticeDismissed", f.dismissalKey)
        objectWillChange.send()
    }

    private func refreshFreshness(resources: String, signature: String) {
        guard freshnessSignature != signature else { return }
        freshnessSignature = signature
        Task.detached(priority: .utility) {
            let result = GameFilesFreshness.read(resources: resources, signature: signature)
            await MainActor.run {
                if FilesVerification.shared.freshnessSignature == signature { FilesVerification.shared.freshness = result }
            }
        }
    }

    /// The files were replaced or deleted: the old answer is about files that are gone.
    func forget() {
        freshness = nil
        freshnessSignature = nil
        guard phase != .idle || FileManager.default.fileExists(atPath: reportPath) else { return }
        try? FileManager.default.removeItem(atPath: reportPath)
        phase = .idle
    }
}
