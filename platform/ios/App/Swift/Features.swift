import Foundation

/// The Minecraft version this launcher serves. Every screen that names it reads this, so a version bump is one line here
/// (plus the places outside Swift: ModrinthClient.m's search, the CI workflow, the docs).
enum GameVersion {
    static let minecraft = "26.3"
}

/// Switches for features that are written but not usable yet. One place, so turning one back on is a one-line change.
enum Features {
    /// Downloading Minecraft's files from Mojang. The download is written (DownloadPlan, Downloader, DownloadPage), but the
    /// downloaded files still have to be prepared into Horizon's game files, and nothing on the phone can do that yet (it
    /// needs a Java runtime and JIT; docs/IOS_PREPARE_WITHOUT_JIT.md). Until it can, the launcher greys the download out
    /// and the game files come from a folder prepared on a computer (docs/PC_PREPARATION_GUIDE.md).
    static let gameDownload = false

    /// What the greyed-out download says.
    static let gameDownloadReason = "Not available yet. Import a folder prepared on a computer instead."
}
