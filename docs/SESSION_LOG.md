---
title: The session log
summary: A local timeline of memory, heat and battery while the app runs, written to a file on the phone for the benchmark and tuning milestones (M6, M7). Nothing is sent anywhere.
---

# The session log (2026-11-09)

**What it is.** While the app runs (the launcher and the game), a timer writes one line every
5 seconds to `Documents/Horizon/session-log.csv`. It is the timeline that frame times and memory
tuning (M6, M7) are compared against, and it is useful now: after a test it shows when the phone
got hot, how close the app came to its memory limit, and what the battery did.

**It stays on the phone.** Nothing in it is sent anywhere. The launcher's **Diagnostics > Share**
button hands the file to you, and you decide what to do with it. (This is separate from Horizon's
own "I'm playing" ping, which is unchanged.)

## The columns

| Column | Meaning |
|---|---|
| `seconds` | Seconds since the app started. |
| `footprint_mb` | The app's memory footprint (`phys_footprint`), the number iOS judges the app by. |
| `available_mb` | How much more memory iOS says the app may use (`os_proc_available_memory`). When it nears 0 the app is killed. Empty on the simulator (no limit reported). |
| `thermal` | `nominal`, `fair`, `serious` or `critical` (`ProcessInfo.thermalState`). From `serious` iOS slows the phone down. |
| `low_power` | 1 if Low Power Mode is on. |
| `battery_pct` | Battery level, 0 to 100. Empty if iOS does not say. |
| `battery_state` | `unplugged`, `charging`, `full` or `unknown`. |
| `foreground` | 1 in the foreground, 0 in the background. A background/foreground test (M4) shows as a run of 0s. |
| `main_ticks_per_s` | How many times per second the main thread answered a display-link tick (a healthy phone shows its screen rate, 60 or 120). Empty in the background. |
| `main_stalls` | Gaps over 50 ms between two ticks in this 5 second window. 0 is what you want. |
| `main_worst_ms` | The longest gap between two ticks in the window, in milliseconds. |
| `frames_per_s` | Frames the **engine** rendered per second in the window (added 2026-11-17). Empty while the engine draws nothing (it waits for Play, or the app is in the background). |
| `frame_avg_ms` | The average time of those frames, in milliseconds. |
| `frame_worst_ms` | The slowest frame in the window, in milliseconds. |
| `frames_over_17ms` | How many frames took longer than 16.7 ms (missed a 60 Hz refresh). |
| `frames_over_34ms` | How many took longer than 33.4 ms (missed 30 Hz). 0 is what you want. |

The five `frame` columns come from the engine itself (`frame_probe.rs` in `horizon/`, read through the bridge each sample), which
is the number the performance plan (`IOS_PERFORMANCE_PLAN.md`) is measured by. The three `main_` columns (added 2026-11-12) measure the thread that feeds the engine's window events and the
launcher, not the engine's own frames. A low `main_ticks_per_s` with stalls means that thread is being held up;
a normal one with a laggy game points at the engine's render or simulation threads instead.

A value iOS could not give is **empty, never 0**, so a 0 always means a real zero.

The first lines start with `#` and name the device, iOS version and app build. A spreadsheet or
`pandas.read_csv(..., comment="#")` skips them.

## Files and limits

- `session-log.csv` is this run. At the next start it becomes `session-log-previous.csv` (the one
  before that is deleted), so a crash's log survives the relaunch.
- A file reaching 2 MB (about 11 hours) is replaced by a fresh one, so it cannot grow without bound.
- One sample is a few system calls on a background thread at low priority. It does not touch the
  game's frames.

## Where the code is

| Piece | File |
|---|---|
| The timer, the sampling, the file | `platform/ios/App/SessionLog.m`, `SessionLog.h` |
| Started in `main()` after the crash reporter | `platform/ios/App/main.m` |
| Added to the Share list | `platform/ios/App/LauncherModel.m` (`diagnosticFiles`) |

No file under `horizon/` is changed. `project.yml` picks up the new files by itself.

## What it does not do

- **No engine frame times.** The `main_` columns show the main thread only. Those live in the engine; the `--benchmark` scenarios and an in-game frame
  recorder are the rest of M6 and need engine hooks. This is the main gap before tuning (M15 step 2 in
  `IOS_IMPLEMENTATION_ROADMAP.md`).
- **No GPU memory by category**, which M6 also lists.
- **Not tested on a phone.** The line format has a test (a C copy of the logic, 4 cases), but the
  Objective-C itself is only compiled by the CI macOS runner.

## To check on the phone

1. Play ten minutes, then Diagnostics > Share the files. `session-log.csv` should have a line every
   5 seconds and the header with your phone's model.
2. `thermal` should move off `nominal` if you play long enough with the Mobile preset off.
3. Press the home button for a minute, come back: a run of `foreground` 0s, then 1.


## Lag investigation (2026-11-12)

Reported: "the app is so laggy". No measurement from the phone existed, so the first pass removed the main-thread
work that could be found by reading the app side, and added the `main_` columns so the next test has numbers.

| Change | Why |
|---|---|
| The launcher is released after Play (`EngineOverlay.dismiss` drops the root controller) | A hidden window still kept the whole SwiftUI tree, its glass layers and observers alive under the game |
| `LauncherState.refresh()` reads on a utility queue | It parsed the manifest, listed the folder, read up to 64 KB of each crash report and walked the game folder on the main thread at every tab change, page push and return to the app |
| The backdrop's block grid is drawn once into a bitmap | A `Canvas` of hundreds of rounded rectangles was redrawn for every tab and pushed page |
| The crash marker is written every 5 s on a utility queue | It was a 1 s `NSTimer` on the main run loop writing a file each time |

**What this does not fix.** If the game itself runs slowly (low frames with a quiet main thread), the cause is in the
engine's render settings or the GPU, and needs the numbers first. The Mobile preset (iMC Settings) lowers render
distance, cuts effects and caps the frame rate; try it and compare the `main_` columns and the heat.


## Launcher lag, second pass (2026-11-12)

The owner clarified that the lag is in the launcher, not the game. Found by reading the app, not yet measured on the
phone (the `main_` columns above are how to check):

| Change | Why |
|---|---|
| `launcher.txt` is read through an in-memory copy (`LauncherTheme.m`), checked against the file's date and size | Every setting question (compact lists, haptics, the backdrop mix, each Marketplace row) re-read and re-parsed the file |
| Writes to `launcher.txt` are coalesced and made on a utility queue (about 0.4 s later; flushed on leaving the app and before Play) | A drag of "Backdrop colour" or "Colour balance" rewrote the file (read, edit, atomic write) sixty times a second on the main thread |
| The backdrop is one bitmap (gradients, glows and grid), redrawn only when size, scheme, colours or mix change, at most about ten times a second during a drag | Four layers sat behind every glass card on every screen; glass samples what is behind it each frame it moves |
| The tab bar observes only the accent (`AccentLook`), not all of `Prefs` | A slider drag rebuilt every tab sixty times a second |
| `LongText` splits the log once per text | It split and joined up to 256 KB on every body pass, a keystroke in the log search included |
| Haptic generators are kept and prepared | A new generator for every tap meant a late first tap |

`LauncherModel.m` still writes `launcher.txt` itself for `openGame:` and `inProcessPlay:`; it flushes pending settings
first and tells the cache to reload afterwards.

## Launcher overhaul (2026-11-11 and 12)

The owner asked for the whole launcher to be remade: a red and blue palette on system Liquid Glass, a new app icon, a touch
editor inside the launcher, a bigger Account page, a Diagnostics page that is a real tool, and more settings.

| Done | Where |
|---|---|
| Blue and red palette, system-glass design system, backdrop with a blue and a red glow and a block grid; accent blue or red, colour balance, backdrop strength | `Palette.swift`, `Look.swift`, `Prefs.swift` |
| Every screen rewritten in SwiftUI: Play, Packs (Marketplace and project pages), Controls, Settings (Look, Game, Marketplace), Account, Download, Game files, File manager, Diagnostics, About; the UIKit screens and glass controls are gone | `platform/ios/App/Swift/` |
| New app icon (a glass block, blue and red, over navy and wine; light, dark and tinted) | `tools/make_app_icon.py`, `Assets.xcassets` |
| Touch editor in the launcher: full-screen landscape, drag, size, opacity, hide; reads and writes the game's own `horizon-touch-layout.txt` | `TouchEditor.swift`, `ControlsModel.swift` |
| Game settings in the launcher (touch, menus, calibration, Auto Performance) through the game's own `horizon-imc.txt` | `ControlsTab.swift` |
| Account page: the player's head (from Mojang's servers, optional), sign-in code card with timer, ownership, last checked, check again, sign out, switch account | `AccountPage.swift`, `SkinHead.swift` |
| Diagnostics check-up (about thirty checks the person runs, advice, a shareable report, tools) and Logs (crash reading, filters, memory chart) | `DiagnosticsEngine.swift`, `DiagnosticsPage.swift`, `LogsView.swift` |

Not yet seen on a phone. The first builds failed on missing bridging-header imports and optional strings; CI now repeats the
compiler's first errors as annotations (`ios-app.yml`, "Report compiler errors as annotations"), which is how they were read.
Another session worked in the same repository at the same time (lag passes, Developer options, in-process Play); the two
sets of commits were rebased onto each other without conflict except one duplicate fix.

## Launcher follow-ups (2026-11-13)

| Change | Why |
|---|---|
| The engine draws nothing and wakes every 50 ms while it waits for Play behind the launcher (`Loading::about_to_wait`, `Loading::draw`; `HORIZON_CHANGES.md`) | With Play without closing the app, the covered engine window rendered its title panorama every frame under `ControlFlow::Poll`: GPU and main-thread work for nothing, heat, and a launcher that competed with it |
| New app icon and mark: a dirt block with a Dynamic Island over it | The owner's idea; `tools/make_app_icon.py`, `BrandMark`. The island was removed the next day (the dirt block alone), and one icon per colour theme was added (see below) |
| Two free colours, nine presets, default blue with a little red; Lightweight visuals | `Palette.swift`, `Prefs.swift`, `Look.swift`, Settings > Look |
| The Account head loads: Mojang names its skins with an `http://textures.minecraft.net` address, which the first version refused (it required https); it now asks the same server over https, and the page says why when there is no head | `SkinHead.swift` |
| Marketplace pages; Modrinth Description with Expand | `MarketplaceTab.swift`, `MarketDetailPage.swift`, `MarkdownText.swift`, `ModrinthClient.m` (`bodyOfProject`) |
| File manager rows are flat tinted cards | Glass on a long list is the expensive case |
| "Checking the game files" no longer waits for the whole manifest to be parsed and the folder to be walked: the verdict is remembered per manifest size and date (`filesOK:`), the size of the files likewise (`resourcesKey:`), the Play tab paints the remembered answer at once, and the slow reads arrive after the first | `LauncherModel.m` `checkFiles:`, `LauncherState.refresh()` |

## One app icon per colour theme (2026-11-14)

The Dynamic Island came off the icon: the dirt block alone. Each of the nine colour themes has its own icon (the block lit in the
theme's two colours, light, dark and tinted), shipped as iOS alternate icons: `AppIcon` for Blue and red and `AppIcon-red-blue`,
`-ocean`, `-sunset`, `-forest`, `-violet`, `-ember`, `-mint`, `-slate`, listed in `project.yml`
(`ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`). `AppIconTheme.swift` changes the home screen icon when the theme changes,
after the colours have been still for 1.2 s, only if it would be a different icon, and only while the app is active.
Because iOS shows a system notice on every icon change, Settings > Look > Match the app icon can turn it off (it then goes back
to the default icon). The theme list exists in two places (`ThemePreset.all` in `Palette.swift`, `PRESETS` in the icon script):
`tools/make_app_icon.py --check` compares them and the shell-check workflow runs it. The app build now also fails if the built
app lacks an alternate icon in its Info.plist. Not tried on a phone: whether a re-signed install keeps working alternate icons is
the thing to check first.

### Icon follow-up (2026-11-14)

The app icon now uses the in-app mark's block (six cells to a face, same browns by the same formula in `make_app_icon.py` and
`BrandMark`) instead of the larger, finer 16-cell block. The background is the plain one: a navy-to-wine gradient with the theme's
first colour glowing in the top left corner and its second in the bottom right, nothing else. (A first attempt at "the old
background" restored the original icon's sky, stepped ground and horizon line, which was wrong and was removed the same day; the
faint grid of squares, which was added on the first overhaul and never asked for, is gone too.) Settings > Look has an App icon section: the match-the-theme switch and a grid of
the nine icons to pick by hand (`AppIconTheme.choose`, `IconPreview`), saved as `iconChoice:` in `launcher.txt`.

The pale rim along the block's top edges (drawn on purpose as a highlight, in both the icon and `BrandMark`) read as a glitch on
a phone screen and was removed from both; the faces now meet by shade alone.

The rim was then put back as a soft highlight instead: the first one was a crisp line at half opacity; the new one is blurred, about
0.3 opaque and lies just inside the top face's two front edges (`draw_dirt_block` in the icon script and `BrandMark` do the same, so
the icon and the mark still match).

## Roadmap brought up to date (2026-11-14)

`NEXT_STEPS.md` was rewritten (what is done, with where it was seen; a new work order: go through the build on the phone, finish Quit
Game back to the launcher, measure, preparing files on the phone, sign-in, the launcher pieces that do not exist, later items). The
roadmap's milestone table and dated notes (M5, M12 to M15, M19, M20, M22, M24), the decisions doc's milestone table and the README's
status table now say what the repository shows: the SwiftUI launcher and its remake, touch polish (Bedrock-style controls, Shift,
layouts), Diagnostics as a tool, Marketplace paging and descriptions, Play without closing the app (works behind a switch), the
idle-engine and memory changes, and CI checks. Wording rule kept: **phone** only where the owner has used it and reported back,
**CI** where it is compiled and tested but not yet seen. Still not done and said so: measurements, Quit Game back to the launcher,
preparing files on the phone, Worlds and Screenshots pages.

## 2026-11-15

- Checked the `horizon-update` branch against the old port: all 63 touched files and every line the port added were accounted for (re-ported into upstream's new structure, or no longer needed), the tests ran (`horizon-client-input` 404 passed), and one lost edit was found and restored (Auto Performance's cap on the server's chunk radius). The baseline file still named the old upstream, so the pristine upstream `2832168` was added as the baseline commit, the index (67 files), section R and the patches were rewritten, and the branch was merged into `main`.
- Built Quit Game back to the launcher (`App::Idle`, `HORIZON_CHANGES.md` P.4). CI compiled it (and the stack-budget check passed). Not run on a phone.
- Owner decisions: the test sign-in becomes the real sign-in; touch controls are polished; the launcher's main parts are done.

## 2026-12-06: the title menu says it is loading

A play tester reported the game freezing in the game menu. Reading the code: while the resources load, the loading screen already draws the title menu, but touch is only read by `Game`, so taps do nothing there, and the handoff then builds the world renderer and the game on the main thread. A live-looking, dead menu read as a frozen one. Fix (owner's choice, 2026-12-06): on iOS the loading screen dims the title menu and shows "Loading game files..." with a turning ring of dots at the bottom right (`game/ios_loading_veil.rs`, `HORIZON_CHANGES.md` section S). Not yet seen on a phone; the cause is from the code, not from the tester's log. Still open: touch on that menu while loading, and Quit Game during loading leaves the old loader thread running when the next Play starts a new one.

## 2026-12-06: the Guide button

The fork had no about page and nothing said where the phone settings are. Owner's request: a small button at the bottom left that shows where everything is and where to start (touch controls, the recommended preset and so on), with little code. Built as a **Guide** button on the title screen's first page that opens one text card (`game/touch_guide.rs`, about 150 lines with tests, three one-line hooks; `HORIZON_CHANGES.md` section T). The card names Mobile as the preset to try first (it is the first of the three), and does not read or write any setting. Compiled by CI only; not seen on a phone. Not done: an about/version/credits line, and a Guide in the pause menu.

## 2026-12-06: the launcher's touch editor looks and feels like the game's

Owner's idea: have the launcher's Edit touch controls open a stripped-down game so it is exactly the same, or, if that is hard, make the launcher's editor as close as possible. The first is not worth it: Play today relaunches the whole app, and the in-process path is behind an untested developer switch, so the editor would wait for the engine to start (tens of seconds, and it needs the prepared game files, which the launcher's editor does not); the game's editor also edits 18 slots against the launcher's 10. So the second: `TouchEditor.swift` now draws the buttons flat and translucent with the game's frame colours (white, yellow picked, red for an overlap or outside the safe area), the safe-area outline and stage tint, the crosshair and hotbar in GUI units, and a side panel like `panel2` (fold tab, Size and Fade sliders, Hide, Grid, Reset, Reset all, Cancel, Done). A dragged button snaps to the edges, the grid and other buttons and shows the guide lines, as in the game (`EditorMath`, a port of `touch_editor_tools.rs`). Written without a Swift compiler: only the full CI build compiles it. Not done: saved layouts (presets), the extra buttons, Cursor and Shift in the launcher's editor; the game's pixel font (the app cannot ship it, so a bold monospaced font stands in).

## 2026-12-06: icons, picker, Marketplace address, motion (launcher)

Owner's list: one colour for the launcher's icons instead of two; the Marketplace prints a 404; the icon picker in Settings looks different from the real app icons; more consistent, smoother motion. Done: (1) `IconTile.Tone.brand2` is no longer used for row icons (all `.brand`; errors use a new `.bad`, red); the two colour pickers keep brand/brand2 because their icons show the colour they change; the two hero circles (Diagnostics, Download) are one colour too. (2) The picker's picture was a SwiftUI redrawing of the icon (`IconPreview`), so it could never match; it now shows the icon itself as `IconPreview-<theme>.imageset` written by `tools/make_app_icon.py` (`--previews`, part of `--install`, checked by `--check`). (3) Marketplace: the app's own error text ("The registry answered 404.") means the index file itself is not at `https://horizon-rust.github.io/horizon-mods/index.json`. That address was answering 200 on 2026-11-24 (303 projects, per a Starling issue) and the registry's README still names it, but the registry has since had its "cutover" (native-v1 frozen, native mods become `.hmod` source packages, nothing about a new index address found). This sandbox cannot reach github.io, so the live state was not seen. The error now says which address and that it may have moved; the parser also accepts a native mod named `.hmod` (the cutover's name; before it, one such entry would have refused the whole index). (4) `Motion` and `PressStyle` in `Look.swift`: every card-like button now has a press feel, the icon ring and the Play card animate, the app's `withAnimation` calls share the constants. Compiled only by CI.

## 2026-12-07: controller support, game files verification

Owner's requests: (1) controller support with whatever it needs to play smoothly, settings included; (2) the launcher must catch a missing game file (a tester's game launched and froze at the title screen without saying why): verify the files once when first sensed, suggest verifying when a start ends in the pattern a missing file causes, and add a Diagnostics check. Done, written without a compiler for Swift, Objective-C or the iOS Rust (CI compiles them; the Rust module `ios_pad.rs` and the verification rules were run standalone, see below).

Controllers: the engine already had the whole pad system (rebinding, deadzones, look speed, menu focus, radial menu, glyphs, rumble, Controller Settings in Options) but read it through gilrs, which has no iOS backend, so nothing reached it. New: `ios_pad.rs` (shared state), four bridge exports, `ControllerBridge.m` (GCController, Core Haptics), `pad/hardware/ios_pad.rs` (read it like a gilrs pad), and the touch buttons step aside while a controller is in charge. The launcher's Controls tab has a Controller section. Not done: touchpad, gyro, lightbar, two controllers at once.

Verification: see docs/LAUNCHER.md. A catch while writing it: `main.m` leaves its own breadcrumbs ("main: ...") in the launcher too, so the start-trouble rule counts only the engine's loading steps (`set_ui`, `finish:`), or every launcher visit over twenty seconds would have counted. Also: the existing "Check" in Game files said the files "look good" by the engine's test, which is exactly what let the missing file through; it is now Verify. The GitHub token stopped working part way through this work (401 Bad credentials), so none of it is pushed until a new one is given.
