import Foundation

/// What is on the phone from the download, remembered across restarts. Without it the Download page forgot a finished download
/// when the app closed and offered "Download" again. A finished download leaves a small marker in the download folder
/// (`<root>/minecraft`), so freeing that folder (FreeUpSpace.swift) clears it too.
enum DownloadedGame {
    static func markerName(version: String) -> String { ".downloaded-\(version)" }

    /// Called when the downloader reports every file whole.
    static func markDone(gameFolder: String, version: String) {
        let url = URL(fileURLWithPath: gameFolder).appendingPathComponent(markerName(version: version))
        try? Data(version.utf8).write(to: url, options: .atomic)
    }

    /// True after a finished download. A download from before the marker existed counts too when both jars and an asset index
    /// are there (a stopped download can leave the jars without the assets, and preparing then says what is missing).
    static func isDownloaded(gameFolder: String, version: String) -> Bool {
        let fm = FileManager.default
        let marker = URL(fileURLWithPath: gameFolder).appendingPathComponent(markerName(version: version)).path
        if fm.fileExists(atPath: marker) { return true }
        func has(_ relative: String) -> Bool { fm.fileExists(atPath: (gameFolder as NSString).appendingPathComponent(relative)) }
        let indexes = (try? fm.contentsOfDirectory(atPath: (gameFolder as NSString).appendingPathComponent("assets/indexes"))) ?? []
        return has("versions/\(version)/\(version).jar") && has("versions/\(version)/\(version)-server.jar") && indexes.contains { $0.hasSuffix(".json") }
    }
}
