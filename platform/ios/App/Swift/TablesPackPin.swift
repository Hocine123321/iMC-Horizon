import Foundation

/// The tables pack this build downloads (docs/superpowers/specs/2026-12-15-prepare-on-phone-design.md): only what the Java
/// exporters and the data generator compute, made by CI (`.github/workflows/tables-pack.yml`). It holds no jar, class, texture, sound, language file or other asset, and no file identical to a jar member. It is computed from Mojang's game files, so whether the result counts as Mojang's content is a legal question for the owner (docs/ios-evidence/tables-equivalence.md).
///
/// The release is public: `tables-26.3-o5`, built by CI (run 50617981972, 4,174,223 bytes; an assembled folder equals a prepared
/// one), published by the owner on 2026-12-20. The hash is its SHA256SUMS line. A pack with a hash of all zeros counts as
/// unpublished and is never downloaded; a new `OUTPUT_VERSION` means a new release, a new tag and a new line here.
enum TablesPackPin {
    static let version = "26.3"
    /// `OUTPUT_VERSION` of horizon-prepare this pack was made with (checked against the Rust source by tests/tables_pack_check.py).
    static let outputVersion = 5
    static let sha256 = "752d6734e268b5d85c8b9c4d147bae588d8e36d80de898c6bb487c651a2fa9e7"
    static let url = URL(string: "https://github.com/Hocine123321/iMC-horizon/releases/download/tables-26.3-o5/tables-26.3-o5.zip")!

    static var published: Bool { sha256 != String(repeating: "0", count: 64) }
    static var fileName: String { "tables-\(version)-o\(outputVersion).zip" }
}
