import Foundation

/// The Minecraft version this launcher serves. Every screen that names it reads this, so a version bump is one line here
/// (plus the places outside Swift: ModrinthClient.m's search, the CI workflow, the docs).
enum GameVersion {
    static let minecraft = "26.3"
}

/// Features that are written but not proven on a phone. The rule (owner, 2026-12-19): such a feature ships behind a switch in
/// Developer options (DeveloperPage, section "In testing"), off by default, saved in launcher.txt and cleared by Reset launcher
/// settings, and it is listed in docs/LAUNCHER.md. Never a compile-time constant: a testing build must be able to turn it on.
enum Features {
    /// Downloading Minecraft's files from Mojang and preparing them on the phone. Written (DownloadPlan, Downloader,
    /// DownloadPage, TablesPack, the bridge's assemble), but not yet run on a phone and the tables pack is unpublished
    /// (TablesPackPin). Until the owner moves it out of Developer options, the game files come from a folder prepared on a
    /// computer (docs/PC_PREPARATION_GUIDE.md).
    static var gameDownload: Bool { Prefs.shared.devGameDownload }

    /// What the greyed-out download says.
    static let gameDownloadReason = "Not available yet. Import a folder prepared on a computer instead (a tester can turn it on in Developer options)."
}
