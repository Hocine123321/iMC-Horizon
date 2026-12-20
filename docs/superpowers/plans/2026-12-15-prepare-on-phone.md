# Prepare on the phone: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A player with an iPhone and a Minecraft account that owns Java Edition downloads the game from Mojang and gets a playable Horizon folder with no computer, for vanilla 26.3; plus a time-capped Zero JVM spike that decides whether mods can follow.

**Architecture:** CI runs a normal preparation once and packs only the Java-computed outputs into a tables pack (`pack-facts`). On the phone, a Rust `assemble` runs only the Rust stages of `horizon-prepare` (client assets, sounds, data, worldgen bundles and tables) on the player's own downloaded jars, places the verified tables pack, and writes the manifest last. The launcher drives download, pack download, assemble and verify behind the existing greyed Download button.

**Tech Stack:** Rust (`horizon-prepare`, `horizon-ios-bridge`), Swift/Obj-C launcher (`platform/ios/App`), Python dev tools in `tools/`, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-15-prepare-on-phone-design.md`

## Global Constraints

- No Mojang file (jar, asset, sound, class) is committed or hosted; the tables pack holds none (it is computed from them; whether that counts as Mojang's content is a legal question for the owner), and the packer refuses any entry byte-equal to a member of the pinned client or server jar.
- The data generator's reports (registries, commands, item components) go in the pack (owner decision 2026-12-15).
- Vanilla `26.3` only; `pack-facts` takes the version as a parameter, no CI matrix.
- The assembled folder is the same layout a desktop prepare writes: manifest `schema` = `SCHEMA` (7), stamp `horizon-prepare.json` with `output_version` = `OUTPUT_VERSION` (5); the manifest is written last.
- CI is the only Swift/Obj-C compile check. No dependency or `Cargo.lock` change without the owner's approval (Task 6 is gated on it). No Zero JVM or libffi enters the app.
- `horizon/` edits stay small and documented in `docs/HORIZON_CHANGES.md`; new files in `horizon-prepare` get a row there. Never `sleep`/poll builds; run `cargo check -p horizon-prepare` while editing, the full test once at the end.
- Mods are out of scope until the Zero spike reports; a mod port is never published.
- Until publishing is approved by the owner in writing for a given release, tables-pack releases are drafts or private and the app's `Features.gameDownload` stays `false`.

## Review Focus

- Free space runs out mid-assemble: stop, delete the partial folder, say how much room is needed; no manifest left behind.
- iOS kills the app (jetsam) or the player force-quits mid-assemble: next launch finds no manifest, offers "Prepare again", never starts the game.
- A pack for another Minecraft version, `SCHEMA` or `OUTPUT_VERSION` (after an app update): refused with a message naming both versions, not a title-screen stall.
- A downloaded pack whose SHA-256 differs from the pinned value, or a truncated download: refused, deleted, retried.
- A Mojang download whose hash differs from `research-lock.json` (Mojang re-issued a file): assemble refuses and names the file.
- The account does not own Java Edition, or the ownership check cannot be reached: the flow stops before any download; offline never counts as "owns".
- A pack entry that equals a jar member, or a path with `..` or an absolute path: packer and assembler both refuse.

---

### Task 1: Read upstream #1750 and prove prepares are reproducible

**Files:**
- Create: `tools/compare_prepared.py`, `tools/tests/test_compare_prepared.py`
- Modify: `docs/superpowers/specs/2026-12-15-prepare-on-phone-design.md` (append a "#1750 findings" section)

**Interfaces:**
- Produces: `compare_prepared.py A B [--normalise FILE]` exits 0 when folders `A` and `B` hold the same relative paths with the same SHA-256, after the normalising list; exits 1 and prints each difference otherwise. Later tasks call it.

- [ ] **Step 1:** Read upstream issue #1750 and any branch or PR it links (`gh issue view 1750 --repo arismoko/horizon`, then the linked work). Write what exists (format, commands, allow-list) in the spec's new "#1750 findings" section. If upstream has an implementation, Tasks 2 and 3 adopt its format and names; replace the names below accordingly and say so in the commit.
- [ ] **Step 2: Write failing tests** in `tools/tests/test_compare_prepared.py`: `test_identical_folders_pass`, `test_extra_file_is_reported`, `test_changed_byte_is_reported`, `test_normalised_field_is_ignored` (a JSON key listed in the normalise file differs, exit 0), `test_ignore_list_cannot_hide_a_missing_file`.
- [ ] **Step 3:** Run `python3 -m unittest tools.tests.test_compare_prepared -v`; expect FAIL (module missing).
- [ ] **Step 4:** Implement `compare_prepared.py` (walk both trees, hash with SHA-256, JSON-key normalisation by dotted path from a small text file).
- [ ] **Step 5:** Run the tests; expect PASS.
- [ ] **Step 6:** On a machine with the player's Minecraft (the owner's PC or a CI runner that downloads from Mojang, nothing committed): prepare 26.3 twice into two folders and run `compare_prepared.py A B`. Every surviving difference goes into `tools/prepare_normalise.txt` with a one-line reason. Done when two prepares compare equal with only that list.
- [ ] **Step 7: Commit** `tools/compare_prepared.py tools/tests/test_compare_prepared.py tools/prepare_normalise.txt` and the spec section.

### Task 2: `pack-facts`, the tables pack writer

**Files:**
- Create: `horizon/crates/horizon-prepare/src/tables.rs`
- Modify: `horizon/crates/horizon-prepare/src/lib.rs` (`mod tables; pub use tables::{pack_facts, TablesIndex};`), `src/main.rs` (subcommand `pack-facts`), `docs/HORIZON_CHANGES.md`

**Interfaces:**
- Consumes: a prepared resources folder (`resources_dir(...)`), its manifest key `resource_files`, the pinned client and server jars.
- Produces:
  - `pub struct TablesIndex { pub minecraft: String, pub schema: i64, pub output_version: u32, pub files: Vec<(String, String)> }` (relative path, SHA-256 hex), serialised as `tables-index.json` at the pack's root.
  - `pub fn pack_facts(resources: &Path, jars: &[&Path], minecraft: &str, out: &Path) -> Result<TablesIndex, String>`
  - `pub fn read_index(pack: &Path) -> Result<TablesIndex, String>`
  - CLI: `horizon-prepare pack-facts --output PATH --pack PATH`.

- [ ] **Step 1: Write failing tests** in `tables.rs` `#[cfg(test)]` using temp folders and a tiny synthetic jar built with the `zip` crate: `pack_holds_only_computed_files` (copied asset files and anything counted by `resource_files` are absent), `pack_refuses_a_file_equal_to_a_jar_member`, `pack_refuses_unsafe_paths`, `index_records_sha256_schema_and_output_version` (expects `SCHEMA` and `OUTPUT_VERSION`), `read_index_rejects_a_changed_entry`.
- [ ] **Step 2:** `cargo test -p horizon-prepare --lib tables::` expect FAIL.
- [ ] **Step 3: Implement `pack_facts`:** table files = every file in `resources` that is not a client-asset copy (the set `extract_client_resources` writes) and is not the manifest or stamp; write them to a zip (deflate) plus `tables-index.json`. The exact set is verified in Step 5.
- [ ] **Step 4:** Run the tests; expect PASS.
- [ ] **Step 5:** On a prepared 26.3 folder (Task 1 Step 6), run `horizon-prepare pack-facts`, list the result, and check the pack is small (expect tens of MB, not hundreds) and contains no `assets/`, `sounds` or `.ogg`. Record the file list in the spec.
- [ ] **Step 6: Commit** the crate files, CHANGES row and spec note.

### Task 3: `assemble`, the Rust-only preparation

**Files:**
- Create: `horizon/crates/horizon-prepare/src/assemble.rs`
- Modify: `src/lib.rs` (split the Rust stages out of `steps`), `src/main.rs` (subcommand), `docs/HORIZON_CHANGES.md`

**Interfaces:**
- Consumes: `tables::read_index`, existing `artifacts::verify`, `extract_client_resources`, `worldgen_bundles`, `worldgen_tables`, `sounds::*`, `check::write_stamp`-style stamp writer.
- Produces:
  - `pub struct AssembleOptions { pub root: PathBuf, pub tables: PathBuf, pub minecraft_dir: Option<PathBuf>, pub inputs: artifacts::Inputs, pub output: Option<PathBuf> }`
  - `pub fn assemble(options: &AssembleOptions, log: Log, progress: Progress) -> Result<PathBuf, String>`
  - CLI: `horizon-prepare assemble --tables PATH [same input flags as prepare] [--output PATH] [--progress json]`.

- [ ] **Step 1: Write failing tests:** `assemble_refuses_a_pack_for_another_version`, `assemble_refuses_a_stale_output_version`, `assemble_refuses_a_changed_table_file`, `assemble_leaves_no_manifest_when_a_stage_fails` (inject a failing stage; assert no `horizon-resources.json` and no stamp), `assemble_removes_a_partial_folder_it_created`, `assemble_reports_needed_space_before_writing` (a folder with too little free space is simulated by a size check function taking the free-bytes value as a parameter).
- [ ] **Step 2:** `cargo test -p horizon-prepare --lib assemble::` expect FAIL.
- [ ] **Step 3: Refactor `steps`** minimally so the `files` lane body plus `worldgen_tables` are callable as `fn rust_stages(run: &Run) -> Result<Entries, String>`; the JVM lanes stay as they are (a small `horizon/` diff, documented).
- [ ] **Step 4: Implement `assemble`:** verify pack index (version, `SCHEMA`, `OUTPUT_VERSION`, every SHA-256) before writing anything; check free space; build a `Run` with no JVM; run `rust_stages`; copy tables (datagen reports to `local/datagen/out/reports`, the rest into the resources folder); write the manifest and stamp last. Any error removes what this call created.
- [ ] **Step 5:** Run the tests; expect PASS. Run `cargo check -p horizon-prepare --target aarch64-apple-ios` where available; otherwise confirm no `libc`-only code is reached (`libc` is cfg'd to linux/macos).
- [ ] **Step 6: Commit.**

### Task 4: Assembled equals prepared (desktop gate)

**Files:**
- Create: `.github/workflows/tables-equivalence.yml`
- Modify: `docs/IOS_PREPARE_WITHOUT_JIT.md` (status block pointing to the spec)

**Interfaces:**
- Consumes: Tasks 1 to 3. Produces: a manually dispatched workflow that downloads 26.3 from Mojang on the runner (nothing committed), prepares, runs `pack-facts`, assembles from that pack into a second folder, and runs `compare_prepared.py` with `tools/prepare_normalise.txt`.

- [ ] **Step 1:** Write the workflow (macOS-latest, `workflow_dispatch` only); fail if the compare exits non-zero; upload the pack as a run artifact, not a release.
- [ ] **Step 2:** Dispatch it (`gh workflow run tables-equivalence`), wait once for the result, no polling. Expected: green. Any difference is either fixed in `assemble` or added to the normalise list with a reason.
- [ ] **Step 3: Commit.**

### Task 5: Tables pack release workflow (draft only)

**Files:**
- Create: `.github/workflows/tables-pack.yml`
- Modify: `research-lock.json` is **not** touched here; the pack's SHA-256 is recorded in `platform/ios/App/Swift/TablesPackPin.swift` in Task 7.

**Interfaces:**
- Produces: a `workflow_dispatch` job that runs `pack-facts` for a given version and creates a **draft** GitHub release `tables-<version>-o<OUTPUT_VERSION>` with the pack and a `SHA256SUMS` asset.

- [ ] **Step 1:** Write the workflow; it never marks a release non-draft.
- [ ] **Step 2:** Dispatch once; check the draft release has the pack, the sums file, and that the pack's index matches Task 2's test expectations (`python3 tools/check_pack_index.py` is not needed: use `horizon-prepare assemble --tables` dry run from Task 4).
- [ ] **Step 3: Commit.** Publishing a release is the owner's action, not a step here.

### Task 6: iOS bridge entry point (gated on owner approval of the lockfile change)

**Files:**
- Modify: `horizon/platform/ios-bridge/Cargo.toml` (path dependency on `horizon-prepare`), `horizon/platform/ios-bridge/src/lib.rs`, `Cargo.lock`, `docs/HORIZON_CHANGES.md`
- Create: `platform/ios/App/Assembler.h`, `platform/ios/App/Assembler.m`

**Interfaces:**
- Produces (C): `bool horizon_ios_assemble(const char *root, const char *tables, const char *game_dir, const char *output, void (*progress)(float, const char *), char *error, size_t error_cap)`; Obj-C: `@interface HZAssembler : NSObject` with `+ (void)assembleWithRoot:tables:gameDir:output:progress:completion:` running on a background queue and honouring cancel via `+ (void)cancel`.

- [ ] **Step 1: Ask the owner to approve the `Cargo.lock` change** (the new path dependency edge). Do not continue without a yes.
- [ ] **Step 2: Write a failing test** `ios_bridge_assemble_reports_a_refusal` (host build, calls the Rust function with a pack for another version, expects `false` and the refusal text in `error`).
- [ ] **Step 3:** Implement `horizon_ios_assemble` over `assemble::assemble`; cancel flag checked between stages; no panic crosses the boundary (`catch_unwind`).
- [ ] **Step 4:** Implement `HZAssembler` (Obj-C) calling it. CI compiles it; add `platform/ios/tests/assembler_wiring_check.py` asserting the symbol is declared in `.h`, defined in `lib.rs`, and referenced in `Assembler.m`.
- [ ] **Step 5:** Run the Rust test and the Python check; expect PASS. **Commit.**

### Task 7: Launcher flow (dark behind the greyed button)

**Files:**
- Create: `platform/ios/App/Swift/TablesPack.swift`, `platform/ios/App/Swift/TablesPackPin.swift`, `platform/ios/tests/tables_pack_check.py`
- Modify: `platform/ios/App/Swift/DownloadPage.swift`, `platform/ios/App/Swift/Features.swift` (stays `false`), `docs/LAUNCHER.md`, `docs/IOS_DOWNLOAD_PLAN.md`

**Interfaces:**
- Produces: `enum TablesPackPin { static let version: String; static let sha256: String; static let url: URL }`; `struct TablesPack { static func fetch(to: URL, progress: (Double) -> Void) async throws -> URL }` (downloads, verifies SHA-256 with CryptoKit, deletes on mismatch); `DownloadCenter.start()` extended to: ownership check (`AccountClient recheck`) -> game download (existing) -> `TablesPack.fetch` -> `HZAssembler` -> `FilesVerification` -> ready.

- [ ] **Step 1: Write the failing Python check** `tables_pack_check.py`: pin constants present and 64 hex; `DownloadCenter` calls the ownership check before any download; error strings exist for no ownership, no space, bad hash, version mismatch; `Features.gameDownload` is `false`.
- [ ] **Step 2:** Run it; expect FAIL.
- [ ] **Step 3:** Implement `TablesPack.swift` and the flow in `DownloadPage.swift` (progress per phase, cancel, retry; the PC import path unchanged; a partial assemble folder removed on cancel).
- [ ] **Step 4:** Run the check and the existing `download_plan_check.py`, `downloader_check.py`; expect PASS. CI compiles the Swift after the push.
- [ ] **Step 5: Commit.**

### Task 8: Freshness and the switch

**Files:**
- Modify: `platform/ios/App/Swift/GameFilesFreshness.swift` (nothing new if it already reads the stamp), `platform/ios/tests/files_freshness_check.py`, `README.md` (status row), `docs/NEXT_STEPS.md`

- [ ] **Step 1:** Add to `files_freshness_check.py` a case: pinned pack `OUTPUT_VERSION` higher than the stamp's reads as "out of date" with the "prepare again" action offering re-assemble.
- [ ] **Step 2:** Run it; expect FAIL then PASS after wiring `TablesPackPin` into `GameFilesFreshness.assess`.
- [ ] **Step 3:** Flip `Features.gameDownload` to `true` only after: Task 4 green, a published (non-draft) release approved by the owner, and one real run on the phone (download, assemble, play) recorded in `docs/ios-evidence/`. Until then leave it `false` and say so in the README row.
- [ ] **Step 4: Commit.**

### Task 9: Zero JVM spike (throwaway, capped)

**Files:**
- Create: `.github/workflows/zero-jvm-spike.yml`, `docs/ios-evidence/zero-jvm-spike.md`

**Interfaces:**
- Consumes: the macOS leg of `.github/workflows/java25-ios-build.yml`. Produces: numbers (wall time, peak RSS, pass/fail) for the block-facts exporter and the full server lane.

- [ ] **Step 1:** Copy the macOS leg, build with `--with-jvm-variants=zero` and libffi (CI-only install), run one exporter via `horizon-prepare` with `--java-home` pointing at the Zero build, and `/usr/bin/time -l` around it.
- [ ] **Step 2:** Two CI iterations at most to get it building; if it does not, write that in the evidence file and stop.
- [ ] **Step 3:** If it builds, run the full server lane; record time and peak memory. The gate is the spec's (a few minutes, under about 1.5 GB); a slow or large Mac result means not viable on an A14.
- [ ] **Step 4:** Write the result and a recommendation in `docs/ios-evidence/zero-jvm-spike.md`; the owner decides what follows. **Commit** the workflow and the note; nothing else ships.

---

## Self-review

- Spec coverage: pack-facts (T2), assemble (T3), check (T1, T4), hosting as draft (T5), launcher flow and ownership reuse (T7), stale-files (T8), spike (T9), upstream-first and reproducibility-first (T1), interim distribution and dark launch (Global Constraints, T5, T7, T8).
- Types: `TablesIndex`, `AssembleOptions`, `assemble`, `horizon_ios_assemble`, `HZAssembler`, `TablesPackPin`, `TablesPack` are defined once and used with the same names.
- Proportion: tasks carry signatures, test names and commands, no bodies.
