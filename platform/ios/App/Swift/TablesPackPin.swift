import Foundation

/// The tables pack this build downloads (docs/superpowers/specs/2026-12-15-prepare-on-phone-design.md): only what the Java
/// exporters and the data generator compute, made by CI (`.github/workflows/tables-pack.yml`), holding nothing of Mojang's.
///
/// The hash is all zeros until the owner publishes a release and writes its SHA256SUMS line here. While it is zeros the
/// pack counts as unpublished and the app never tries to download it.
enum TablesPackPin {
    static let version = "26.3"
    /// `OUTPUT_VERSION` of horizon-prepare this pack was made with (checked against the Rust source by tests/tables_pack_check.py).
    static let outputVersion = 5
    static let sha256 = "0000000000000000000000000000000000000000000000000000000000000000"
    static let url = URL(string: "https://github.com/Hocine123321/iMC-horizon/releases/download/tables-26.3-o5/tables-26.3-o5.zip")!

    static var published: Bool { sha256 != String(repeating: "0", count: 64) }
    static var fileName: String { "tables-\(version)-o\(outputVersion).zip" }
}
