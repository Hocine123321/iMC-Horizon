import Foundation

/// Freeing the files downloaded from Mojang once the game is prepared (owner, 2026-12-19). The download folder
/// (`<root>/minecraft`: client and server jar, libraries, asset objects) is only needed to prepare the game again, and with the
/// sounds `assemble` copied out of it the phone holds them twice. After the game is downloaded, assembled and the prepared
/// folder passes the check, the app asks whether to remove the download folder; with less than 5 GB free it removes it without
/// asking. The switch in Settings > Game > Downloads turns all of this off. Removing it means a later repair, a new Minecraft
/// version or a Horizon update that changes the prepared output downloads the game again.
enum FreeUpSpace {
    enum Decision: Equatable { case keep, ask, removeNow }

    /// Below this much free space the files are removed without asking.
    static let lowSpaceBytes: Int64 = 5_000_000_000

    /// Pure, so the rule can be tested. `freeBytes` is 0 when the phone would not say, and that is "ask", not "low".
    static func decide(enabled: Bool, freeBytes: Int64, lowSpaceBytes: Int64 = 5_000_000_000) -> Decision {
        guard enabled else { return .keep }
        if freeBytes > 0 && freeBytes < lowSpaceBytes { return .removeNow }
        return .ask
    }

    /// `<root>/minecraft`, the one folder this ever removes.
    static func downloadFolder(root: String) -> String {
        URL(fileURLWithPath: root).appendingPathComponent("minecraft").path
    }

    /// The size of the download folder (regular files only; links are not followed).
    static func size(gameFolder: String) -> Int64 {
        guard let en = FileManager.default.enumerator(atPath: gameFolder) else { return 0 }
        var total: Int64 = 0
        for case let rel as String in en {
            let path = (gameFolder as NSString).appendingPathComponent(rel)
            if let a = try? FileManager.default.attributesOfItem(atPath: path), (a[.type] as? FileAttributeType) == .typeRegular {
                total += (a[.size] as? NSNumber)?.int64Value ?? 0
            }
        }
        return total
    }

    /// Removes the download folder and returns the bytes it held. Refuses a path that is not a real folder (a link could point
    /// anywhere). The prepared game folder, the worlds and the account are elsewhere and are not touched.
    static func remove(gameFolder: String) throws -> Int64 {
        let url = URL(fileURLWithPath: gameFolder)
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard values.isSymbolicLink != true, values.isDirectory == true else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let bytes = size(gameFolder: gameFolder)
        try FileManager.default.removeItem(at: url)
        return bytes
    }
}
