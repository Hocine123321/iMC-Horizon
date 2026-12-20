import Foundation

/// The tables pack this build downloads (docs/superpowers/specs/2026-12-15-prepare-on-phone-design.md): only what the Java
/// exporters and the data generator compute, made by CI (`.github/workflows/tables-pack.yml`), holding nothing of Mojang's.
///
/// The hash is all zeros until a release exists and its SHA256SUMS line is written here; while it is zeros the pack counts as
/// unpublished and the app never tries to download it. 2026-12-20: the hash is `tables-26.3-o5`'s (CI run 50617981972, 4,174,223
/// bytes, assembled equals prepared). The release is a DRAFT until the owner publishes it; until then the download answers 404
/// and the app reports that it could not fetch the tables. Only the owner publishes it.
enum TablesPackPin {
    static let version = "26.3"
    /// `OUTPUT_VERSION` of horizon-prepare this pack was made with (checked against the Rust source by tests/tables_pack_check.py).
    static let outputVersion = 5
    static let sha256 = "752d6734e268b5d85c8b9c4d147bae588d8e36d80de898c6bb487c651a2fa9e7"
    static let url = URL(string: "https://github.com/Hocine123321/iMC-horizon/releases/download/tables-26.3-o5/tables-26.3-o5.zip")!

    static var published: Bool { sha256 != String(repeating: "0", count: 64) }
    static var fileName: String { "tables-\(version)-o\(outputVersion).zip" }
}
