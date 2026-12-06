# Horizon iOS Implementation Roadmap

> **Path convention.** This repository keeps the upstream Horizon snapshot in `horizon/`. Source paths cited below (`crates/...`, `tools/...`, `docs/benchmark.md`, `research-lock.json`, `CLAUDE.md`, ...) are relative to `horizon/`. Paths under `docs/ios-evidence/` and the three `docs/IOS_*.md` files are relative to the repository root.

**Status (checked 2026-12-06):** The core iOS game path is established: M1–M5 are implemented, and the owner confirmed the game playable on an iPhone (2026-11-10) using files prepared on a computer. CI publishes unsigned IPAs; the newest on 2026-12-06 is **v65** (older notes that say v59 describe that day's release). This does not mean every milestone acceptance test is complete: lifecycle stress tests, measured performance baselines, and the newer launcher/Marketplace/file-manager flows still need device validation. The SwiftUI launcher, Marketplace, and file manager compile in CI and have been used on the owner's phone (owner feedback 2026-11-12 to 14: Account, Marketplace and Modrinth, file manager, Look settings, app icon; problems found were fixed in later builds), but no formal acceptance walkthrough is recorded. M8a's Java 25 runtime build exists; the device JIT test remains unresolved, so on-phone preparation (M8b) is not complete. Use the milestone table below for current status, `NEXT_STEPS.md` for the active work order, and `CODE_MAP.md` to locate the implementation. Earlier decision history remains in `IOS_DECISIONS_AND_APP_VISION.md`. This roadmap distinguishes implementation/CI evidence from physical-device validation. Companion to `IOS_FEASIBILITY_REPORT.md` (findings, labels VERIFIED / INFERRED / UNRESOLVED) and `IOS_MEMORY_STRATEGY.md`.
**Base:** upstream Horizon `2832168`, imported as `docs/HORIZON_BASELINE` (`6a824fc`, 2026-11-16). The feasibility study started from `77af961`. Minecraft 26.3, protocol 777 (`horizon/crates/horizon-core/src/version.rs`). As of 2026-12-06, `github.com/horizon-rust/horizon` answers 404.

## Ordering principles

1. **Cheapest technical proof first, external approvals last.** Milestones M0-M5 need no one's permission. Anything that depends on Mojang approval, a maintainer's legal decision, or Apple review comes after the engine is proven on a real phone.
2. **Measure before optimizing.** Footprint telemetry (M2) comes before any memory tuning (M7).
3. **Keep the fork thin and upstreamable.** Each platform fix is a small PR (the project asks for under about 500 lines, one claimed issue each). The iOS shell and the bridge crate are additive.
4. **Parity stays on desktop.** The existing harnesses need a JDK and `.local/` vanilla data. They are the spec and must not be weakened. iOS correctness is argued as "same crates pass parity on desktop, plus a small separately tested platform layer".
5. **Physical device gates.** Nothing is called "iOS support" until a signed build runs on an iPhone. Simulator results are recorded but never count as evidence for performance, memory or Metal correctness.

## Prerequisites (not engineering, but they gate the plan)

| Need | Why | Who |
|---|---|---|
| A Mac with Xcode, current stable | Linking, signing, Instruments, device deploy. This sandbox has no Apple SDK | You |
| An iPhone 12 and a way to install an unsigned IPA (AltStore, Sideloadly, a personal certificate, or similar) | Device builds. No App Store, TestFlight or paid developer programme is assumed | You |
| A second device class (a newer or lower-memory iPhone) if available | One device cannot show spread | You |
| A `.local/horizon-client/26.3` prepared on a PC/Mac | Parity runs and the M3 bootstrap path | You |
| Your own Azure app registration | **Dropped 2026-11-17:** sign-in uses the default legacy app ID most launchers use (`docs/IOS_SIGN_IN.md`) | n/a |

## Milestone overview

| # | Milestone | Current state (2026-11-14) | Needs Mac+device | Needs approval | Est. size |
|---|---|---|---|---|---|
| M0 | Baseline and decision records | Decision and design records exist; the full original desktop benchmark evidence is not confirmed here. | Mac | no | small |
| M1 | Upstream-able compile fixes (B1-B4) | **Done** for the iOS build/link; upstream PRs and the proposed macOS desktop-test job remain open. | Mac (to link) | no | small |
| M2 | Staticlib, Swift shell, Metal surface, test scene, footprint telemetry | **Core done:** the game has run on the owner's iPhone; later telemetry and launcher changes have separate validation gates. | Device | no | medium |
| M3 | Resource bootstrap from the user's PC and the engine reaching the title screen | **Core path done:** computer-prepared 26.3 files can be imported and the game is playable; on-phone preparation is M8b. | Device | no | medium |
| M3b | Base native launcher, game-file import/check and Play flow | Built and released; replaced by the SwiftUI launcher (M24 stage 2), which the owner has used on the phone. | Device | no | medium |
| M4 | Lifecycle correctness (background, foreground, memory warning) | Callbacks and save handling are implemented; deliberate lifecycle/memory-warning stress testing remains open. | Device | no | small-medium |
| M5 | Touch input, minimal mobile controls, playable singleplayer | **Done: playable on the owner's phone, and the touch controls are polished (owner, 2026-11-15).** Touch polish since the first test (touch editor overhaul, Cursor mode, calibration, Bedrock-style world controls, Shift button, built-in layouts, hold-on-air off by default): Rust logic unit-tested, `game/` glue CI-compiled; the owner considers the controls finished (2026-11-15). | Device | no | large |
| M6 | Baseline benchmark suite on device | Session-log instrumentation exists, including engine frame times since 2026-11-17 (`tools/perf_summary.py`). No completed fixed-route benchmark or GPU-memory breakdown is recorded. | Device | no | small |
| M7 | Memory and thermal tuning from M6 data | Not started; waits for measured M6 results. | Device | no | medium |
| M8a | **Spike: can an embedded Java 25 iOS runtime run `horizon-prepare`?** | Java 25 runtime built in CI; device JIT/runtime loading remains unresolved and gates phone preparation. | Device with JIT | no | small, but gates M8b |
| M8b | On-device download and preparation (owner's account, own copy, embedded JVM) | Download code/UI are implemented; Java preparation is not complete and the flow has not been run on a phone. | Device with JIT | runtime licence (the separate Azure app registration was dropped 2026-11-17; see M9) | large |
| M9 | Microsoft sign-in and ownership gate | **Built 2026-11-18.** The default app ID is the legacy `00000000402b5328`; Developer options can set another. Real-account device validation remains open. | Device | no (the Azure-app plan was dropped) | medium |
| M10 | Multiplayer, audio polish, mobile UI | Incomplete; iOS multiplayer/audio validation remains open, and multiplayer polish was later removed from the owner's active priorities. | Device | no | large |
| M11 | Distribution as a downloadable IPA | **Partial:** CI publishes unsigned IPA prereleases; signing/install guide, checksum and clean-phone acceptance test remain open. | Device | no | small |
| M12 | **Real launcher pages**: Library, Settings, Worlds, Screenshots, About | **Main parts done (owner, 2026-11-15), in use:** the launcher is remade in SwiftUI (Play, Packs, Controls, Settings; Account, Download, Game files, File manager, Diagnostics and Logs, About, Developer options). **Worlds and Screenshots pages do not exist yet.** | Device | no | medium |
| M13 | **In-app file manager** | **Done except the gaps below:** flat tinted list, rename, new folder, add files, text viewer, share, delete warnings; used on the phone. Generic folder import and quick links are missing; world/zip export is out of scope. | Device | no | medium |
| M14 | **Horizon Marketplace**: browse and install from Horizon's registry | **Partial, in use:** registry and Modrinth resource packs with paging, install, update, remove, mod switch, and project pages with a full description (Expand). Signed-project verification and installed-revocation handling remain open. | Device | no | large |
| M15 | **iOS optimisation**: return to launcher, measure, tune speed/battery, touch polish | In progress. The covered engine no longer draws while it waits for Play (2026-11-13), the launcher gives back its caches when dismissed, Lightweight visuals and lag passes are in; **no on-device benchmark or measured before/after gain is recorded.** | Device | no | large |
| M17 | **Smooth and efficient rendering**: frame pacing, 60/120 Hz, battery modes | Planned; requires M15/M6 measurements. | Device | no | medium |
| M18 | **Controller support on iOS** | Planned; first establish what the iOS build sees from GameController devices. | Device | no | medium |
| M19 | **Touch comfort and accessibility**: haptics, one-handed layout, chat/screenshot access, text size | **Partial; the touch controls themselves are polished (2026-11-15):** a touch editor in the game and in the launcher, named and built-in layouts (including left-handed, Bedrock, Big thumbs), calibration, cursor and Shift controls, hold-on-air setting. Haptics in the game, text size, drag to spread and a screenshots page remain open. | Device | no | medium |
| M20 | **Reliability and diagnostics**: clean exit, crash recovery, in-app bug report | **Partial:** crash reporter, a Diagnostics check-up (thirty-six checks, advice, shareable report) and a log viewer with a plain-language crash reading exist. Clean exit, a one-zip bug-report bundle and forced-failure tests remain open. | Device | no | medium |
| M22 | **Test and release pipeline**: on-device test route, regression numbers in CI, signed-IPA guide | Partial: CI build, stack-budget, shell and alternate-icon checks exist and every build shows its version in About; Objective-C rule tests in CI, a fixed device route and the install guide remain open. | Mac+device | no | medium |
| M24 | **Launcher v2**: SwiftUI, system Liquid Glass and tab bar, portrait, Play/Quit in one process | **Partial:** Xcode 26 CI and the SwiftUI launcher are done and in use; Play without closing the app works behind a Developer-options switch (phone-tested 2026-11-11, idle-engine fix 2026-11-13); **Quit Game back to the launcher was built 2026-11-15** (`App::Idle`; CI-compiled, not run on a phone) **and the five-cycle memory test is not done.** | Device | `horizon/` edit (approved) | large |
| M25 | **Optimizing game performance** (top priority, owner 2026-11-17): the one plan for smoothness, memory, heat and battery; it takes over M6, M7, M15 steps 2 and 3, and M17 | **Started 2026-11-17.** Phase 0 built: the engine's frame times (rate, average, worst, slow frames) are in the session log and `tools/perf_summary.py` summarizes a run. Phase 1 (the three-run baseline on the phone) is next. Full plan: `IOS_PERFORMANCE_PLAN.md`. | Device | no | large |

The table is the current status snapshot, not a claim that code has been exercised on a phone: see each dated progress note for evidence and remaining acceptance tests. `IOS_DECISIONS_AND_APP_VISION.md` preserves owner decisions and historical status (last corrected 2026-11-10); use `NEXT_STEPS.md` for the active execution order and `CODE_MAP.md` to locate code.

The core dependency chain remains M0 -> M1 -> M2 -> (M3, M4) -> M5 -> M6 -> M7. M8a gates M8b. M9's Azure-app registration was dropped on 2026-11-17 and the default legacy app ID is in the code (2026-11-18); a real-account run on a phone is still open. The immediate work order is in `NEXT_STEPS.md`: validate the current SwiftUI build on the phone, collect a repeatable play/telemetry run, then tune from measurements. M24's in-process Play remains an off-by-default experiment until its current revision and repeated-cycle memory behavior are tested. M16, M21 and M23 were removed by the owner on 2026-11-10; world backup/export, signature/update checks and multiplayer polish must not be reintroduced as active work without revisiting that decision.

---

## M0. Baseline and decision records

**Objective.** Fix a reproducible starting point and write down the choices that are expensive to reverse.

**Existing components.** `research-lock.json`, `docs/benchmark.md`, `tools/parity.py`, `.github/workflows/ci.yml`.

**Work.**
- Pin the base commit (`77af961`) and record how to rebase on upstream.
- On a Mac, prepare `.local/horizon-client/26.3` with the stock tools and run `python3 tools/pr_ready.py --quick` plus `cargo build --profile fast -p horizon-client` to prove the Mac desktop build and tests are green before touching anything. Record timings.
- Run `--benchmark standard` on the Mac to get a desktop Metal reference for later comparison.
- Write ADRs: ADR-1 app shell and entry point, ADR-2 renderer integration, ADR-3 resource cache and layout, ADR-4 memory policy, ADR-5 supported version (26.3 only), ADR-6 feature set disabled on iOS.
- Create the porting ledger (crate, dependency, change, status, evidence, test, upstreamable).

**Risks.** The Mac baseline may already fail for unrelated reasons (JDK 25 install, `.local` preparation).

**Success test.** A written baseline report with commit, toolchain versions, desktop Metal benchmark JSON, and all ADRs reviewed.

**Depends on.** Prerequisites only.

---

## M1. Upstream-able compile fixes

**Status: done on the Mac runner (see the feasibility report, section 3.5).** B1-B4, the Apple graphics-choice and data-folder checks, and a deployment target of 16.0 make the whole client build and link for `aarch64-apple-ios`. Still open from this milestone: opening the changes as upstream PRs, and a CI job for the desktop tests on macOS.

**Objective.** Make `cargo build --target aarch64-apple-ios` succeed for the engine crates, with changes small enough to merge upstream.

**Existing components and the fixes (all VERIFIED as needed, see the feasibility report section 3 and `docs/ios-evidence/diagnostic-compile-fixes.patch`).**

| ID | File | Change |
|---|---|---|
| B1 | `horizon-client-input/Cargo.toml` | Restrict `arboard`'s `wayland-data-control` feature to Linux |
| B2 | `horizon-client-input/src/keybinds.rs` | On iOS/Android use `logical_key` instead of `key_without_modifiers` |
| B3 | `horizon-hdr/*`, `horizon-client-render/src/gfx.rs` | Replace `target_os = "macos"` gates with `target_vendor = "apple"` |
| B4 | `horizon-threads/src/process_memory.rs` | Gate the `proc_pidinfo` path to macOS; add an iOS path in M2 |

**Also in this milestone.**
- Replace `cfg!(target_os = "macos")` at `graphics.rs:246/1154` with an Apple check after confirming what those branches select.
- Add an iOS arm to `logging.rs::data_dir()` (or document that the shell must pass `--home`).
- Add a CI job that runs `cargo check --target aarch64-apple-ios -p horizon-client --no-default-features` on a macOS runner so the fixes cannot regress. Upstream already has macOS arm64 release builds (`ROADMAP.md`), so the runner exists.
- Open each as its own PR; reference roadmap issue labels `roadmap:phones-and-browser`.

**Risks.**
- `ring` or `mimalloc` fail to build for iOS with Xcode's clang. **Resolved:** both build; the only link problem was the default 10.0 deployment target (`___chkstk_darwin`), fixed by setting 16.0.
- The patched `third_party/wgpu-hal` may need an iOS check of its own.
- Linking may reveal missing frameworks (Metal, QuartzCore, CoreAudio, AudioToolbox, UIKit). **Not seen** in the command-line link; an app link in M2 may still reveal some.
- Upstream may reject or reshape a change. Mitigation: keep each isolated and behaviour-preserving on desktop.

**Success test.**
1. `cargo build --release --target aarch64-apple-ios -p horizon-client-lib` succeeds on the Mac.
2. Desktop tests unchanged: `python3 tools/pr_ready.py --quick` green on Linux and macOS.
3. `python3 tools/parity.py --changed origin/main` shows no parity impact (these changes touch no simulation code).

**Depends on.** M0.

---

## M2. Staticlib, Swift shell, Metal surface, footprint telemetry

**Design decided from the source (VERIFIED, not yet run).** winit's own iOS guide recommends a static library exporting one C function that the app's `main` calls. `EventLoop::run_app` calls `UIApplicationMain` itself on iOS, so the Xcode project must **not** declare its own app delegate: the "Swift shell" is a thin `main` that builds an argv and calls `horizon_ios_main`, plus `Info.plist`, an icon and a launch screen. The engine's startup is already one plain function, `horizon_client::entry::main()`; it reads `std::env::args()` in two places (`entry.rs:19`, `game.rs:678`), so the shell passes `--home <container>/Library/Application Support/horizon --resources <path>` through the real `argv`. The bridge crate must be a member of the `horizon/` workspace, because the patched `wgpu-hal` (with a Metal HDR fix), `naga` and `libmimalloc-sys` are workspace-level `[patch]` entries that a separate workspace would silently lose.

**Objective.** Prove the shape of the whole port with the smallest thing that can honestly be called a result: a signed app on an iPhone 12, Rust running natively, wgpu presenting through Metal, and a number for memory that matches what iOS enforces.

**Existing components.** `horizon-client/src/entry.rs`, `game.rs` (`run_event_loop` at `:17066`), `horizon-client-render/src/gfx.rs` (`Renderer::new`, `open_backend`), `horizon-client-render/examples/` (candidate test scenes), `horizon-threads/src/process_memory.rs`.

**Work.**
1. **Decide ADR-1.** Two options, to be tested rather than assumed:
   - (a) A Swift/UIKit `main` owns `UIApplicationMain`; Rust is a `staticlib` called through a small C ABI.
   - (b) Rust/winit owns `UIApplicationMain`; Swift is used only for native pickers and sign-in.
   Build the smallest spike of each (a window and a clear colour), compare on lifecycle control, input latency and effort, then choose. My expectation is (a), but this is not established.
2. Add a new additive crate (name to be decided with upstream, for example `horizon-ios`) that builds a `staticlib` and exposes `start`, `suspend`, `resume`, `memory_warning`, `shutdown`, and a way to hand over the native view/layer.
3. A minimal Xcode project under `platform/ios/` with Info.plist, entitlements (none special expected), launch screen, and a build phase that runs `cargo build --target aarch64-apple-ios` and links the staticlib.
4. A test scene that does not need Mojang resources. **Verified: the engine cannot provide it.** `--test-terrain` only swaps the world generator; startup still calls `missing_resources` (`game/loading_screen.rs:466`), which refuses to start without `horizon-resources.json` in the resource folder. So the M2 scene must be a small separate wgpu spike (a spinning textured cube using a procedurally generated texture), living in the new iOS crate or an example. Its purpose is only to prove the Swift shell, the Metal surface, the lifecycle seam and the telemetry. It must not be presented as the Horizon renderer.
5. **Footprint telemetry.** Add an iOS implementation of `process_memory` using `task_info(TASK_VM_INFO)` and report `phys_footprint` alongside the existing resident figure. Expose it in the on-screen debug text and a periodic log line. Add `os_proc_available_memory()` (iOS 13+) as the "headroom" figure. Both need on-device confirmation of what they report.
6. Instrument per-category GPU bytes (arena pages, textures, render targets) from wgpu allocation reports where available, reusing the arena's existing `bytes()` accessors (`arena.rs:~245`).

**Risks.**
- wgpu's `create_surface` from a UIKit view with the patched `wgpu-hal` may need changes (UNRESOLVED).
- Main-thread and event-loop ownership conflicts between Swift and winit.
- `required_limits: adapter.limits()` may request something A14 reports but behaves badly with.
- Rust panics crossing the FFI boundary are undefined behaviour; wrap in `catch_unwind`.
- Xcode, code signing and provisioning friction.

**Success test (all on a physical iPhone 12).**
- App installs and launches; Rust executes (log line with `aarch64`, thread count, `worker_count()`, `default_workers()`).
- The adapter log shows the Metal backend and prints device limits and supported features; save this as evidence for section 4.2 of the feasibility report.
- A textured 3D scene renders for 5 minutes with no validation errors.
- `phys_footprint` and `os_proc_available_memory` appear in the log and track a deliberate 200 MiB allocation test (allocate, observe, free, observe).
- Frame-time percentiles logged.

**Depends on.** M1.

---

## M3. Resource bootstrap and title screen

**What a first launch does today (VERIFIED on the iOS Simulator in CI, run 2; see feasibility report 3.5a).**

1. `missing_resources()` finds no `horizon-resources.json` and the engine prints the "prepared game files are missing" text. I had predicted the app would then exit because `no_resources::show` builds a `HudAtlas` from the empty folder first. **The run did not show that:** the first launch reached the renderer (Metal device, surface, pipelines) before the Flat-draw abort, so that screen does start. Whether it draws text is not yet seen, because the same abort happens first.
2. Its only action opens a download page through `packs::open_uri`, which on non-Windows systems calls `open_folder` (the `open` or `xdg-open` programs). iOS has neither (read from source, `packs.rs:42`; not exercised).
3. The text tells the player to use "its launcher" and to run `horizon-prepare`, which is wrong on a phone.

So on iOS the app is its own launcher and M3 must supply the first-run experience itself: where the files are, how to pick them, progress, and errors. The engine's screen is built for a different situation (the launcher always prepared files first) and should not be patched into this role.

**Objective.** Get real prepared resources onto the phone **by the cheapest route, which is a folder prepared elsewhere**, and reach Horizon's title screen. This is deliberately independent of M8: it lets us test real game rendering, memory and input on a device without waiting for the embedded JVM, which is unproven. It is also the fallback if M8a fails.

**Existing components.** `horizon-prepare` (runs on the PC), the engine flag `--resources PATH`, `docs/native-client.md` preparation steps, `horizon-assets`.

**Work.**
- Use the **user's own PC/Mac** to run stock `horizon-prepare`. Transfer the resulting `horizon-client/26.3` folder to the phone through the Files app, AirDrop, or Xcode "Add Files to Container". The Swift shell imports it with `UIDocumentPicker` into the app's private storage, validating a manifest hash.
- Pass `--resources`, `--game-dir`, `--home` from the shell, pointing into `Library/Application Support`, marked excluded from backup.
- Measure what the engine actually reads at runtime versus what `horizon-prepare` writes. The feasibility report left "which assets the engine consumes" UNRESOLVED; the Android fork claims the client jar is never read after assembly. Produce the evidence by tracing file opens during a desktop run (for example `strace -e trace=openat` on Linux, or Instruments' File Activity on macOS), then trim the transfer set if the engine allows it.
- Get from launch to the title screen, then a flat test world (`--test-terrain` can be used here, since resources are now present).

**Risks.**
- The prepared folder is large (sounds alone about 380 MB; Android reports about 500 MiB total). Transfer is slow and the files are Mojang-derived: this path keeps them strictly on the user's own devices, which matches desktop Horizon's posture, but it is a poor product experience and only suitable for development and early testers.
- Startup memory peak while loading models and atlases may exceed jetsam limits before the title screen. That would be the first real memory finding.
- Pipeline compile time on Metal at first launch.

**Success test.**
- Cold launch to title screen on device; record time and peak `phys_footprint`.
- Enter a `--test-terrain` or flat world, walk with a gamepad (a paired controller works before touch exists), place and break a block, quit, relaunch, confirm the save persists.
- Resource cache hash verifies; corrupt a file and confirm the app refuses with a clear message.

**Depends on.** M2.

---

## M3b. The launcher: home screen, settings, file manager (added 2026-11-09)

**Why.** The app is meant to be a launcher for Horizon, not the game's title menu. Today, after the
loading screen, the player lands in the engine's own title menu ("Minecraft, Rust edition"). There
is no home screen of our own, no place to manage the game files, and no settings that belong to the
launcher (as opposed to the game's own options). M3 says the app is its own launcher, and M8b and
M9 add download, preparation and sign-in, but nothing builds the screens they need.

**What the launcher shows.**
- Home: the app name and icon, the installed Horizon and Minecraft versions, a big **Play** button,
  and the state of the game files (missing, damaged, ready, size).
- Game files: where they are, how much space they take, **Import** (a folder picked with the Files
  app, replacing "copy it with the Files app and hope"), **Check**, **Delete**, and later
  **Download and prepare** (M8b).
- Settings: launcher settings (graphics API, render distance preset, "Mobile" preset from M5,
  controls layout, keep screen on), and a link to the game's own options.
- Account: sign-in and ownership (M9), shown here, not inside the game.
- Diagnostics: the crash report (`crash.txt`), the last log, and a Share button, so a tester does
  not need the Files app to send them.

**How it is built (the constraint, read from winit 0.30 source).** `EventLoop::run` asserts that
`UIApplicationMain` has not been called. The game owns `UIApplicationMain`, so a UIKit launcher and
the game cannot be two screens of one running process by the easy route. Options:

1. **Launcher inside the engine's own UI** (Rust, `ui_theme`): one process, no handoff, but every
   screen is drawn by hand with the engine's HUD atlas; file pickers, text fields, sign-in sheets
   and Share all need native iOS and would have to be bridged one by one.
2. **Native launcher that owns `UIApplicationMain`, and the game runs inside a view it hosts.**
   Needs winit to attach to an existing `UIView`/`CAMetalLayer` instead of creating its own window.
   winit 0.30 cannot do that, and upgrading it changes `Cargo.lock`. This is the better product and
   the larger engineering task. Needs the owner's approval to change dependencies.
3. **Native launcher, then the game on the next launch.** The launcher writes a "start the game"
   flag and exits; the game starts as it does now. Works today with no dependency change; the cost
   is one relaunch when pressing Play, and a way back to the launcher (a button in the game's pause
   menu that sets the flag and exits).

**Recommendation.** Do 3 first (it is the only one that works with the current dependencies, and
the Game files and Download screens are already a start of it), and keep 2 as the
goal if the owner agrees to a winit upgrade.

**Success test.** From a clean install: the launcher opens, shows the state of the game files,
imports a folder, checks it, and Play starts the game. The pause menu's "back to launcher" returns.

**Depends on.** M3 (the title screen is reached), M4 (lifecycle).

---

## M4. Lifecycle correctness

**Findings from reading winit 0.30.13 and the engine (VERIFIED in source, not yet run).**

- winit's iOS backend observes `UIApplicationDidReceiveMemoryWarningNotification` itself and delivers it as `ApplicationHandler::memory_warning`, next to `suspended` and `resumed`. **No Swift observer is needed.**
- **Update 2026-11-10:** `suspended` and `memory_warning` are now implemented in `loading_screen.rs`, `split.rs` and `window_handler.rs` (the lifecycle work, section C of `HORIZON_CHANGES.md`); still not confirmed on a phone. The finding below is the original one: four `ApplicationHandler` implementations sit on the startup path and none implemented them, so both were silently dropped: `game/no_resources.rs:91` (`Missing`, the first screen an iPhone user sees without resources), `game/loading_screen.rs:393` (`App`), `game/split.rs:592` (`Split`, which wraps `Game` and must forward every callback), and `game/window_handler.rs:201` (`Game`).
- `Game::resumed` returns early when `self.window.is_some()` (`window_handler.rs:203`), so a return from the background never reaches `recreate_surface()`, which already exists.

**Objective.** The app survives everything iOS does to it.

**Existing components.** `window_handler.rs` (`resumed` at `:202`), `gfx.rs::recreate_surface` (`:5094`), device-lost callback (`:2338`), `game.rs::shut_down`, `streaming.rs` (workers, `IDLE_RELEASE`).

**Work.**
- Implement `suspended()`: stop submitting GPU work, pause the tick or integrated server, pause audio, flush and **atomically save** the world, lower worker activity.
- Rework `resumed()` so a second call with an existing window **recreates the surface** instead of returning early.
- Handle `WindowEvent::Occluded`/`Focused(false)` consistently with iOS semantics.
- Add `memory_warning()` -> drop mesh pool (`streaming.rs:357`), sound cache (`audio.rs:151`), non-visible chunk meshes, call `release_free_memory()` (`horizon-threads/lib.rs:408`), shrink arena pages (existing `Arena::oversized`/`sparsest` logic).
- Audio session: category, interruption and route-change handling in the Swift shell.
- Ensure a termination-while-saving cannot corrupt a world. Check how `pending_save` (`window_handler.rs:274`) and region writes are made atomic.

**Risks.**
- iOS gives little time between `suspended` and process freeze; a slow world save can lose data. Measure the save time.
- `queue.wait()` in `recreate_surface` can block the main thread.
- A device-lost event after long background needs a full renderer rebuild path; Horizon has "failed renderer replacement" handling (`spare_surface`), which should be reused rather than reinvented.

**Success test.** Scripted on device: 50 cycles of background/foreground during play; incoming phone call; Siri; Control Center pull; screen lock; rotate; low-power mode toggle; simulated memory warning (Xcode "Simulate Memory Warning"). No crash, no black screen, no corrupted save, footprint returns toward baseline after warning.

**Depends on.** M2, M3.

---

## M5. Touch input and playable singleplayer

**Objective.** A human can play survival singleplayer on the phone without a controller.

**Existing components.** `horizon-client-input` (keybinds, mouse, gamepad), `game.rs::handle_window_event_inner`, `ui.rs` registering helpers, `hud.rs`/`hud_layout.rs`, `inventory_input.rs`, `options_ui.rs`.

**Work.**
- Add a touch layer that **synthesises existing input actions** rather than forking gameplay: virtual joystick -> movement keys/axis, drag -> `mouse.on_move`, tap/hold -> use/attack/mine, buttons for jump, sneak, inventory, chat, pause. This follows Horizon's own principle that a gamepad is a "route" into the same handlers (CLAUDE.md, "Controllers reach what registers").
- Menus: make registered widgets touch-targetable; drag for sliders and inventory.
- Optional on-screen keyboard bridge for chat, sign editing and world naming (IME hooks already exist: `ime_allowed`, `ime_area` in `window_handler.rs`).
- Safe-area insets for the HUD; scale GUI to a sensible default on a 6.1-inch screen.
- Settings preset "Mobile" (low render distance, fancy graphics off, shader packs off).
- Gamepad support through `gilrs` if it works on iOS, otherwise bridge Apple's GameController framework (UNRESOLVED).
- Design reference: the Android fork's four schemes and custom layout editor. Check its licence before reading its code for reuse; reimplement if there is any doubt.

**Risks.** Large UI surface; input ergonomics are subjective; `game.rs` conflicts with upstream. Keep touch in `horizon-client-input` plus one hook point.

**Success test.**
- Five testers each complete a scripted run (move, mine a tree, craft a table, place blocks, open and close inventory, eat, sleep) without a controller.
- Input-to-photon latency measured with a 240 fps phone camera or Instruments; record it, set no target in advance.
- Existing desktop input tests (`cargo test -p horizon-client-input`) unchanged and green.

**Update 2026-11-09.** Built: the pure finger logic (`horizon-client-input/src/touch.rs`), the glue (`horizon-client/src/game/touch.rs`), on-screen buttons inside a safe area, and a Run button. The first phone test found every touch landing a little right and down; the cause (the surface is the safe area but winit reports window coordinates) and the fix (`to_surface`) are in `IMC_SETTINGS.md`. Also added: an in-game **iMC Settings** page (look speed, hold time, stick size, steering area, double tap to jump, on-screen buttons on or off, screen margin, reset), stored in `horizon-imc.txt`. Still open from the list above: the on-screen keyboard bridge, controllers on iOS, and the five-tester success test.

**Update 2026-11-09 (later).** The "Mobile" preset is built: a button on the iMC Settings page that sets the engine's Performance preset plus battery mode, 60 FPS with vsync and no view bobbing (`mobile_preset.rs`, 6 tests). Its values are a first guess until M6 measures a phone. Also built since: the touch controls editor, the Back button for screens a phone cannot close by key, and touch no longer turning on controller hints (`IMC_SETTINGS.md`).

**Update 2026-11-14.** Touch polish after the first phone test, all under `horizon/crates/horizon-client-input` and `horizon-client` (`HORIZON_CHANGES.md` has the file lists): the touch controls editor was overhauled (2026-11-09: size and fade sliders, snap and guide lines, overlap and safe-area checks, a panel that folds into a tab, named layouts: Default, Left-handed, Compact, up to six saved); Attack and Use were fixed (a finger now pulls the trigger all the way) and Return from the iOS keyboard sends; Cursor mode, a trackpad-style pointer for menus, arrived 2026-11-10 (28 tests); and on 2026-11-13 and 14 came Bedrock-style world controls (a quick tap hits or uses, a rest holds), a steadier inventory cursor (right click after a 0.70 s rest, 18 px slop, tap-drag grab off by default, double clicks dropped), a Shift button, Cursor and Shift as editable buttons (18 layout slots), two more built-in layouts (Bedrock, Big thumbs), a "Phone preset" row that shows what is on, and hold-on-air off by default with a longer wait when on. The launcher edits all 27 game settings and the layout (Controls tab and touch editor) through the game's own files. `cargo test -p horizon-client-input` was 339 tests at the Bedrock change; the `game/` glue is compiled by CI only. The owner has played on the phone; the newest additions are the ones to try next.

**Depends on.** M3, M4.

---

## M6. On-device benchmark baseline

**Objective.** A repeatable set of numbers that every later change is compared against.

**Existing components.** `--benchmark SCENARIO`, `horizon-bench` report format, `horizon-ctl`, `--smoke-report`.

**Work.**
- Run `--benchmark standard|village|forest|ocean|mountain` through the shell with a writable output path; fetch reports from the container.
- Extend the report with `phys_footprint`, `os_proc_available_memory`, thermal state (`ProcessInfo.thermalState`), battery level, low-power-mode flag, GPU bytes by category.
- Add the scenarios from the plan: cold and warm launch, new world to first playable frame, fixed traversal at several render distances, entity-heavy scene, save/load, background/foreground, memory pressure while turning quickly, and a 20-30 minute sustained session.
- Record device model, iOS version, game version, seed, settings, commit.
- Compare against the Mac desktop Metal result from M0 as a sanity ratio, not as a target.
- Amethyst comparison only if you want it, on the same device and world, clearly labelled as indicative.

**Started 2026-11-09.** The shell now writes a local timeline (`session-log.csv`: memory footprint, memory still available, thermal state, Low Power Mode, battery level and state, foreground) every 5 seconds (`SESSION_LOG.md`). It covers the "extend the report" line for everything iOS gives to the shell. Still open: the `--benchmark` scenarios on the phone, frame times, and GPU bytes by category (these need engine hooks). Also open: the log's header names the device, iOS and app version but not the git commit or the iMC Settings in use, so two logs cannot yet be compared on settings. The commit needs a build setting passed from `ios-app.yml` (a workflow edit the token cannot push); the settings need the engine's player folder (`logging::player_dir()`), which the shell has not been checked against on a phone.

**Risks.** Thermal throttling makes runs non-comparable; control by starting each run at a recorded thermal state and room temperature, and by recording rather than hiding it. Performance mode differences with the device plugged in.

**Success test.** Three repeated runs per scenario agree within a spread you define after seeing the first set; reports stored in the repository root `benchmarks/ios/` (not upstream's `horizon/benchmarks/`) with the device metadata.

**Depends on.** M5 (or M3 for the non-interactive scenes, which can start earlier).

---

## M7. Memory and thermal tuning

**Objective.** Use M6 data to set budgets and fix the largest, measured contributors. No change without a before/after.

**Existing components.** `gfx/arena.rs` (`PAGE_BYTES`, `COMPACT_MIN_FREE`, `SHRINK_MIN_BYTES`), `streaming.rs` (queue multipliers, mesh pool), `horizon-threads/jobs.rs`, `audio.rs`, `hud.rs`, `options_file.rs` (`MAX_RENDER_DISTANCE`).

**Candidate work (each only if M6 shows it matters).**
- A platform memory profile: arena page size, initial capacity, translucent arena splitting, texture mip policy, render-distance cap, simulation distance, worker count, queue multipliers, sound-cache size.
- Adaptive control: lower render distance or workers when `os_proc_available_memory()` is low or `thermalState` is `.serious`/`.critical`.
- Allocator experiment: mimalloc with different purge settings versus the system allocator on device, using the existing `alloc-census` feature for heap-by-tag. The `system-allocator` feature does not remove the mimalloc dependency today; make it a real opt-out if the data favours it.
- Disable bluemap/LOD/shader packs on iOS builds at compile time (Cargo features) so their code and caches do not exist.

**Risks.** Over-tuning to one device; regressions in desktop behaviour (profile must be platform-selected, not global). Visual quality is subjective, so keep a screenshot comparison set.

**Success test.** For each change: the same M6 scenarios, before and after, on the same device state. Accept it only if the target metric improves without a worse p99 frame time or a parity regression. Targets are defined in the memory strategy document.

**Depends on.** M6.

---

## M8a. Spike: run Java 25 on iOS (decision 2026-11-08)

**Why this exists.** The owner chose to prepare on the phone with an embedded JVM and JIT, as Amethyst does (feasibility report 6.6). That is plausible but unproven for this workload, so it is tested cheaply before anything is built around it.

**Objective.** Answer four questions with measurements: does a Java 25 iOS runtime load and print its version; can it run one real exporter; how long and how much memory does a full preparation take; and how does `horizon-prepare` start a JVM when iOS forbids `fork`/`exec`.

**Existing components.** Amethyst-iOS (reference only; licences unchecked) which builds `java-25-openjdk` from `jre25-ios-aarch64.zip`; `horizon-prepare` (`java.rs` spawns the JVM with `Command::new`, `lib.rs` runs up to 3 to 4 JVMs in parallel via `pool::jobs`).

**Work, in order. Stop at the first failure and record why.**
1. **Obtain the Java 25 iOS runtime. Result so far (CI run 42493576308): the prebuilt zip cannot be downloaded.** `assets.angelauramc.dev` has no DNS record from GitHub's runners either, and the older `crystall1ne.dev/cdn/amethyst-ios/` returns 404. Two ways forward, in order: (a) ask the Amethyst maintainers (their Discord, or an issue on `AngelAuraMC/Amethyst-iOS`) where `jre25-ios-aarch64.zip` is hosted now; (b) **build it**: `AngelAuraMC/angelauramc-openjdk-build`, branch `duy/buildjre17-21-25-ios`, which clones `openjdk/jdk25u` and applies `patches/jre_25/ios/*.diff` (4,700 lines of build and HotSpot patches). Its own CI uses a self-hosted Mac runner; try GitHub's `macos-15` and record whether it builds, how long it takes, and the artifact's size, `release` file and licence files. **Result: (b) worked.** With `jdk25u` pinned to `jdk-25.0.5.0.3-ga` the build completed in 24 minutes on `macos-15` (workflow `java25-ios-build.yml`, run 42494561091): a 24.4 MB compressed, 134 MB unpacked runtime, `libjvm.dylib` an iOS arm64 Mach-O, 45 modules, licence files present. It has no `javac`; the exporters must therefore be precompiled (to verify). Step 1 is done; nothing has been run yet.
2. **Device only (the runtime is iphoneos-only and cannot load into the simulator).** Decide how the JVM's libraries get loaded: Amethyst's `dyld_bypass_validation.m` approach (GPL-3.0, byte-signature patches of dyld, three variants by chip and iOS version) is the known working one but is version-sensitive and licensed GPL-3.0, so this needs a licence decision and a clean-room or permitted reuse before any code is written. Put the runtime in the app bundle (a test build, not committed to git). Launch `libjvm` in-process through JNI from the Swift or Obj-C shell with the flags Amethyst found necessary (e.g. `-XX:-UseCompressedClassPointers`). Print `java.version`. Run it on the **simulator first** (no JIT needed to learn whether it loads), then on the owner's device.
3. Run **one** oracle from `horizon/` (not all 335) against a test client jar the owner supplies on the device. Confirm output matches the desktop output byte for byte.
4. Make `horizon-prepare` callable as a library: replace `Command::new("java")` in `java.rs` with an in-process call, set `pool::jobs` to 1 so one JVM runs at a time, and time a full `--prepare`. Record peak `phys_footprint`, wall time, and whether iOS kills it (jetsam).

**Risks.** The runtime does not exist at a fetchable address, or is licensed so that it cannot go in our IPA. JIT is required and the owner's install cannot enable it. A full preparation does not fit in memory with one JVM. The wall time is hours. Any of these sends us to the fallback.

**Success test.** A full `horizon-prepare --prepare --complete` runs to completion on the owner's device, its output passes `horizon-prepare --check`, and the resulting folder is file-for-file hash-identical to one prepared on a desktop from the same inputs. Time and peak memory are written into the feasibility report.

**Fallback if it fails.** M3's path becomes the product: the owner prepares on a machine they control, from their own copy, and copies the folder over. Upstream #1750 (`pack-facts`/`assemble`) is not in this checkout and is not relied on.

**Depends on.** M2 (a shell that can host a JVM). Needs the owner's device model, iOS version and JIT method (not yet stated).

---

## M8b. On-device download and preparation

**Objective.** From a clean install, with the owner's Microsoft account and no computer: sign in, download the owner's own Minecraft 26.3, prepare the Horizon resources, reach the title screen. Nothing of Mojang's is committed, hosted or distributed by this project.

**Existing components.** `docs/api/launch-guide.md` (the contract for a third-party launcher, followed here), `horizon-prepare --prepare/--check/--progress json`, `research-lock.json` pins, M8a's embedded JVM.

**Work.**
- **Downloader** (Swift `URLSession` or Rust): Mojang's version manifest (`piston-meta.mojang.com`), then the pinned version JSON, client jar, libraries (Maven layout), asset index and asset objects, and the **server jar** named by `downloads.server`. Verify size and SHA-1 for each, resumable, with progress. Write to `Documents/Horizon/minecraft/` in the layout `--minecraft-dir` expects. The sign-in gates this step; the endpoints themselves are public.
- **Prepare**: call `horizon-prepare --prepare --server-jar ... --minecraft-dir ... --output Documents/Horizon/resources --complete --progress json` through M8a's in-process path; show the JSON `fraction` and `message` lines as a progress screen. Run `--check` before every start.
- **Disk**: the downloaded copy plus the prepared folder is large (sounds alone about 380 MB; Android reports about 500 MiB prepared). Delete or keep the downloaded copy after success; Android's fork deletes the client jar. Measure what the engine reads before choosing.
- **JIT**: detect that JIT is unavailable and say so plainly instead of hanging. The game itself needs none.
- **Updates**: preparation reruns when the Minecraft version, the Horizon build or `OUTPUT_VERSION` changes; each rerun needs JIT again.

**Risks.** Everything listed under M8a. Mojang's CDN terms for third-party apps are unverified (feasibility report 11.3, item 6). Interrupted preparation: `horizon-prepare` publishes only after verifying, so a half-finished folder must not be mistaken for a prepared one.

**Success test.** Clean device, airplane mode off, owner's account: download, verify, prepare, reach the title screen. Interrupt the download and the preparation at random points and resume. Corrupt a file and confirm the hash check refuses it. Compare the final folder with a desktop-prepared one.

**Depends on.** M8a, M9 for the real ownership gate (the downloader can be built and tested first with a developer override).

---

## M9. Microsoft sign-in and ownership gate

**Objective.** Sign the user in, verify Java Edition entitlement, and hand the engine a session, using your own registrations.

**Existing components.** The documented 7-step flow in `docs/microsoft-account.md`; the engine's `--session-file`/`--session-stdin`; the launcher's implementation (separate workspace, desktop-only, not reusable as is).

**Work.**
- Register your own Azure app (personal accounts, public client, device-code enabled) and **apply for Mojang app-ID review**. Do this early since approval takes "days to weeks" (maintainer's note in the doc), even though the milestone ships late.
- Implement the flow in Swift (simplest) or extract an auth crate shared with the launcher (upstreamable but slower).
- Store tokens in the iOS Keychain with a restrictive accessibility class. Never log tokens, matching Horizon's rule.
- Handle expiry, revocation, offline start (the desktop rule: "being offline never blocks a player who passed before"), XSTS error codes (2148916233, 2148916235, 2148916236/7, 2148916238), the child-account case, and no-profile (404).
- Remember that the gate is a **policy control, not DRM**. The engine does not enforce it.

**Risks.** Mojang rejects or delays the app ID; Apple expects "Sign in with Apple" alongside third-party login in some cases (question D12); device-code UX on a phone is awkward (you read a code on the same device that shows the page), so evaluate `ASWebAuthenticationSession` with a custom redirect if Entra allows it.

**Success test.** Fresh install -> sign in -> entitlement confirmed -> profile (name, UUID, skin) shown. Non-owner account is refused with the documented message. Airplane mode after a pass still starts. Sign-out wipes Keychain items. Network trace review shows no tokens in logs.

**Depends on.** M2 (shell), approvals external. Ships before M11.

---

## M10. Multiplayer, audio and mobile UI polish

**Objective.** Complete the feature set that makes it a product.

**Work.**
- Multiplayer to Java servers on protocol 777 using the existing client (`net.rs`, `remote*.rs`). TLS roots on iOS are settled from the lockfile (`webpki-roots`, compiled in; see the feasibility report), the Local Network usage text is in `project.yml`, and whether LAN multicast also needs Apple's multicast entitlement is still to be tried on a phone, and reconnect after background (sockets die on suspend).
- Online-mode join uses the Minecraft session from M9.
- Audio: spatialisation, ducking, silent-switch policy, headphones route.
- Mobile menus, inventory, crafting and the recipe book at touch size; HUD safe areas; landscape and optional portrait.
- Decide the fate of: friends tunnel, Discord, telemetry upload/heartbeat (remove or privacy-label), narrator (AVSpeechSynthesizer), gamepad via GameController.
- Accessibility: Dynamic Type for the native shell; game text scaling; VoiceOver for the shell screens.

**Risks.** Server anticheat treating a touch client as suspicious; a plain scope-creep risk. Cut scope, do not extend.

**Success test.** A 30-minute session on a public server with background/foreground cycles and a network change (Wi-Fi to cellular). Sessions reconnect or fail cleanly.

**Depends on.** M5, M9.

---

## M11. Distribution as an IPA

**Objective.** Get builds to testers and users as a downloadable IPA, and make staying installed painless. No App Store, no TestFlight, no Apple review.

**Work.**
- **Implemented:** CI packages an unsigned `Horizon-unsigned.ipa`, applies the startup-stack budget gate and publishes passing `main` builds as GitHub prereleases (`.github/workflows/ios-app.yml`). **Still open:** add a checksum beside each release asset.
- Write the install guide for the route you choose (feasibility report 11.3 D10): which tool, how to re-sign, how often, and what to do when a certificate expires. This is the part users will actually hit.
- Include the third-party notices (`THIRD_PARTY_NOTICES.md` and the iOS dependency licences), the "not an official Minecraft product" disclaimer used in `README.md:170`, and no Mojang assets in the IPA.
- Decide the update story (D15): a release page and the sideload tool's refresh, with no in-app code download.
- Release engineering: reproducible build, dSYM files for crash triage, crash reports that exclude tokens, and an update path that does not re-download unchanged resources.
- Answer the Mojang and Microsoft questions (feasibility report A, B, C) with primary sources before publishing widely. Have a human who can take responsibility for legal positions review them. Not publishing through Apple removes Apple's rules, not Mojang's.

**Risks.** Certificate expiry makes the app stop launching until it is re-signed (a usability problem, not a technical one). A sideload tool may strip or refuse entitlements, so any feature that needs one (increased memory limit) must be tested under the real install route. A public IPA that mentions Minecraft invites a trademark complaint; keep the naming discipline.

**Success test.** A tester who has never seen the project installs the IPA on a clean phone using only the written guide, and completes the M5 scripted run.

**Progress (2026-11-14).** Workflow run [43589199313](https://github.com/Hocine123321/iMC-Horizon/actions/runs/43589199313) passed and published [v55](https://github.com/Hocine123321/iMC-Horizon/releases/tag/v55) with a downloadable unsigned IPA. This proves the CI/release path, not installation or use on a phone. No checksum, first-time signing/install-and-expiry guide, or clean-phone M11/M5 acceptance result is recorded; audit the release package and settle remaining legal/release-engineering questions before broad promotion.

**Depends on.** M7, M9, M10 and the install-route decision.

---

## Cross-cutting tracks

| Track | Rule |
|---|---|
| Upstream | One PR per fix, claim the issue first, attribution lines, no hardcoded strings, `tools/pr_ready.py` output in the PR. Re-sync weekly; the repo moves quickly (`game.rs` alone is 17.8k lines) |
| Parity | Never edit or skip harnesses. Run `tools/parity.py --changed` for any touch to shared crates |
| Safety of data | Never commit Mojang files; install `git config core.hooksPath .githooks`; keep `.local/` out of the repo |
| Evidence | Every claim in the ledger links a log, a patch, a benchmark JSON or a trace |
| Risk register | Re-rank risks after each milestone using new evidence |

## Smallest end-to-end proof of concept

M0 -> M1 -> M2 -> M3 (with a gamepad). That is an iPhone 12 app (signed by your install tool), Rust engine, wgpu on Metal, real prepared resources from the user's own machine, the title screen and a walkable test world, with honest footprint numbers. It needs no approvals and no hosting, and it answers the three largest open technical questions (Metal surface, startup memory, lifecycle seam). **I recommend stopping after M3 to review before investing in touch (M5) or the legal-dependent milestones (M8, M9).**

## What would change this plan

- If M2 shows wgpu cannot present through a UIKit layer without a deep `wgpu-hal` change, switch to a direct `CAMetalLayer` integration or contribute the fix to wgpu.
- If M3's startup peak exceeds what iOS tolerates before the title screen, memory work (M7) moves ahead of touch (M5).
- If the maintainer declines #1750, M8 becomes "user-side preparation only", which probably limits the product to technical users.
- If Mojang declines the app ID, sign-in is limited to offline/LAN and the project is a hobby build outside a store.

## M8b design notes: running `horizon-prepare` without child processes (read from source 2026-11-08)

**What the source does (read, not run).** `horizon-prepare` starts Java as a child process in two places only:

1. `java.rs`: `command()` builds a `std::process::Command` for the JVM; `run()` spawns it with stdout and stderr to a log file, polls `try_wait`, and kills it after an hour. `tool_major()` also spawns `java -version` (and `javac -version`) to read the version, and `find_tools()` consults `JAVA_HOME`, `PATH`, `/usr/libexec/java_home` on macOS, and the launcher's Java homes.
2. `worker.rs`: starts **one long-lived** `dev.horizonlab.parity.PrepareWorker` JVM with `-Xmx2G` plus the batch options, with piped stdin and stdout. Each task is one JSON line in and one JSON line out; a reply of `""` means success. About 7,995 lines of Rust in the crate; spawns appear in `artifacts.rs` (one `uname -r`), `java.rs` and `worker.rs`.

**Why this is a problem on iOS.** An iOS app cannot start child processes, so neither the one-shot runs nor the worker can work as written. The upstream rule (do not edit `horizon/`) means the change cannot be made in `horizon-prepare`.

**Constraints this gives the design.**

- `JNI_CreateJavaVM` can be called once per process, which matches the decision to run one JVM (`HORIZON_PREPARE_JOBS=1`).
- The worker protocol (line in, line out, over a pipe) is already shaped like a request channel, so an in-process replacement only has to reproduce that exchange, not the preparer.
- A `java` shim executable does **not** help: the preparer would still have to spawn it, and spawning is what iOS forbids.

**Options (none built; none chosen).**

| Option | What it means | Cost and risk |
|---|---|---|
| A. Replace the spawn calls in a patched copy of `horizon-prepare` that lives outside `horizon/` | A fork of 2 files (`java.rs`, `worker.rs`) that calls the in-process JVM through JNI | Must track upstream releases; the owner's rule forbids editing `horizon/`, so this is a copy kept in `platform/` |
| B. Do not run the preparer on the phone | Prepare the files on a computer and copy the folder across (M3) | Not on-device; needs a computer once per game version; no JVM work at all |
| C. A small Java launcher that calls `PrepareWorker` directly and the Rust side talks to it through JNI instead of pipes | Replaces the pipe, leaves the exporters untouched | JNI glue in Rust; threading with the single JVM |

**Owner's decision (2026-11-08): prepare on the phone.** Option B is not the path. The work is A or C, and it starts only after the device test shows the Java runtime loads at all (M8a). Option B stays as a fallback only if that test fails.

**Recommendation before that decision.** Keep **B (M3)** as the path that gets the real game running, and keep **A or C** as the later on-device goal. Neither needs a decision until the device test shows the runtime loads at all.

---

## M12. Real launcher pages (added 2026-11-10)

**Objective.** Turn the three-screen launcher (Home, Game files, Diagnostics, plus Account) into a launcher a player lives in. The desktop launcher has Home, Instances, Mods, Packs, Servers, Screenshots, Settings, Console, Language and more (`horizon/launcher/src/*_page.rs`); this takes the ones that make sense on a phone.

**Pages, in the order they pay off.**
1. **Settings.** Open straight into the game (exists as a switch on Home, moves here), render preset, language, and the launcher-written options file the engine reads at start (the "Not built yet" item in `LAUNCHER.md`). Needs a small, documented engine read of a launcher file; if that needs a `horizon/` change it goes on the rebase list first.
2. **Library / Versions.** What is installed (26.3 only, decision ADR-5), disk used, the download and preparation state from M8b, update and repair actions.
3. **Worlds.** List the saves in `home/saves`, size and last played, rename, duplicate, export as a zip through the share sheet, delete with confirmation. Backup before delete.
4. **Screenshots.** Grid of `home/screenshots`, share and delete.
5. **Console / Logs.** Diagnostics grows into a log viewer with search and Share (the crash report is already there).
6. **About.** Version, licences (MIT for Horizon, the Java runtime's licence once settled), links from `launcher/links.json` (website, Discord), and the plain statement that this is not an official Minecraft product.
7. **Servers** (with M10): saved server list. Later.

**Design (updated 2026-11-14).** The original UIKit proposal below has been superseded by M24's SwiftUI launcher. The current source has Play, Packs, Controls and Settings tabs, with other tools nested in Settings; see `LAUNCHER.md` and `CODE_MAP.md` section 7.2. The intended pages and success test below remain goals only where they are still in scope.

**Risks.** The launcher and the game are two runs of the app (`LAUNCHER.md`), so anything the game must obey has to travel through a file. Each page is untested until a phone run; keep each page small enough to review in one commit.

**Success test.** Each page opens, shows real data from a phone, and every destructive action asks first. Nothing the page writes breaks `--check`.

**Progress (2026-11-14; source/CI, not current-build phone validation).** The UIKit design has been replaced by a SwiftUI launcher compiled in CI. Current tabs are Play, Packs, Controls and Settings; Game files, Download, Account, Diagnostics/Logs, File manager and About are reachable as pages (see `LAUNCHER.md`). Logs and About are now implemented, contrary to the older progress note. Worlds and Screenshots pages are not present. Game files/Download and Controls cover parts of the proposed Library and settings work, but there is no full Library/Versions manager or launcher-written engine-options page. The current shell still needs a physical-iPhone walkthrough. Horizon's licence and third-party notices are included by project configuration; check the actual release package and settle the Java/runtime licensing before treating distribution review as complete. World backup/export was later removed from the owner's active priorities; do not restore it to scope without asking.

**Depends on.** M3b (launcher exists). Settings and Library benefit from M8b.

**Update (2026-11-14, later).** The launcher was remade after the progress note above (`LAUNCHER.md`) and the owner has used it on the phone. Settings has Look (appearance, nine colour presets or any two colours, colour balance, backdrop strength, Lightweight visuals, app icon, haptics), Game and Marketplace pages; Account is an expanded page; Developer options hold the experimental switches; Logs are part of Diagnostics. Worlds and Screenshots pages are still not built.

---

## M13. In-app file manager (added 2026-11-10)

**Objective.** See and manage the app's own folder (`Documents/Horizon`) without leaving the app, because the Files app is awkward for deep folders and cannot show sizes or free space.

**Scope.**
- Browse folders, show size, modified date and free space on the phone.
- **Inside `Documents/Horizon` only.** The manager never leaves that root; paths are resolved and refused if they escape it (same rule as `DownloadPlan.m`: no absolute paths, no `..`).
- Actions: open a text or log file, **Share** (system share sheet), rename, delete a file or folder (confirmation, with the size shown), create a folder, import files or a folder through the document picker (the copy-then-swap and free-space check from `LauncherFiles.m` is reused), export a folder as a zip.
- Quick links: saves, resource packs, shader packs, mods, screenshots, logs.
- **Protected items.** Deleting `horizon-resources.json` or the prepared folder, or the Keychain-backed account files, shows a stronger warning and points to the proper screen (Game files, Account).
- Never shows tokens: the session file is deleted on read and the account store lives in the Keychain, not in this folder.

**Out of scope.** Editing arbitrary files in place, anything outside the sandbox, and reading other apps' data.

**Risks.** A delete is permanent and saves are the user's work, so the warning and confirmation must be clear. A backup/export feature is out of the current scope unless the owner revisits that decision. Large folders need background enumeration so the UI does not freeze.

**Success test (active scope).** On a phone, browse the Horizon folder, preview/share a file, create a folder, add a file, rename and delete with the correct warnings, and confirm `../` and symlink escapes are refused. Generic folder import and zip/world export are not acceptance criteria until their scope is reconciled with the owner's later decision to remove world backup/export.

**Progress (2026-11-14; source/CI, not device-tested).** The current SwiftUI browser (`FileManagerPage.swift`) is under **Settings > File manager**, not Home. It supports browsing, measured sizes/free space, text preview, sharing, rename/delete warnings, new folders and adding files; `FileBrowser.m` has confinement and delete-risk rules with 61 Python mirror checks. The shell is CI-compiled, but neither the current UI nor the Objective-C rules have a recorded physical-iPhone acceptance run (the Python tests are copies, not tests of the Objective-C implementation). The prepared-game **folder import** is a separate Game files flow; generic folder import with safe copy/swap is still missing from M13. Quick links are missing. Zip/world export is not implemented and remains out of active scope after the owner's later decision; revisit before restoring it as a requirement.

**Depends on.** M3b. Pairs with M12 Worlds and M14.

**Update (2026-11-14, later).** The list is flat tinted cards (glass on a long list was judged too heavy for the phone), and the owner has used the file manager on the phone.

---

## M14. Horizon Marketplace (added 2026-11-10)

**Objective.** A Marketplace page in the launcher that browses and installs from **Horizon's own registry** (`horizon-rust/horizon-mods`), the same source as the desktop launcher's mod browser (`docs/mod-browser.md`, `launcher/src/browser/horizon.rs`). "Org app" is read here as the Horizon organization's registry. If something else was meant (for example an app of your own organization), say so before M14 starts.

**What the registry holds (checked live 2026-11-10).** `https://horizon-rust.github.io/horizon-mods/index.json`: schema 1, 158 projects, 208 versions, all for 26.3, 3 revoked entries, about 0.5 MB.

| Kind | Projects | Works on iOS? |
|---|---|---|
| `native-mod` (`.hnmod`) | 133 | **No, not on the phone.** A native mod changes the game's Rust source before it is compiled (`docs/native-mods.md`); a phone has no toolchain. Shown as "needs a desktop build" and never offered for install |
| `mod` (`.hmod`, content) | 11 | **Yes.** Data and assets read at game start |
| `shader` (`.hshader`) | 12 | **Yes**, if the shader checks pass on Metal. Needs a device test |
| `resourcepack` | 2 | **Yes** |
| `shaderpack`, `datapack`, `modpack` | 0 today | Later; the schema allows them |

So the first release is honest and small: about 25 installable projects, with the rest listed and marked.

**Work, in order.**
1. **Index client.** Fetch `index.json` over HTTPS from the registry host only; refuse a higher `schema` with "update the app"; cache it with its date; works offline from the cache.
2. **Browse and search.** Kind tabs, categories, search, sort, project page (description as Markdown, icon, screenshots, owners, licence, source link, downloads, stars). Images only from the hosts `launcher/src/browser/images.rs` allows.
3. **Install.** Download the file, check **size and SHA-256** against the index, and verify the **minisign signature** where the version has one (61 of 208 do today). Hosts limited to the registry's release URLs. Write into the right folder (`horizon-mods/`, `resourcepacks/`, `shaderpacks/`) and enable through `horizon-mods.txt` as the desktop does. Remove and update-check.
4. **Revocation.** Honour the index's `revoked` list: a revoked file is removed or refused with the reason shown.
5. **Honest labels.** Say "restart the game" where the engine needs it (`docs/mods.md`), and never claim a mod works on iOS beyond what a device test showed.

**Not in scope yet.** CurseForge, and Modrinth mods (Modrinth resource packs are done, as an opt-in; Java mods are ported by `horizon-port-pack`, a tool that needs a JVM, so they depend on M8a), and publishing from the phone.

**Risks.** Third-party code and content from the internet: the checksum, signature and host rules above are the safety net, and installs stay off by default as in the engine. Mod licences and Mojang's usage rules apply to what the registry lists (the registry's own review covers that; we only display it). Registry terms for third-party apps are unverified, so check them before a public release. `ludovic111/horizon-mods` appears as a second allowed release host in the desktop code; take the host list from the source, not from memory.

**Progress (2026-11-14; source/CI, not device-tested).** Registry browsing/search/detail, paging, install/update/remove for supported unsigned Horizon content, an Installed view, and opt-in Modrinth resource-pack support are implemented in source; the UI was moved into the SwiftUI Packs tab. Python mirror checks cover copies of some Objective-C rules, not the app's actual Marketplace behavior. No physical-iPhone install/use test is recorded. Signed projects are refused until signature verification exists; a revoked project is refused on a new install, but installed-item revocation removal is not implemented. Shader compatibility on Metal, image/API coverage, registry terms and the end-to-end device scenario remain open. See `IOS_MARKETPLACE.md` for detailed evidence and limitations.

**Success test.** Install one content mod, one resource pack and one shader from a clean app on a phone, see them in Options > Mods or the pack list in the game, remove them, corrupt a download and confirm it is refused, and confirm a revoked entry is refused.

**Depends on.** M13 (folders), M12 (a tab to live in). The game must start (M5 confirmed on a phone) before any install can be called working.

**Update (2026-11-14, later).** Page arrows (first, previous, a page menu, next, last; Modrinth's pages are fetched 30 at a time, the other tabs are cut into 25), and a project page with an Overview, a Description (Modrinth's full text is fetched when the page opens and shown as clean Markdown, with an Expand button when it is long) and a changelog. Used on the phone by the owner, who asked for both.

---

## M15. iOS optimisation (added 2026-11-10)

**Why.** The game runs on the phone (owner, 2026-11-10). M1 to M5 did their job. What is left is the difference between "runs on iOS" and "feels made for iOS". The rule from M7 stays: **no change without a before and after.**

**Order and why.**

1. **Back to the launcher from the pause menu (small, do first).** The game and the launcher are two runs of the app (`LAUNCHER.md`). Swiping the app away leaves the `.running` marker, so the launcher shows a crash notice next time (`LAUNCHER.md`). **First find out what the game's own Save and Quit / Quit Game do on iOS** (they call winit's `event_loop.exit()`, and whether that ends the process on iOS is not verified here): if it ends the app cleanly, the fix may be only to make the launcher treat that exit as clean. If not, add a pause menu entry that saves the world (as `suspended` does), clears the marker and exits. The second case is an `horizon/` edit (the pause screen is `game/screens.rs`), which needs the owner's approval and goes in `HORIZON_CHANGES.md`. Success test: Play, enter a world, use the entry, reopen the app: launcher shows, no crash notice, the world saved.
2. **Measure (M6, finish it).** A fixed route on the phone with `session-log.csv` and `latest.log`: a new world, three render distances (4, 8, 12), walking and flying, five minutes each, plus one background and return. Record footprint, free memory, thermal state, battery drop per 10 minutes, and frame time (frame time is not yet logged and is the gap: it needs a counter in the session log or the engine's own frame stats). Output: a table in `benchmarks/ios/` with the device, iOS version, commit and settings.
3. **Tune (M7) from the table.** Defaults for render distance, resolution scale, Auto Performance thresholds, Mobile preset. Only measured contributors.
4. **Touch polish.** Drag to spread a held stack across slots (competes with scrolling, so it needs a hold-first rule), haptics on hit, break and place (`UIImpactFeedbackGenerator`, behind a setting), a better inventory layout, and a controller layout when one is paired.
5. **Launcher extras (M12).** Worlds (list with size and date), Screenshots and Logs. Signature checks, update checks and world backup were considered and removed by the owner on 2026-11-10; signed Marketplace projects stay refused for now.

**Progress (2026-11-14; implementation evidence only).** Launcher responsiveness work moved file/settings reads and other repeated work off the main thread and added main-thread tick/stall columns to `session-log.csv` (`SESSION_LOG.md`). The log also records footprint, available memory, thermal state and battery, but has no engine frame times or GPU-memory breakdown and has not been tested on a phone. Mobile/Auto Performance controls and the touch editor/calibration/cursor have implementation and unit-test coverage, but no measured before/after performance or battery result is recorded. In-process Play remains experimental and off by default; Quit Game still exits rather than returning to the launcher. Logs/Diagnostics exist; Worlds and Screenshots do not. M15 remains open pending a current-build phone test, the return-path decision/test and a repeatable measured route.

**Progress (2026-11-14, later).** The engine hold (Play without closing the app) used to render the title screen every frame behind the launcher; it now draws nothing and wakes every 50 ms while it waits (`Loading::about_to_wait` and `draw`, `HORIZON_CHANGES.md`), and the launcher releases its caches (backdrop bitmap, parsed descriptions, cached images) when it is dismissed, so the game keeps the memory. Lightweight visuals (Settings > Look) draw repeated glass as flat tinted shapes, also automatically in Low Power Mode. The game-files check no longer parses the manifest and walks the folder before Play appears. None of this has a before and after number yet; M15 step 2 is still the gap.

**Not in M15, still open.** Completing Play-without-relaunch and Quit-to-launcher (M24; the experimental entry path is built but unvalidated), preparing the game files on the phone (M8a/M8b, needs the JIT test), Mojang's approval for sign-in (M9), multiplayer work if restored to scope (M10), and M11's signing/install guide and clean-phone acceptance test.

**Risks.** Tuning to one device (the owner's iPhone 12, 4 GB); thermal throttling makes runs hard to compare, so each run records its starting thermal state; an `horizon/` edit for item 1 adds to the rebase list.

**Depends on.** M5 (done). Item 1 needs the owner's approval to edit `horizon/`.

---

## Milestones M17 to M20 and M22 (added 2026-11-10, after the game ran on the phone)

These come after M15. They were chosen because each one removes a real risk or a real annoyance for someone who plays on an iPhone, not because the engine has a feature to show off. Facts about the engine below were read from the source on 2026-11-10; things not yet checked are marked **to check**. Since this section was written, partial foundations have landed (touch editor/calibration/cursor, Auto Performance, crash reporting/diagnostics/logs, session telemetry, and CI build/stack/shell checks). None of M17–M20 or M22 has met its full success test; the overview table and M15 note distinguish those pieces from completed device work.

### M17. Smooth and efficient rendering

**Why.** "Runs" is not "feels smooth". iPhones with ProMotion can show 120 Hz, older ones are 60 Hz, and drawing faster than needed burns battery and heat. Frame pacing is also what makes touch look-around feel good.

**What the code shows.** The renderer picks a wgpu present mode (`gfx.rs`, it prefers Mailbox when the surface offers it). Whether Metal on iOS honours that, what frame rate the surface actually runs at, and whether the engine has a frame limiter that works on iOS are **to check**.

**Work.**
- Measure first (M15 step 2): frame time distribution (average, 1% low, worst), not just FPS.
- **Frame rate cap setting** in iMC Settings: 30, 45, 60, Device maximum. Default: 60 (to be set from the numbers, not guessed).
- **Battery modes** tied to iOS state: Low Power Mode lowers the cap and render distance (the session log already records Low Power Mode and thermal state); thermal `.serious` steps down a level, `.critical` another, and quality comes back slowly (the same no-flapping rules as Auto Performance).
- **Idle in menus**: in menus and the launcher, draw at a low rate (menus do not need 120 Hz).
- **Pause when covered**: confirm nothing draws or ticks when the app is in the background (M4 covers suspend; verify with the log).

**Risks.** A frame cap that fights the display link gives stutter instead of savings; test on the real device only. Any engine hook is a `horizon/` change and needs the owner's approval.

**Success test.** On the same route and settings: average battery drop per 10 minutes and peak thermal state, before and after, with 1% low frame time no worse. A change that saves battery but worsens 1% low is rejected.

**Depends on.** M15 (the measuring), M6.

### M18. Controller support on iOS

**What the code shows.** The engine has a gamepad layer (`game/pad/`) and an optional Cargo feature `controllers` that pulls in `gilrs` (and a DualSense HID crate). **First thing to check: whether the iOS build compiles that feature in at all**; if not, the engine has no hardware controller input on the phone, only the injected virtual pad that touch uses. Whether `gilrs` sees an MFi, Xbox, PlayStation or Backbone controller on iOS is also **to check**: iOS exposes controllers through the `GameController` framework, and a crate that reads HID directly may see nothing there. Turning on the feature or adding a crate changes dependencies, which needs the owner's approval.

**Work.**
- Pair a controller and see what the engine reports (the diagnostics screen can list `GCController.controllers`).
- If the engine sees nothing, add a small bridge in `platform/ios` that reads `GCController` and feeds the engine's injected pad state (the engine already merges an injected state with the hardware one, see `IOS_TOUCH_AND_LIFECYCLE_DESIGN.md`). That is app code, not a `horizon/` change, if the hook is reachable from outside; if it is not, it is a small `horizon/` edit and needs approval.
- Auto-hide the on-screen buttons when a controller is connected, show them again when it disconnects; menu navigation with the d-pad; button hints already exist (the "controller hints" in `IMC_SETTINGS.md`).
- Haptic rumble on supported controllers (to check).

**Success test.** Connect one controller, play five minutes: move, look, mine, place, open the inventory, use the menus; disconnect it mid-game and the touch controls return without a restart.

**Depends on.** M5. Needs a controller for the owner to test.

### M19. Touch comfort and accessibility

**Why.** A touch layout is where an iOS port is judged first. Several things are missing that players of other mobile games expect.

**Work (each is a setting with a safe default).**
- **Haptics** on break, place, hit, and taking damage (`UIImpactFeedbackGenerator`), with an intensity setting and Off. The launcher already uses selection feedback (`GlassControls.m`), the game has none. Needs a small bridge between the engine and the app; the least invasive route is a C function the engine calls (a `horizon/` edit, needs approval) or reading the game's log events (fragile, not advised).
- **One-handed layout**: left-handed mirror, a smaller steering area, buttons lowered. Builds on the existing touch controls editor.
- **Chat and screenshot access without custom buttons.** The owner dropped the custom extra buttons, so this needs another route, for example a small menu on the pause screen or a two-finger gesture (decide with the owner). The engine already saves F2 screenshots to `screenshots/`. **Screenshots then show in the launcher** (the Screenshots page from M12) with Save to Photos and Share (adding Save to Photos needs the photo-library permission in the Info.plist).
- **Drag to spread** a held stack across slots (competes with scrolling, so it needs a hold-first rule; see the note in the memory file).
- **Bigger text and buttons** setting, and respect for iOS Dynamic Type in the launcher.
- **Safe-area aware layout** on phones with a notch or Dynamic Island, and a check on small phones (iPhone SE) and iPads (to check; the app is built for iPhone first).

**Success test.** Five people (or the owner on three days) play ten minutes each with and without the changes; list what still hurts. A setting that nobody turns on is a candidate for removal, not for more options.

**Progress (2026-11-14).** Done from this list: a left-handed layout (a built-in and a saved-layout slot), the safe margin and screen shift settings, the editor in the game and a second one in the launcher (full-screen landscape, drag, size, opacity, hide), calibration, cursor speed and hold settings, a Phone preset row. Not done: haptics during play (the launcher has a haptics setting; the game has none), bigger text and buttons beyond the system text styles the launcher uses (it should follow Dynamic Type; not checked), drag to spread a held stack, the chat and screenshot route without custom buttons, a screenshots page, and the iPad and small-phone check.

**Depends on.** M5. Some items need `horizon/` edits and the owner's approval.

### M20. Reliability and diagnostics

**Why.** The launcher already warns after a crash, but it cannot tell a crash from a force-quit, and a player who hits a bug has no easy way to report it.

**Work.**
- **Clean exit** (the first step of M15) so a normal exit does not look like a crash.
- **Crash explanation**: after a crash, show the cause in plain language where it is known (out of memory, out of disk space, corrupt resource).
- **Out-of-memory story**: iOS kills an app silently; use the session log's last footprint and available memory to say "the game was likely closed by iOS because it used too much memory" and offer to lower the render distance. This is the single most common iOS failure to explain.
- **Disk space guard**: warn when free space is under 1 GB and before a download; never let a save fail silently.
- **Bug report bundle**: one button that makes a zip of `latest.log`, `crash.txt`, `session-log.csv`, the settings and device info, with no account tokens and no world data, and opens the share sheet. The existing Diagnostics share only sends one file.
- **Log viewer** page in the launcher (the Logs page from M12) with search and filter.

**Success test.** Force each failure on purpose (low memory by a high render distance, a full disk, a corrupt setting file, a swipe-away) and see a correct message and a working way out for each.

**Progress (2026-11-14).** Done: the Diagnostics page is a tool, not a log viewer: a check-up the person runs (memory left before iOS ends the app, heat, battery, storage, game files, network reachability and speed to Microsoft, Xbox, Mojang and the registry, account, settings files, last crash and session, signing and JIT), each with advice, a report to share, and "share all diagnostic files"; a Logs view with a plain-language crash reading (including "the system ended the app", the out-of-memory story), a game log with level filter and search, a session chart and the start-up report; a free-space check before and during download. The launcher's crash banner shows only for a report the person has not opened. Not done: the clean exit (Quit Game still ends the process, so a normal exit can look like a crash), a one-zip bug-report bundle with settings and device info, and the forced-failure tests.

**Depends on.** M15 step 1.

### M22. Test and release pipeline

**Why.** Everything so far was checked by CI compiling and by Python copies of the rules. There is no automated test of the real Objective-C, and every device test depends on the owner doing it by hand.

**Work.**
- **Run the Objective-C rule code in CI** on the Mac runner (a small test target that links `MarketIndex.m`, `FileBrowser.m`, `AccountModel.m` and others, with the same cases the Python copies use), so a change to the code cannot silently diverge from its test.
- **Simulator smoke test**: launch the launcher in the iOS simulator on the runner and walk every screen (it catches layout crashes, not the game, which needs a device).
- **A fixed on-device test route** (M15 step 2) written down so any build can be compared to the last, with the numbers kept in `benchmarks/ios/`.
- **Release notes** generated from the commit messages, and a one-page signing guide for the IPA (SideStore, iloader, LiveContainer) so a new tester can install without help.
- **Version display** in About: release number, commit, and Horizon snapshot, so a bug report says which build it came from.

**Risks.** Simulator runs cost CI minutes; keep them short and only on changes to `platform/ios`. Respect the standing rule about not pushing during a 10+ minute build.

**Success test.** Break a rule in `FileBrowser.m` on a branch and see CI fail on the Objective-C test, not just the Python one.

**Depends on.** none; can run any time.

### What was left out on purpose

- **iPad layout and Apple Pencil**: possible later, but the owner's device is an iPhone 12 and nothing can be tested on an iPad.
- **iCloud sync of worlds**: tempting, but iCloud Drive is not reachable from a sideloaded app signed with a free certificate, and sync conflicts can destroy worlds.
- **A custom render backend or shaders for Metal**: the engine already renders through wgpu on Metal; changing that is a research project, not a milestone.
- **App Store distribution**: ruled out in the decisions doc.

---

## M25. Optimizing game performance (started 2026-11-17)

The most important work for an iPhone Minecraft port (owner). One plan, in `IOS_PERFORMANCE_PLAN.md`: what performance means (smooth, stays alive, stays cool,
light on the battery), the rules (no change without a before and after, one change at a time, chosen by the platform, pixels and parity stay), the
levers that already exist, the instrument built on 2026-11-17 (the engine's frame times in `session-log.csv`, `tools/perf_summary.py`), the fixed route
for the baseline (three runs), how to read the baseline to find the bottleneck, the order of tunings, and how to keep the numbers from getting worse.
M6 (benchmark baseline), M7 (memory and thermal tuning), M15 steps 2 and 3 and M17 (frame pacing, battery modes) are now steps of this plan, and their
text above is the detail it draws on.

**Next:** the owner plays five minutes on the newest build and shares the session log (a first look); then the baseline route.

---

## M24. Launcher v2 (added 2026-11-10, owner decisions)

**Decisions (owner, 2026-11-10).**
- The launcher becomes **SwiftUI**, modelled on the layout of the `heyskylo/horizon-ios` fork (Play, Packs, Settings tabs, a large title with a small eyebrow line, a round account button, a hero card on Play) but with its own look, not a copy.
- **Portrait by default** for the launcher. The game stays landscape.
- **Real Liquid Glass or none.** Glass is drawn only by the system: SwiftUI `glassEffect`, `.glass` and `.glassProminent` button styles and the system `TabView` bar on iOS 26 and later; on older systems the controls use the system's own materials and bordered buttons. No hand-drawn imitation. If a piece cannot be done natively, it is left plain and this is said, not hidden. (The earlier attempts failed because the CI used Xcode 16 and the hand-built UIKit glass sat on a near-black background; see `LAUNCHER.md`.)
- **Play and Quit Game inside one process** (the fork's design), so Play is instant and the game can return to the launcher. This edits `horizon/` (approved by the owner on 2026-11-10), kept small, iOS-gated, and listed in `HORIZON_CHANGES.md`.

**Verified before starting (2026-11-10).**
- The fork keeps one winit loop alive and swaps the engine in and out (`enum App { Loading, Ready }`), with a launcher request channel in `game/launcher.rs` (601 lines) and a `horizon-ios-launcher` crate (593 lines). Our snapshot has the same `enum App` skeleton in `game/loading_screen.rs` but is a **different engine revision** (about 5,000 lines apart in `game.rs`), so the fork's files cannot be copied; the change is written against our code with the fork as the blueprint. The fork is MIT licensed; copied ideas keep its notice.
- **Preparing the game files on the phone is not available**, in the fork either. Their one-tap download fetches a ready-made archive from a third-party server (`cdn.gayfeet.lol`), which would break the rule against distributing Mojang-derived files. Ours downloads from Mojang (5,215 files) and the Java preparation still waits on the JIT test (M8a). The Play screen therefore says plainly that the files must be prepared on a computer and imported until M8a is proven.
- Native glass needs the iOS 26 SDK. The `macos-15` runner has Xcode 16; `macos-26` has Xcode 26.6 and the iOS 26 SDK.

**Stages (each ends in a build you can test on the phone).**
1. **Toolchain (implemented).** CI runs on `macos-26` with Xcode 26.6; deployment target stays iOS 16. The build is passing, but the current IPA still needs a physical-phone test.
2. **SwiftUI launcher, still with the relaunch.** Play, Packs, Controls and Settings tabs with the system tab bar, portrait; the existing Objective-C logic (downloader, Marketplace client, file rules, accounts, settings) is reused through a bridge. Success test: every screen reachable, the tab bar is the system's, nothing hand-drawn.
3. **Engine: Play and Quit Game in one process.** The launcher is presented over the game window; Play starts a fresh engine, Quit Game tears it down and shows the launcher. Memory after repeated cycles is measured on the phone (the fork measured only on a simulator).
4. **Polish.** Download screen with speed and time left, button states that say what is happening, empty states, screenshots.

**Progress (2026-11-14).** Stage 1 (macOS 26/Xcode 26 CI) is in place. Stage 2's SwiftUI launcher is implemented and CI-built, but the current shell has no documented phone walkthrough. Stage 3 has a source implementation of the engine hold, launcher overlay and orientation transition behind the off-by-default `inProcessPlay` flag; it has not been validated on the current phone build. As of this date the full Quit Game return-to-launcher path is not implemented, and the five-cycle memory test remains open (both changed on 2026-11-15: Quit Game was built; the memory test is still open). Stage 4's download progress/speed/time-left UI exists in source; device behavior and the full polish acceptance test remain open. See `LAUNCHER.md` and `NEXT_STEPS.md`.

**Progress (2026-11-14, later).** Stage 2 is done in the sense that matters for the plan: the launcher is SwiftUI on the system tab bar and glass, portrait, and the owner uses it. It has since been remade completely (palette presets, Controls tab, touch editor, Diagnostics, Marketplace, file manager, app icons that follow the colour theme; `LAUNCHER.md`). Stage 3: Play without closing the app works behind a Developer-options switch (the engine starts with the app, waits, the launcher sits in its own window above it; phone test 2026-11-11, then the boot-screen flash was fixed by raising the cover before winit's window shows and starting the engine window in portrait). The idle-engine fix of 2026-11-13 made the wait cheap. **Still open on this date:** Quit Game returning to the launcher (the request groundwork in `ios_hold` exists and is inert) and the five-cycle memory test. Stage 4 is done in source: speed and time left, retry, a Play button that shows its state, empty states and plain error text.

**Progress (2026-11-15, and still the state on 2026-12-06).** Quit Game returns to the launcher (`App::Idle` in `game/loading_screen.rs`; `HORIZON_CHANGES.md` section P.4). It is compiled and unit-tested, and it has not been run on a phone. The five-cycle memory test is still open. The fork cited above as `heyskylo/horizon-ios` now redirects to `Kelly-Inc/horizon-ios`.

**Risks.** Stage 3 is the risky one: the engine tear-down must release GPU and memory on a 4 GB phone, and a mistake can crash or leak. It is kept behind a flag until the repeated-cycle numbers are good. Xcode 26 CI is already in place; the remaining gate is current-build testing on a physical phone, not the toolchain migration.
