import CryptoKit
import Foundation

enum TablesPackError: LocalizedError {
    case notPublished
    case badStatus(Int)
    case hashMismatch
    case noSpace(needed: Int64, free: Int64)
    case versionMismatch(pack: String, app: String)
    case assembleUnavailable
    case assembleFailed(String)

    var errorDescription: String? {
        switch self {
        case .notPublished:
            return "The tables for the game files have not been published yet."
        case .badStatus(let code):
            return "The tables pack could not be downloaded (the server answered \(code))."
        case .hashMismatch:
            return "The downloaded tables pack does not match the one this app expects, so it was deleted. Try again."
        case .noSpace(let needed, let free):
            return "Not enough space to prepare the game files: \(ByteText.string(needed)) needed, \(ByteText.string(free)) free."
        case .versionMismatch(let pack, let app):
            return "The tables pack is for another version (\(pack)); this app plays \(app)."
        case .assembleUnavailable:
            return "This build cannot prepare the game files on the phone yet."
        case .assembleFailed(let message):
            return message
        }
    }
}

/// Downloads the tables pack and checks it against the pinned SHA-256 (`TablesPackPin`).
enum TablesPack {
    static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Fetches the pack to `destination` (replacing a file already there), verifies it and returns it. A download that
    /// differs from the pin, or that stops half way, leaves nothing behind. `progress` gets 0...1.
    static func fetch(to destination: URL, progress: @escaping (Double) -> Void) async throws -> URL {
        guard TablesPackPin.published else { throw TablesPackError.notPublished }
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partial = destination.appendingPathExtension("part")
        try? fm.removeItem(at: partial)
        guard fm.createFile(atPath: partial.path, contents: nil) else {
            throw TablesPackError.assembleFailed("Could not write \(partial.lastPathComponent).")
        }
        do {
            let (bytes, response) = try await URLSession.shared.bytes(from: TablesPackPin.url)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw TablesPackError.badStatus(http.statusCode) }
            let total = response.expectedContentLength
            let out = try FileHandle(forWritingTo: partial)
            defer { try? out.close() }
            var buffer = Data()
            var done: Int64 = 0
            for try await byte in bytes {
                buffer.append(byte)
                if buffer.count >= 1 << 16 {
                    try out.write(contentsOf: buffer)
                    done += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    try Task.checkCancellation()
                    if total > 0 { progress(min(1, Double(done) / Double(total))) }
                }
            }
            try out.write(contentsOf: buffer)
            guard try sha256Hex(of: partial) == TablesPackPin.sha256 else { throw TablesPackError.hashMismatch }
            try? fm.removeItem(at: destination)
            try fm.moveItem(at: partial, to: destination)
            progress(1)
            return destination
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
    }
}

/// Prepares the game folder on the phone with no Java: horizon-prepare's `assemble` (the Rust stages plus the tables pack), through
/// `HZAssembler` and the bridge's `horizon_ios_assemble`. It runs off the main thread; a stop of the calling task reaches the Rust
/// side between its steps and leaves the folder unprepared (the manifest is written last).
enum PhoneAssembler {
    static var available: Bool { true }

    /// `gameFolder` is the launcher-layout folder HZDownloader fills; the server jar is read from its `versions/<v>/<v>-server.jar`.
    /// `serverJar` is that path, kept for the caller's own checks. Working files go to `Horizon/prepare`.
    static func run(gameFolder: String, serverJar: String, pack: URL, resources: String, freeBytes: Int64,
                    progress: @escaping (Double, String) -> Void) async throws {
        guard FileManager.default.fileExists(atPath: serverJar) else {
            throw TablesPackError.assembleFailed("The server file is missing from the download, so the game files cannot be prepared. Download again.")
        }
        let work = (LauncherFile.root as NSString).appendingPathComponent("prepare")
        let reason: String? = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                HZAssembler.assemble(withRoot: work, tables: pack.path, gameDir: gameFolder, output: resources,
                                     freeBytes: UInt64(max(0, freeBytes)), progress: { fraction, line in
                    progress(fraction, line)
                }, completion: { error in
                    continuation.resume(returning: error)
                })
            }
        } onCancel: {
            HZAssembler.cancel()
        }
        if let reason {
            if reason == "Stopped" { throw CancellationError() }
            throw TablesPackError.assembleFailed(reason)
        }
    }
}
