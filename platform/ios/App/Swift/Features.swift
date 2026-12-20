import Foundation

/// The Minecraft version this launcher serves. Every screen that names it reads this, so a version bump is one line here
/// (plus the places outside Swift: ModrinthClient.m's search, the CI workflow, the docs).
enum GameVersion {
    static let minecraft = "26.3"
}

/// The rule for a feature that is written but not proven on a phone (owner, 2026-12-19): it ships behind a switch in Developer
/// options (DeveloperPage, section "In testing"), off by default, saved in launcher.txt and cleared by Reset launcher settings,
/// and it is listed in docs/LAUNCHER.md. Never a compile-time constant: a testing build must be able to turn it on. Nothing is
/// in testing right now: the download on the phone left Developer options on 2026-12-20.
