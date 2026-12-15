import Foundation

/// How current the prepared game files are for this build, read from the two small files a preparation leaves beside the data:
/// `horizon-resources.json` (its `schema`, the layout, and `minecraft`) and `horizon-prepare.json` (the stamp: the preparer's
/// `output_version`, which is the "exporter version" the preparer bumps whenever the prepared files change). It reads no table
/// and hashes nothing, so it is cheap; `GameFilesVerifier` is the slow check of whether the files are all there.
struct FilesFreshness: Codable, Equatable {
    enum Kind: String, Codable {
        case current
        /// Made by an older preparer or layout, or for another Minecraft version: the game may not start.
        case outdated
        /// No stamp: the folder predates output versions, or the stamp did not get across. Cannot tell.
        case unknown
        /// Made by a newer preparer than this build knows. Usually fine; nothing to warn about.
        case newer
    }

    var signature: String
    var kind: Kind
    /// One short sentence per finding, for a person.
    var reasons: [String]

    /// The Play tab shows a card and Play asks first.
    var needsAction: Bool { kind == .outdated || kind == .unknown }

    /// "Prepared by an older Horizon: output version 3, this build needs 5."
    var summary: String { reasons.joined(separator: " ") }

    /// What a dismissal is remembered against: these files, in this state.
    var dismissalKey: String { "\(signature)-\(kind.rawValue)" }
}

enum GameFilesFreshness {
    /// What this build was made for. They must equal `SCHEMA` and `OUTPUT_VERSION` in
    /// horizon/crates/horizon-prepare/src/lib.rs; platform/ios/tests/files_freshness_check.py fails when they do not.
    nonisolated static let schema = 7
    nonisolated static let outputVersion = 5

    /// The stamp file beside `horizon-resources.json` (`STAMP` in horizon-prepare's check.rs).
    nonisolated static let stampName = "horizon-prepare.json"

    /// The numbers of a manifest and a stamp, judged against what this build expects. Pure, so the rules can be tested.
    nonisolated static func assess(manifest: [String: Any], stamp: [String: Any]?, signature: String,
                                   minecraft: String = GameVersion.minecraft) -> FilesFreshness {
        func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue }
        var outdated: [String] = []
        var kind = FilesFreshness.Kind.current
        var notes: [String] = []

        if let found = int(manifest["schema"]) {
            if found != schema { outdated.append("Older file layout (schema \(found), this build reads \(schema)).") }
        } else {
            outdated.append("The files carry no layout number (this build reads schema \(schema)).")
        }

        if let made = manifest["minecraft"] as? String, made != minecraft {
            outdated.append("Prepared for Minecraft \(made), this build plays \(minecraft).")
        }

        if let made = int(stamp?["output_version"]) {
            if made < outputVersion {
                outdated.append("Prepared by an older Horizon: output version \(made), this build needs \(outputVersion).")
            } else if made > outputVersion {
                kind = .newer
                notes.append("Prepared by a newer Horizon (output version \(made), this build knows \(outputVersion)).")
            }
        } else {
            notes.append("These files do not say which Horizon prepared them, so they may be older than this build needs.")
            if outdated.isEmpty { kind = .unknown }
        }

        if !outdated.isEmpty { return FilesFreshness(signature: signature, kind: .outdated, reasons: outdated) }
        return FilesFreshness(signature: signature, kind: kind, reasons: notes)
    }

    /// Reads the manifest and the stamp of `resources`. Nil when the manifest cannot be read as JSON: the verification names that.
    nonisolated static func read(resources: String, signature: String) -> FilesFreshness? {
        func json(_ name: String) -> [String: Any]? {
            guard let data = FileManager.default.contents(atPath: (resources as NSString).appendingPathComponent(name)), !data.isEmpty else { return nil }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
        guard let manifest = json("horizon-resources.json") else { return nil }
        return assess(manifest: manifest, stamp: json(stampName), signature: signature)
    }
}
