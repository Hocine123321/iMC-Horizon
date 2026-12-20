# Next steps (updated 2026-12-07)

The README is the status, edited 2026-12-07:

- **Play without closing the app** is built, tested and on by default (v3.0).
- **Microsoft account sign-in (M9)** is built.
- **Performance and iOS polish (M15, M25)** are near complete.
- **Downloading and preparing game files on the phone (no PC) (M8):** the download is written and greyed out unless Developer options > In testing > *Download Minecraft on this phone* is on. Preparing the files on the phone is built and its Rust half is proven equal to a Java preparation (`docs/ios-evidence/tables-equivalence.md`), but not run on a phone. Import a folder prepared on a computer.
- **Controllers** are built (`ControllerBridge.m`, `HORIZON_CHANGES.md` section U). **Game files** are checked against the manifest (`GameFilesVerifier.swift`), and a start that never reaches "game started" is counted in `start-trouble.txt`.

The order below is the working plan from 2026-11-15. Where it still calls sign-in, Play without closing, or performance an open item, the README status above replaces that.

Facts recorded before that edit:

- Releases are numbered v3.0, v3.1, ... from 2026-12-07 (workflow-counted; the older v1 to v67 tags are the previous numbering, and a v68 tag from that stream was also cut). Releases are the live list. CI keeps v3.0 and the newest 15 other `v3.N` tags.
- Playing needs no JIT. Download is greyed out until the on-phone preparation is proven on a phone (a tester can switch it on in Developer options).
- **iPhone Duo is paused (owner, 2026-12-08).** v3.0 is the only release that supports Duo (built with the iOS 27 SDK; it closed instantly on the owner's iPhone 12). v3.1 and later use the iOS 26 SDK and run on a Duo in the small window. **Do not build with the iOS 27 SDK** (runner `xcode-27`) until the app adopts the UIScene life cycle: iOS 27 refuses apps built with the latest SDK that lack scenes. Adopting scenes under winit is the open item if Duo is picked up again; the plan is in `LAUNCHER.md`.
- 2026-12-10 batch, **not tested on a phone** (CI compiles it): the live **How to prepare** page (read from GitHub, kept copy offline); Packs: **Update** badges on installed packs (the registry's from its index; Modrinth's looked up one by one when the Installed tab opens), an **Update all** button, icons and summaries kept for installed Modrinth packs (`marketplace/modrinth-meta.json`, a launcher-only file; the install record is shared with the desktop launcher and is not extended), and **Sort** and **Category** menus (Modrinth: Default, Most downloaded, Newest, Recently updated, Most followed, and its categories; the registry's tabs: Most downloaded, Name); one `GameVersion.minecraft` constant; Play shows one notice at a time (files, then crash, then update) with a "+N more" chip; Controls sections fold (Controller and Calibration start folded) with a Jump to menu; text-size and VoiceOver fixes on the project page. **Not done:** B5 localisation (SwiftUI `Text` literals are already localisable, so the only step left is adding a String Catalog once a language is chosen; right-to-left needs its own pass).
- 2026-12-09 batch, **not tested on a phone**: Media tab and page layout, Markdown fix, small Report a bug button, the false "ended unexpectedly" card (the 5-second timer in `CrashReporter.m` re-created the `.running` marker after the app went to the background; now gated by a flag on the timer's queue), launcher settings reaching the game at Play (`HORIZON_CHANGES.md` V), the Guide button drawn as a vanilla button (T).
- Tested on the owner's phone and working (2026-12-08): the update check, Report a bug with the diagnostics zip, the touch editor's orientation in Play-without-closing, Play without closing as the default, Modrinth first, the 3.x versions. Not tested: iPhone Duo (v3.0 only, paused). Swift is still not compiled in the authoring container; CI is the compile check.
- Sign-in uses the built-in legacy app ID (`00000000402b5328`). Developer options can still save a different ID in `app-id.txt`.
- `horizon/` differs from baseline `6a824fc` by **74 files, +11762 / -136** (checked 2026-12-09). Sections S and T are the loading veil and the Guide button. Section U is controller support.
- The launcher's touch editor was redrawn to match the game's (2026-12-06, release v65). `horizon-client-input` has 407 `#[test]` functions (339 when the touch note below was written). That count was not re-run as `cargo test`.
- `fabric-layer/` (2026-11-21) reads Fabric jars and does not run mods. See `FABRIC_LAYER.md`.
- The Marketplace tries Horizon's signed registry list at `https://dl.playhorizon.dev/dist/registry.json` first (checked 2026-12-11). The list pins the SHA-256 and size of the index at `https://dl.playhorizon.dev/mods/objects/<sha256>`. If that source fails, the app reads `https://horizon-rust.github.io/horizon-mods/index.json`, then the cached copy. `https://dl.playhorizon.dev/mods/index.json` answers 404 and is not fetched. Icons may end in `?v=<hex>`; that cache-buster is accepted. A project with a key or signature is still refused on install, because the minisign check is not written. [playhorizon.dev](https://playhorizon.dev) is up.

This is the working plan from 2026-11-15. Read the objective first; if a task does not serve it, it waits.

## Objective

Make iMC the best way to play Minecraft: Java Edition on an iPhone: the game runs well and is smooth, and the app around it (the launcher) feels like a finished native iOS app, not a developer tool.

The game runs on the phone (confirmed 2026-11-10) and the launcher has been remade and is in daily use by the owner. The touch controls are polished and the launcher's main parts are done (owner, 2026-11-15). The README (2026-12-07) leaves preparing the game files on the phone, with no PC, as the open part of M8. Worlds and Screenshots pages are still not in the launcher.

## Rules that stay in force

- Never commit Mojang files. No dependency or `Cargo.lock` change without approval.
- Do not push while a build of 10 minutes or more is running.
- `horizon/` may now be edited, but only in small, iOS-gated, documented changes (`HORIZON_CHANGES.md` and the patch files), approved by the owner on 2026-11-10.
- Glass is the system's or nothing: no hand-drawn imitation. If a piece cannot be done natively, it stays plain and we say so.
- Telemetry stays as it is. The file manager stays inside `Documents/Horizon` and asks before deleting. The Marketplace never installs native mods.
- Removed by the owner and not coming back: world backup and export, signature and update checks, multiplayer polish (old M16, M21, M23), custom extra buttons.

## What has been done (2026-11-10 to 2026-11-14)

Evidence labels: **phone** = the owner has used it on the phone and reported back; **CI** = compiled by CI (and, for Rust logic, covered by tests), not yet confirmed on a phone. Releases named here are as of 2026-11-14 (v59). The newest published IPA on 2026-12-06 is v65.

**Toolchain and pipeline**
- CI builds on `macos-26` with Xcode 26 and the iOS 26 SDK (v35 onward); the build fails if the SDK is older. It repeats the compiler's first errors as annotations, checks the stack budget (the check was made to match frames by stable name pieces, 2026-11-13), checks that the built app carries every alternate icon, and the shell check keeps the theme list, the icon sets and `project.yml` in agreement. Every IPA carries its version, build number and commit, shown in About. (CI)
- The repository was renamed to `iMC-Horizon` (2026-11-13) and has a root MIT licence and a README. `CODE_MAP.md` says where everything is.

**Launcher (M12, M13, M14, M24 stages 2 and 4): the main parts are done (owner, 2026-11-15); the Worlds and Screenshots pages and a few file-manager and Marketplace extras remain (item 6)**
- Remade in SwiftUI, portrait, on system Liquid Glass: Play, Packs, Controls and Settings tabs, a blue-and-red palette with nine presets and any two colours, Lightweight visuals, haptics, a dirt-block app icon with one alternate icon per colour theme (or picked by hand). The old UIKit screens are gone. **phone** (the owner has used it and reported problems, which were fixed in later builds; there is no formal walkthrough yet)
- Account page with the player's head (from Mojang's servers, optional), sign-in code card, ownership check. Download page with speed and time left, retry and states. Game files page (import, check, delete). File manager (flat tinted list, swipe actions, rename, add files, text viewer, share). **phone** for the head, file manager and Marketplace; the rest CI.
- Marketplace: registry and Modrinth resource packs, install, update, remove, the mod switch, page arrows, and a project page laid out like an App Store product page (2026-12-09: centred hero with a 120 pt icon, the source and author in the theme colour and a dotted facts row; one wide capsule Install button; a **Preview** row of gallery images that scrolls sideways, with a full-screen pager, and YouTube/Vimeo links found in the description opened in the browser; the description and changelog folded; a **Details** card of outlined icon boxes, one fact each; Modrinth's gallery comes from the same `/project` request as the body). Not done: a "More by this author" row. The first layout (Overview / Description / Media tabs, `MarketDetailClassic.swift`) is kept behind **Settings > Marketplace > Classic project page** (`Prefs.classicProjectPage`, off by default); both share `MarketDetailController`. The Markdown renderer (`MarkdownLite`) no longer lets an unclosed code fence swallow the rest, drops empty headings and flattens table rows. (CI, 2026-12-09, not tested on a phone)
- Diagnostics is a real tool now: a check-up the person runs (thirty-six checks with advice and a shareable report), a log viewer (crash reading, filters, memory chart), and tools. (CI)
- "Checking the game files" no longer waits for the whole manifest to be parsed and the folder walked; the verdict is remembered per manifest and the Play tab paints the last answer at once. (CI)
- Developer options (unlocked from About) hold the experimental switches. A lag pass moved file and settings work off the main thread; the session log gained main-thread tick and stall columns.

**Touch controls (M5, M19): polished, considered done by the owner on 2026-11-15**
- Touch editor overhaul (2026-11-09): size and fade sliders, snap and guide lines, overlap and safe-area checks, a panel that folds away, named layouts. The in-game editor is joined by an editor in the launcher (full-screen landscape).
- Cursor mode, a trackpad-style pointer for menus (2026-11-10); touch calibration; a Back button; Attack and Use fixed; Return from the iOS keyboard sends.
- 2026-11-13 and 14: Bedrock-style world controls (a tap hits or uses, a rest holds), a steadier inventory cursor (slower right click, wider slop, tap-drag grab off by default), a Shift button, Cursor and Shift in the editor, two more built-in layouts (Bedrock, Big thumbs), a "Phone preset" row that shows its state, and hold-on-air off by default with a longer wait when on. `cargo test -p horizon-client-input` covers the logic (339 tests at the time); the `game/` glue is CI-compiled. The launcher's Controls tab edits all 27 game settings through the same file. (CI; the Bedrock controls are the newest thing to try on the phone)

**Play without closing the app (M24 stage 3)**
- Built behind a switch in Developer options: the engine starts with the app and waits, the launcher sits in a window of its own above it, Play goes on without a relaunch. Tried on the phone 2026-11-11 (it worked; the boot-screen flash that showed up was fixed). **phone**
- 2026-11-13: while the engine waits it now draws nothing and wakes every 50 ms (it used to render the title panorama every frame behind the launcher, which heated the phone and made the launcher lag), and the launcher gives back its caches when it is dismissed. (CI; not measured)
- **2026-11-15:** Quit Game now goes back to the launcher (`App::Idle`: the game and its window are dropped, the launcher comes back, the next Play loads a fresh game). Compiled by CI, unit-tested for the hold logic, **not yet run on a phone**. **Not done:** the five-cycle memory test (the loaded game resources are kept once and reused, so they should not grow per cycle; nothing else is measured). **CI**

**`horizon/` on upstream 2832168 (2026-11-15)**
- `horizon/` was rebuilt on the newest upstream Horizon and every iOS change re-applied; the branch `horizon-update` was checked against the old port (every touched file, every added line, tests, the IPA) and merged into `main`. One lost edit was found and restored (Safe Mode's cap on the server's chunk radius). `docs/HORIZON_BASELINE`, the index and the patches now describe the new import (section R of `HORIZON_CHANGES.md`). **CI**

**`horizon/` on upstream 6e51d03 (2026-12-11)**
- `horizon/` moved to upstream `6e51d03` with a 3-way merge (section X of `HORIZON_CHANGES.md`) so shader packs written for the newer shader API (`[frame] fog = "pack"`, `vanilla_fog`, more limits) load. The v3.8 parse shim is gone. The iOS bridge starts the game through `horizon_game` / `horizon_mod_host`, without the desktop 136 MiB stack check. **Not seen on a phone;** CI (compile, 760 KB stack budget) is the only check so far. **CI**

## The order

### 1. Go through the current build on the phone, and keep a list
Install the newest release and walk every tab (Play, Packs, Controls, Settings and every page under it), the touch editor, the new Bedrock controls and the alternate icons (the one thing nobody has seen: whether a re-signed install keeps working alternate icons). Write down what looks or behaves wrong. This turns "CI-compiled" into "seen" for most of the list above. Done when the list is empty or turned into tasks.

### 2. Test Quit Game and measure Play without closing the app (M24 stage 3)
The README (2026-12-07) records Play without closing the app as built and on by default. The notes under this heading are the 2026-11-15 plan.

Built 2026-11-15 (see above). Next, on the phone: Play, Quit Game, Play again, five times, writing down the footprint after each (Diagnostics prints it; record it in `docs/ios-evidence/`). Done when five cycles leave memory flat and the switch can move out of Developer options. If a cycle does not return the memory, the fallback is the relaunch Play had before.

### 3. Optimizing game performance (M25, with M15: near complete in the README of 2026-12-07)
The plan is `IOS_PERFORMANCE_PLAN.md`. Phase 0 is built (2026-11-17): the session log now holds the engine's frame times, and `tools/perf_summary.py` turns a log into the numbers the plan compares. Next: play five minutes on the newest build and share the session log (a first look), then the fixed baseline route, three runs, on the phone. Only then are defaults (render distance, resolution scale, Safe Mode thresholds, frame pacing and 60/120 Hz) changed, each with a before and after. Also measure whether the idle-engine change (2026-11-13) made the launcher smoother with Play without closing the app on.

### 4. Preparing the game files on the phone, with no PC (M8a, M8b)
This is the open item in the README (2026-12-07): the download is written; preparing the files on the phone is not. On the owner's phone `MAP_JIT` was refused twice with a debugger attached; the `allow-jit` entitlement test build exists (2026-11-10) and no result from it is recorded. `IOS_PREPARE_WITHOUT_JIT.md` lists the routes that need no JIT and what each costs. A folder prepared on a computer (`PC_PREPARATION_GUIDE.md`) is how the game runs today. Download from Mojang is written. Sign-in (M9) is built.

**Update 2026-12-19:** merged into `main`. **2026-12-20:** the tables pack `tables-26.3-o5` was built by CI (run 50617981972, 4,174,223 bytes, assembled equals prepared) as a DRAFT release, and its SHA-256 `752d6734e268b5d85c8b9c4d147bae588d8e36d80de898c6bb487c651a2fa9e7` is in `TablesPackPin.swift`; the owner still has to publish the release. **2026-12-20:** after a good prepare the app offers to remove the Mojang download folder (asks first; removes without asking under 5 GB free; switch in Settings > Game > Downloads, on by default; `docs/LAUNCHER.md`). `assemble` also copies the sounds from the launcher asset store the download already filled (no second download, none bundled in the app; about 380 MB of extra disk because the stage copies instead of linking). `tables-equivalence.yml` passed on real Mojang jars (assembled without Java equals prepared with Java, 46-file 4 MB pack; `docs/ios-evidence/tables-equivalence.md`). Still before the download can leave Developer options (`devGameDownload`) for Settings: the owner publishes a tables-pack release and its SHA-256 goes into `TablesPackPin.swift`, and one real run on the phone is recorded. **Earlier status 2026-12-16 (branch `prepare-on-phone`, then not merged):** the owner chose the tables pack (Route B) with a Zero JVM spike (Route D). Written: `pack-facts` and `assemble` in `horizon-prepare`, the equivalence and draft-release workflows, the launcher flow (dark: the pack hash is a placeholder and `PhoneAssembler.available` is false). Still to do before `Features.gameDownload` becomes `true`: the equivalence workflow green, the iOS bridge call (needs the owner's approval of a `Cargo.lock` change), a published release the owner approves in writing, and one real run on the phone recorded in `docs/ios-evidence/`. See `docs/superpowers/specs/2026-12-15-prepare-on-phone-design.md`.

### 5. Sign-in (M9)
**Built** (README, 2026-12-07). **Decided 2026-11-15:** the test sign-in (another launcher's app ID, the legacy Microsoft endpoints) becomes the real sign-in for everybody, since most Minecraft launchers sign in this way, and the plan of registering the app's own Azure app and waiting for Mojang's approval is dropped. **Built 2026-11-17:** the default app ID is `00000000402b5328`; the build's own-ID path and the "test mode" wording are gone; Developer options keeps "Use a different app ID".

### 6. Launcher pieces that do not exist yet
Worlds list (size and date) and Screenshots page (with Share and Save to Photos) (M12); folder import and quick links in the file manager (M13); checking signed Marketplace projects and revoked installed ones (M14). World backup and export, signature and update checks stay removed.

### 7. Later, each on its own
Haptics in the game and an accessibility pass (M19: bigger text, a one-handed layout beyond the left-handed one). Controller support (M18) is built: `ControllerBridge.m` reads GameController and the engine pad plays it (`HORIZON_CHANGES.md` U). Report a bug (M20) is a Settings and About button that opens GitHub Issues and can attach a redacted diagnostics zip (`BugReport.swift`). Still open there: a clean-exit marker and running the shell-rule tests in CI, plus a signing guide (M22, M11).

## What the owner needs to do
The README (2026-12-07) leaves one open piece: preparing the game files on the phone, with no PC.
- Say whether the entitlement test build (item 4) could run the probes: Settings > Diagnostics > Tools > "Run the JIT probes on the next start".

## Reference
Roadmap: `IOS_IMPLEMENTATION_ROADMAP.md` (milestone table and dated progress notes). Decisions: `IOS_DECISIONS_AND_APP_VISION.md`. What the launcher does: `LAUNCHER.md`. Where code lives: `CODE_MAP.md`. What changed under `horizon/`: `HORIZON_CHANGES.md`. What happened and why: `SESSION_LOG.md`. Fork findings: the `heyskylo/horizon-ios` repo, which now redirects to `Kelly-Inc/horizon-ios` (MIT; keep its copyright notice if code is copied).
