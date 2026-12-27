# Every change we made inside `horizon/`

Written 2026-11-09, brought up to date 2026-11-10 (after iMC Horizon v37, repo commit `b2fe366`).
**This is the file to open when the upstream Horizon moves and the iOS app has to
be rebuilt on top of the new version.** It lists every difference between the upstream snapshot and
what `horizon/` holds now, why each exists, and how to put it back.

## How this stays true

- **The baseline is commit `80172424`** (the pristine import of upstream Horizon `6e51d03`, 2026-12-10), recorded in
  `docs/HORIZON_BASELINE`. Everything below is `git diff <baseline> HEAD -- horizon`. Checked 2026-12-11, that diff is
  **76 files**. Section X lists where each change lives after the move to `6e51d03`; the paths in sections A to W and in the index F are
  the ones of upstream `2832168` (`game/` was one folder then), so read them through section X. (The first import was `fa80441`,
  upstream `77af961`; the second `6a824fc`, upstream `2832168`; see sections R and X for the moves. Sections S and T added the loading veil and the
  Guide button; section U added controller support.)
- **The patches are the exact diff** (generated, not hand-written). When this prose and a patch
  disagree, the patch is right. There are two copies of the same diff:
  - `docs/horizon-changes.patch`: paths start with `horizon/`, for applying inside *this* repo.
  - `docs/horizon-changes-upstream.patch`: the same diff with upstream's own paths (no `horizon/`
    prefix), for applying inside a **clone of upstream Horizon**: `git apply --3way
    /path/to/horizon-changes-upstream.patch`. This is the one to use when upstream moves. (The
    first form does not apply in an upstream clone: every path is wrong there.)

  Both are regenerated together by `tools/horizon_diff.sh --patch`, and `--check` fails if either is
  out of date.
- **`tools/horizon_diff.sh`** regenerates the file list, the stats and the patch, and with `--check`
  fails if this file does not mention a changed path. Run it after any edit under `horizon/`, and
  add the new entry here in the same commit.
- Only the **pristine upstream** is a valid baseline. If `80172424` is ever lost, take the upstream
  release the import was made from; its version is in `horizon/Cargo.toml`.

## Rule for the future

The standing rule is *never modify `horizon/`*, except minor touch fixes the owner approved on
2026-11-08. Much of what is listed here was made before that rule was written down (the iOS port
could not be built without it) and some of it (the iMC Settings page, Safe Mode, grey-out)
goes beyond a touch fix. They are listed here as the facts they are, not as approved. **Each entry
carries a risk, so you can decide what to keep when you rebase.**

Entries are grouped by what they are for, not by file. Every one of the 74 files appears once, in
the index at the end.

---

## A. Making Horizon build and run on Apple platforms (the port itself)

These are the changes without which the engine does not compile for iOS or opens no window. They are
small, mechanical and mostly `cfg` changes. **Keep all of them.**

### A1. "Apple" instead of "macOS" in platform checks
Upstream treats only `macos` as Metal. iOS is also Metal, so each check became `target_vendor =
"apple"`. (Commits `1b10194`, `5fb3725`, `7bc161f`.)

| File | Change |
|---|---|
| `crates/horizon-hdr/Cargo.toml` | `[target.'cfg(not(target_os = "macos"))'.dependencies]` becomes `cfg(not(target_vendor = "apple"))` (the Vulkan HDR crates do not build for iOS). |
| `crates/horizon-hdr/src/lib.rs` | Three `cfg(... target_os = "macos")` become `target_vendor = "apple"`: `open_vulkan_device`, the body of `set_metadata`, and its `let _ = (...)` fallback. |
| `crates/horizon-client-render/src/gfx.rs` | `open_backend`: the two `cfg`s that pick Vulkan/DX12 vs none. The three `NO_GPU_DRIVER` constants. **`backend_order`: `if os == "macos" \|\| os == "ios" \|\| wgpu_backend`** (`os` is a run-time string, so iOS must be named or no backend is tried). Two test lines for `"ios"`. |
| `crates/horizon-client-render/src/graphics.rs` | `GraphicsApi::choices()` and its test: `cfg!(target_os = "macos")` becomes `cfg!(target_vendor = "apple")`. |
| `crates/horizon-client-render/src/graphics_ui.rs` | `rows()`: the macOS-only removal of two graphics rows becomes `target_vendor = "apple"`. |
| `crates/horizon-client-render/src/logging.rs` | `data_dir()`: the macOS branch also serves iOS (`HOME` is the app container). |
| `crates/horizon-client-render/src/options_ui.rs` | One changed line: the `graphics-api` row is left out when `cfg!(target_vendor = "apple")` (was `target_os = "macos"`). |

**Re-apply:** `grep -rn 'target_os = "macos"' horizon/crates` on the new upstream; each hit that is
about Metal rather than macOS-only APIs gets the same change. New upstream code that mentions macOS
for Metal reasons will also need it.

### A2. Dependencies that cannot build for iOS
- `crates/horizon-client-input/Cargo.toml`: `arboard`'s `wayland-data-control` feature moved to a
  `[target.'cfg(all(unix, not(target_vendor = "apple"), not(target_os = "android")))'.dependencies]`
  table. Without it the Wayland crates are pulled in for iOS and fail. (`9a2f196`)
- **Dependency change.** `horizon/Cargo.lock` gained one `[[package]]` (`horizon-ios-bridge`), see A5.

### A3. Keyboard and memory counters that desktop APIs provide
- `crates/horizon-client-input/src/keybinds.rs` `learn_layout`: `KeyEventExtModifierSupplement` and
  `key_without_modifiers()` do not exist on iOS/Android, so those two lines are `cfg`-gated and the
  logical key stands in. (`476e6ec`)
- `crates/horizon-threads/src/process_memory.rs`: the Apple `resident_bytes` is rewritten on
  `task_info(TASK_VM_INFO)` and adds `footprint_bytes()` (what iOS charges the process) and
  `available_bytes()` (how much more it may use before being ended), with compile-time offset
  asserts for the C struct. **~139 lines.** This is what Safe Mode (section D) reads.
  (`476e6ec`, extended in `179931f`)

### A4. The window must fill the screen
`crates/horizon-client-input/src/window.rs` adds `creation_size(LogicalSize) -> Option<LogicalSize>`
(returns `None` on iOS) and a test. On iOS winit takes `inner_size` as the `UIWindow` frame from the
screen's corner, so a desktop-sized request hangs off the edges. Three call sites use it instead of
`.with_inner_size(...)`:
- `crates/horizon-client/src/game/runtime/loading_screen.rs` (`Loading::new`)
- `crates/horizon-client/src/game/window_handler.rs` (`resumed`)
- `crates/horizon-client/src/game/no_resources.rs` (the "no game files" window)

**Re-apply:** wherever upstream calls `Window::default_attributes()....with_inner_size(...)`.
(`05cda51`)

### A7. The game window is landscape only (iOS), 2026-11-10
`crates/horizon-client-input/src/window.rs`, in `with_horizon_icon` (which every window goes through),
adds under `#[cfg(target_os = "ios")]` a call to winit's `WindowAttributesExtIOS::with_valid_orientations`
with `ValidOrientations::Landscape`. Why: the launcher is portrait (M24), so the app's Info.plist now lists
portrait as well as the two landscapes, and winit's default for a window is "landscape and portrait", which
would let the game turn upright. **7 lines, iOS only, no dependency change** (winit's own `platform::ios`).
**Re-apply:** in whatever upstream function builds every window's attributes. **Risk:** low; desktop builds
do not compile it. (Owner approved editing `horizon/` on 2026-11-10.)

### A5. The bridge crate (the C entry point the iOS app calls)
- **New** `platform/ios-bridge/Cargo.toml` (19 lines) and `src/lib.rs` (116 lines after sections P and P.6; it started at 45): a `staticlib`
  exporting `horizon_ios_main`; it hands the shell's crash-reporter function to
  `gfx::BREADCRUMB` and calls `horizon_client::entry::main` (later sections add the hold, the frame window and Quit Game).
- `Cargo.toml` (workspace): `"platform/ios-bridge"` added to `members`.
- `Cargo.lock`: the `horizon-ios-bridge` package entry (depends on `horizon-client`, `horizon-mods`,
  `horizon-threads`).
- **Dependency change.** No external crate was added, only a workspace member. (`c72587e`)

**Re-apply:** copy the folder, add the member, let cargo regenerate the lock.

### A6. Flat draws need `INDIRECT_EXECUTION`
`crates/horizon-client-render/src/gfx/flat.rs`: `supported()` now calls a new `flags_allow()` that also
requires `DownlevelFlags::INDIRECT_EXECUTION` (the iOS Simulator's Metal device lacks it and wgpu
ends the game with a validation error). One test added. (`8e57af9`)

---

## B. Not overflowing iOS's 1 MB main-thread stack

Upstream builds a `Game` (hundreds of KB) by value and passes it up through several frames; on an iOS
main thread that overflowed three times. These changes only **move values to the heap and stop
inlining**, with no change in behaviour. Full story: `docs/IOS_CRASH_STACK.md`. **Keep all of them;
without them the app crashes at the title screen.** (`2be345f`, `a7a563d`, `5148c6e`, `ccecac4`,
`fb4270e`)

| File | Change |
|---|---|
| `game.rs` | `Game::new` now calls a new `#[inline(never)] fn new_boxed(...) -> Result<Box<Self>>` and returns `*boxed`; the struct literal became `Box::new(Game { ... })`. `run_with()`'s tail was split into `#[inline(never)] fn run_synchronous(...)`. `run_event_loop(*game)`. |
| `game/loading_window.rs` | `start_game` returns `Result<Option<Box<Game>>>` and calls `Game::new_boxed`. `build_renderer` is `#[inline(never)]`. |
| `game/loading_screen.rs` | `Loading::finish` is `#[inline(never)]`, returns `Option<Box<Split>>`, and is split into `finish` / `finish_game` / `finish_started`, with the new `start_boxed`, `boxed_split` and a `Handoff` struct. `set_ui` is `#[inline(never)]`. `Step::Ready(game)` takes the box directly. |
| `game/startup_menu.rs` | One `#[inline(never)]` on a `Loading` method that reaches `set_ui`. |
| `game/split/players.rs` | `boxed()` takes `Result<Option<Box<Game>>>` and no longer boxes again. |

Also in `loading_screen.rs` and `gfx.rs`: **breadcrumbs.** `gfx::BREADCRUMB` (a `OnceLock<fn(&str)>`)
and `gfx::breadcrumb(step)` are added to `gfx.rs`, and called at `set_ui` / `finish` stages so a
crash report from a phone says where it stopped. They do nothing unless the bridge sets them.

**Re-apply:** this is the hardest section, because it follows upstream's structure. Re-do it by
intent: measure the startup stack (CI fails a build over budget, `tools/` check), and box/split
until it passes. The patch will conflict wherever upstream reshaped `finish` or `start_game`.

---

## C. Touch (the finger as an input device)

### C1. New files (copy as they are)
| File | Lines | What it is |
|---|---|---|
| `crates/horizon-client-input/src/touch.rs` | 1164 | Pure finger state machine: stick, look, tap/hold attack, double-tap jump, hotbar slots, menu gestures (tap on lift, slide, scroll, long press), the surface mapping `to_surface`. 74-test crate with `imc_settings.rs`. |
| `crates/horizon-client/src/game/touch.rs` | 896 | The glue: winit `Touch` event to `touch.rs`, on-screen buttons (`PADS`), hit rectangles, drawing, pointer events fed to the normal mouse path, auto sprint, the per-press log. |
| `crates/horizon-client/src/game/lifecycle.rs` | 47 | `app_suspended` (save on going to the background) and `app_memory_warning`. |

### C2. Hooks into existing files
| File | Change |
|---|---|
| `crates/horizon-client-input/src/lib.rs` | `pub mod safe_mode;`, `pub mod imc_settings;`, `pub mod touch;` |
| `game.rs` | `mod safe_mode; mod touch; mod lifecycle;` and three `Game` fields (`touch`, `last_suspend_save`, `safe_mode`) with their initialisers in `new_boxed`. `self.draw_touch_controls(&mut batch)` in the HUD draw. At the top of `handle_window_event`: `if let WindowEvent::Touch(touch) = &event { self.touch_event(event_loop, touch); return; }` |
| `game/window_handler.rs` | `self.touch_frame(event_loop); self.safe_mode_frame();` per frame, and `ApplicationHandler::suspended` / `memory_warning` forwarding to `lifecycle.rs`. |
| `game/split.rs` | The same two `suspended` / `memory_warning` forwards on `Split`. |
| `game/loading_screen.rs` | `App::suspended` / `memory_warning` forwards. |
| `game/pad.rs` | `set_injected_left(stick)` added (the steering stick writes the virtual controller's left stick), and `pad_cancel_inputs` made `pub(super)`. Changed again in I2: touch now writes `Pads::touched`. |

**Known open problem (2026-11-09):** the on-screen buttons are hit a little left and up of where they
are drawn. The cause is **not found**. Measured: hit and drawn rectangles differ by 0 to 2 px only.
`touch.rs` logs `touch button: ...` for every press so the real offset can be read from
`latest.log`, and iMC Settings has *Button shift X/Y* to compensate. If a rebuild fixes it, delete
the shift and the log line.

---

## D. iMC Settings page (the iOS app's own settings, `horizon-imc.txt`)

> **Partly superseded by section O (2026-11-10).** The two new files and the `settings.rs`, `lib.rs` and `graphics_ui.rs` (`blocked`) hooks below are current. The `options_ui.rs` hooks that created `Page::Imc` and its button on Horizon Settings were removed; the page is now `Page::GraphicsImc` inside Video Settings (section O). Do not re-apply the old `Page::Imc` / `Act::Imc` hunks.

**This section goes beyond "minor touch fixes".** It adds a whole settings page inside the engine's
options screen, following the existing Horizon Settings / PvP page pattern. Risk: **high** (it edits
the large `options_ui.rs`, and every upstream change to that file can conflict).

### D1. New files
| File | Lines | What it is |
|---|---|---|
| `crates/horizon-client-input/src/imc_settings.rs` | 1049 | `Item` (22 settings; `Item::ALL`), `ImcSettings` (parse/serialize `horizon-imc.txt`, `cycle`, `reset`, `apply` into `Touch`), the heavy-setting `Cost` notices. Defaults equal what touch had before settings existed. |
| `crates/horizon-client-render/src/ios_unused.rs` | 267 | The classifier behind "Grey out unused settings": keyboard, mouse, window and desktop-only options, by stable name. |
| `crates/horizon-client-render/src/mobile_preset.rs` | 131 | The **Mobile preset** button's function: the engine's Performance preset plus battery mode, 60 FPS with vsync, no view bobbing, and no upscaling, HDR or frame generation. Only sets values; 6 tests. |

### D2. Hooks into existing files
| File | Change |
|---|---|
| `crates/horizon-client-render/src/lib.rs` | `pub mod ios_unused;`, `pub mod mobile_preset;` |
| `crates/horizon-client-render/src/settings.rs` | `pub imc: ImcSettings` on `Settings`, its default in three constructors, loaded from `horizon-imc.txt` beside `options.txt`, cloned, and saved (only when changed or the file exists). |
| `crates/horizon-client-render/src/graphics_ui.rs` | In `Item::blocked`: when `s.imc.grey_unused`, return the reason from `ios_unused::opt / graphics / extra`. |
| `crates/horizon-client-render/src/options_ui.rs` | **17 hunks: 16 pure insertions (4 of them in `mod tests`) and the one-line A1 change.** `Page::Imc` and its entry button; `Act::Imc(Item)`, `Act::ImcReset`; a perf-status field; the button builder for iMC items (36 lines); tooltips (`horizon_page_tooltip`, `tooltip_text`); the page's rows (95 lines: header, Buttons rows, Safe Mode block, heavy-setting notices); click handling; the grey-out check for `Opt`/`Act` buttons; and tests (every item has a button, a click cycles and saves). |
| `crates/horizon-client/assets/horizon/lang/en_us.json` | **53 added keys, none removed or changed:** 50 `horizon.imc.*` (one caption and one `.tooltip` per setting, plus headers, notices and costs) and 3 `horizon.pages.*` (`imc`, `imc.tooltip`, `open.imc`: the page's title, tooltip and entry button). The tests compare English text in the Rust source to this file, so they must match exactly. |

**Re-apply:** copy the two new files, then re-insert the `options_ui.rs` hunks by finding the same
anchors (`enum Page`, `enum Act`, `fn horizon_page_tooltip`, the page row builder, the click `match`).
`git diff -U3` of that file in the patch shows each anchor.

The settings, in page order: On-screen buttons, Look speed, Stick size, Steering area, Hold to mine,
Double tap to jump, Grey out unused settings, **Menu touch**, **Button shift X, Y**, Auto sprint,
Touch shift X, Y, Screen margin, then the Safe Mode block. `docs/IMC_SETTINGS.md` has the
values.

---

## E. Safe Mode (memory governor)

Polls the process's memory every 5 s and caps render distance, far terrain and resolution when the
system is short, without changing the player's saved settings. Risk: **medium** (it touches the
render-distance paths).

### E1. New files
| File | Lines |
|---|---|
| `crates/horizon-client-input/src/safe_mode.rs` | 510 (the pure policy, 55 tests) |
| `crates/horizon-client/src/game/safe_mode.rs` | 106 (the watcher: `safe_mode_frame`, `capped_render_distance`, `capped_resolution_scale`, `safe_mode_status`) |

### E2. Hooks (each replaces one read of a setting with its capped value)
| File | Change |
|---|---|
| `game.rs` | `server.set_distances(...)` now takes `capped_render_distance()` and a simulation distance held to it while capped. |
| `game/render_settings.rs` | `streaming.radius` uses the capped distance, and the LOD distance uses `safe_mode::capped(...)`. |
| `game/remote.rs` | Three `streaming.radius = self.settings.render_distance` become `self.capped_render_distance()`. |
| `game/dedicated.rs` | One read becomes `capped_render_distance()`. |
| `game/options.rs` | `self.ui.options.perf_status = self.safe_mode_status();` and the resolution scale uses `capped_resolution_scale()`. |

**Re-apply:** `grep -n "settings.render_distance" horizon/crates/horizon-client/src/game/*.rs` and
swap each read that sizes streaming for `capped_render_distance()`.

---

## I. Touch controls editor, Back button, controller hints (2026-11-09)

> **Partly superseded by section O.** `Act::TouchEditor` and its handler were removed from `options_ui.rs`; the editor is opened from the iMC page in Video Settings, and leaving it returns there (`Page::GraphicsImc`). The new files and the other hooks are current.

Three things that were wrong on the phone, fixed together because they share files.

### I1. New files (copy as they are)
| File | Lines | What it is |
|---|---|---|
| `crates/horizon-client-input/src/touch_layout.rs` | 728 | Pure: where each on-screen button sits (`Slot`: move, scale, opacity, shown), saved as the **difference from the built-in layout** in `horizon-touch-layout.txt` (an unedited layout writes nothing and places every button bit-for-bit as before). Also `back` (the Back button's rectangle and what a tap does) and `editor` (the panel's rectangles and the size/opacity steps). 27 tests. |
| `crates/horizon-client/src/game/interface/touch_editor.rs` | 475 | The editor screen: the real buttons drawn on a dimmed stage, drag to move, a panel on the right (size, fade, hide, reset, Cancel, Done). Cancel puts back the arrangement it opened with. |

### I2. Hooks into existing files
| File | Change |
|---|---|
| `horizon-client-input/src/lib.rs` | `pub mod touch_layout;` |
| `horizon-client-render/src/settings.rs` | `touch_layout: ControlLayout` on `Settings`: default in two constructors, cloned in `with_option`, loaded from `horizon-touch-layout.txt` (both `match` arms), saved only when changed or the file exists. |
| `horizon-client-render/src/options_ui.rs` | `Act::TouchEditor` and `Event::TouchEditor`; the *Edit touch controls* button on the iMC page (greyed outside a world: the editor needs the view); its tooltip; the two click handlers. Also `Act::MobilePreset` (the *Mobile preset* button beside it, working anywhere), its tooltip, two click handlers and one arm in the test that names every `Act`. |
| `assets/horizon/lang/en_us.json` | `horizon.imc.editor` and `horizon.imc.editor.tooltip`, `horizon.imc.mobile` and `horizon.imc.mobile.tooltip` (4 keys). |
| `game.rs` | `Screen::TouchEditor` (+ its name), `mod touch_editor;`, the `ime_hidden` and `touch_editor` fields, the draw arm, and the editor's three pointer hooks (drag, press, release) beside the HUD editor's. |
| `game/touch.rs` | **Back button** (`touch_back_*`): drawn over the inventory, creative, chat, command block, block editor, signs and books, which a phone cannot close by key. A finger that goes down on it is kept from the pointer and fires on lift; the first tap puts the phone's keyboard away, the next leaves like Escape. **Layout:** `pad_rect` places every button (hit test and drawing both use it), `faded` for opacity. Helpers exported for the editor. 5 tests. |
| `game/ime.rs` | `sync_ime` honours `ime_hidden`, so Back can put the keyboard away while the text box keeps its text. |
| `game/pad.rs` | **Controller hints.** Touch now writes its buttons and steering into `Pads::touched`, not `injected`. `state` still includes it (touch plays as before) but the "pad in use" check does not, so a finger no longer turns on the controller glyphs, the menus' controller focus, or the engine's own on-screen keyboard (which stacked on the phone's). `virtual_input` counts `touched` so input still reaches the game. |
| `game/agent.rs`, `game/control.rs`, `game/debug_options.rs`, `game/pad_menu.rs`, `game/play_keys.rs`, `game/screens.rs`, `game/options.rs`, `game/startup_menu.rs` | One arm each for the new `Screen::TouchEditor` / `Event::TouchEditor`, next to `HudEditor`'s: its name for the agent and control APIs, no blur, controller pointer screen, Escape cancels, pointer released, the options event opens it. |

**Re-apply:** copy the two new files, add `Screen::TouchEditor` and let the compiler list every
`match` that needs an arm (each is one line beside `HudEditor`), then re-do the `pad.rs`, `ime.rs`
and `touch.rs` hunks by their anchors.

---

## J. Touch calibration, Back on the title menus (2026-11-09)

> **Partly superseded by section O.** `Act::TouchCalibrate` and its handler were removed from `options_ui.rs`; the iMC page in Video Settings has the Calibrate touch button. The new files and the other hooks are current.

Two fixes for the phone: a touch that lands off the button, and title pages with no way back.

### J1. New files (copy as they are)
| File | Lines | What it is |
|---|---|---|
| `crates/horizon-client-input/src/touch_calibration.rs` | 260 | Pure: five target positions, a least-squares fit of shift and stretch (per axis) from the player's taps, `apply` to correct a point, and the file text (`horizon-imc-touch-calibration.txt`). An unfitted calibration is the identity and writes nothing. Refuses a run whose taps are too close together to tell shift from stretch. |
| `crates/horizon-client/src/game/touch_calibration.rs` | 155 | The screen: five crosses to tap one after another, the result kept, and a log line per tap (reported point against target) so the real cause of an offset can be read off a log. |

### J2. Hooks into existing files
| File | Change |
|---|---|
| `horizon-client-input/src/lib.rs` | `pub mod touch_calibration;` |
| `horizon-client-render/src/settings.rs` | `touch_calibration` on `Settings`: default in the constructors, cloned in `with_option`, loaded from the file beside `options.txt`, saved only when it is not the identity or the file exists. |
| `horizon-client-render/src/options_ui.rs` | `Act::TouchCalibrate` and `Event::TouchCalibrate`; the *Calibrate touch* button beside *Reset* on the iMC page; its tooltip; the two click handlers. |
| `assets/horizon/lang/en_us.json` | `horizon.imc.calibrate` and `horizon.imc.calibrate.tooltip`. |
| `game.rs` | `mod touch_calibration;` |
| `game/options.rs`, `game/startup_menu.rs` | One arm each for `Event::TouchCalibrate` (options opens the screen; the title menu ignores it, like the editor). |
| `game/touch.rs` | `Touch::calibrating` (+ `Calibrating`); while it is set a finger is a sample and nothing behind it hears of it; the correction is applied to every touch before it is read; `touch_safe_area` is `pub(super)`. **Back button:** `touch_back_visible` now also shows on the title screen for every page but the first, and for Options opened from the title. |

**Re-apply:** copy the two new files, add the `Act`/`Event` variants and let the compiler list each
`match` that needs an arm, then re-do the `settings.rs` and `touch.rs` hunks by their anchors.

---

## K. Extra on-screen buttons (2026-11-09)

> **Status 2026-11-10.** The owner decided to stop developing custom extra buttons, so no more work goes into this. The code stays and works: the *Extra buttons* button on the iMC page (section O) still opens this page, and the buttons are off until switched on. If you rebase and want less to carry, K is the easiest whole section to drop: remove `touch_extras.rs`, `Page::TouchButtons`, `Act::TouchExtra*`, the `PadKind` extras in `touch.rs` and `touch_editor.rs`, the six appended names in `touch_layout.rs` and the 17 language keys.

Chat, F3, F2, View and two keys the player picks, as buttons on the screen. Each presses a key of the
game by the name of the binding, so the player's own choice counts (Chat presses whatever `key.chat` is
bound to). All off until switched on.

### K1. New files (copy as they are)
| File | Lines | What it is |
|---|---|---|
| `crates/horizon-client-input/src/touch_extras.rs` | 378 | Pure: which extras are on, the two picked keys, the list of keys a click steps through (`CHOICES`, each checked against the game's own key table), the file text (`horizon-imc-buttons.txt`). A key name is accepted only if it is `key.keyboard.` plus lower case letters, digits, dots and underscores, because it ends up in a control line. 11 tests. |

### K2. Hooks into existing files
| File | Change |
|---|---|
| `horizon-client-input/src/lib.rs` | `pub mod touch_extras;` |
| `horizon-client-input/src/touch_layout.rs` | `COUNT` 10 to 16, `EXTRA_FIRST`, six names appended to `NAMES` (appended, so an older layout file reads the same). 2 tests. |
| `horizon-client-render/src/settings.rs` | `touch_extras` on `Settings`: default in the constructors, cloned in `with_option`, loaded from the file beside `options.txt`, saved only when changed or the file exists. |
| `horizon-client-render/src/options_ui.rs` | `Page::TouchButtons` (title, tooltip, rows), `Act::TouchExtra(Extra)` and `Act::TouchExtraKey(Extra)` with their two click handlers each, tooltips, the id used by the agent API, and the *Extra buttons* button on the iMC page. |
| `horizon-client-render/src/ios_unused.rs` | `TouchButtons` in the "page is used" arm. |
| `assets/horizon/lang/en_us.json` | 17 keys: `horizon.imc.extra_buttons`, `horizon.pages.touch_buttons(.tooltip)`, `horizon.imc.header.extra_buttons`, and a caption and tooltip for each button and the key setting. |
| `game/touch.rs` | The pad list is now `pad_kinds()`: the nine fixed pads, then the extras that are on (`PadKind`). Hit test, drawing and the nearest-button log use it; the hotbar slots follow the pads' count. An extra presses its key once with `touch_extra_key` (the control line `key <name> tap`, through `replay_line`); `held_button` is `None` for an extra so nothing is left held. Extras stand in a column down the left edge under Pause. 4 tests. |
| `game/touch_editor.rs` | Works on `PadKind` instead of a pad index, so the extras can be moved, resized and hidden like the others. |

**Re-apply:** copy `touch_extras.rs`, grow the layout, add the `Page`/`Act` variants and let the
compiler list each `match` (one in `ios_unused.rs`), then re-do the `touch.rs` and `touch_editor.rs`
hunks: every place that counted `PADS` now asks `pad_kinds()`.

---

## L. Touch editor overhaul (2026-11-09)

The touch controls editor now has sliders for size and fade, snapping with guide lines, a panel that
folds to a tab, named layouts, and red frames on buttons that overlap or leave the safe area.

### L1. New file (copy as it is)
| File | Lines | What it is |
|---|---|---|
| `crates/horizon-client-input/src/touch_editor_tools.rs` | 782 | `snap` (screen edges and middle, a grid, other buttons' edges; guide lines returned; never off screen), `problems` (overlaps and the safe area; hidden buttons ignored), `Presets` (Default, Left-handed, Compact built in, up to 6 saved, a `[name]` file format, `horizon-touch-presets.txt`), `panel2` (the panel's places folded and open, fitting an iPhone 12 in landscape at 422 x 195 units, and the slider maths in 5 % steps). 31 tests. |

### L2. Hooks into existing files
| File | Change |
|---|---|
| `horizon-client-input/src/lib.rs` | `pub mod touch_editor_tools;` |
| `horizon-client-render/src/settings.rs` | `touch_presets` on `Settings`, loaded from and saved to `horizon-touch-presets.txt` beside the layout file (default in the constructors, cloned in `with_option`, written only when something is saved or the file exists). |
| `game/touch.rs` | `SAFE_SIDE`, `SAFE_TOP` and `SAFE_BOTTOM` are `pub(super)` so the editor draws and checks the same safe area. |
| `game/touch_editor.rs` | Rewritten around `panel2`: state gains `panel_open`, `snap_grid`, `slider`, `preset`, `guides`; a slider follows the finger while it is held; a dragged button is snapped (`tools::snap`) against the other shown buttons; every frame the buttons are checked (`tools::problems`) and a flagged one is framed red; the safe area is outlined. The four entry points in `game.rs` keep their names. The old `touch_layout::editor` module is no longer used by a screen and is left in place. |

**Re-apply:** copy `touch_editor_tools.rs`, add the module line and the `touch_presets` field, make the
three safe constants `pub(super)`, then replace `touch_editor.rs`.

---

## M. Touch attack and use, Enter in chat (2026-11-09)

Two bugs found on the phone, both fixed with the smallest change that reaches them.

**M1. A finger on Attack or Use did nothing.** The engine reads the two triggers from their analog
value (`PadState::triggers`) and drops a trigger whose analog value is below the threshold, whatever
its button bit says. Touch only set the bit, so `key.attack` (right trigger) and `key.use` (left
trigger) never fired: tap to hit, hold to break and the Use button all failed, while Jump (a plain
button) worked. A test reproduced it (`Edges::update` returned no edge for a touch-held trigger).

| File | Change |
|---|---|
| `horizon-client-input/src/gamepad.rs` | `PadState::set_pressed(button, down)`: `set`, and a trigger is also pulled to 1.0 or released to 0.0. A `touch_triggers` test module (5 tests: both triggers press, release, an ordinary button unchanged, any threshold from 0.1 to 1.0). |
| `game/pad.rs` | `inject_button` calls `set_pressed` instead of `set` (touch's only way in). |

**M2. Enter did not send a chat message.** A hardware keyboard on iOS can deliver a key with no
physical code, and the chat screen drops such a key before it sees it. Not yet confirmed on a phone:
the log line below says what actually arrives.

| File | Change |
|---|---|
| `game/key_codes.rs` | `follow_named_keymap` also recovers Enter, Backspace, Tab, Delete, the arrows, Home, End, Page Up and Page Down from the logical key, **only** when the physical key is missing (a known key, such as the numpad Enter, is never overridden). **Return from the iOS keyboard** is also recovered: winit's iOS backend sends every typed key as `Key::Character` text with no physical key, so Return arrives as `"\n"` and never as `Named(Enter)`; the first fix handled only `Named(Enter)` and so did nothing on a phone. A `"\n"` or `"\r"` with no physical key now becomes `Enter`. 5 tests. |
| `game.rs` | In the chat arm, a key event with no physical code is logged (`chat key with no physical code: logical ..., text ...`) and its text is typed by `chat_unplaced_key`. |
| `game/chat.rs` | `chat_unplaced_key(text)`: types the text into the chat box. |

**Re-apply:** add `set_pressed` and its tests, change the one line in `inject_button`, add the
named keys and `unidentified` helper to `follow_named_keymap`, add the `else if` arm in the chat
branch and the `chat_unplaced_key` method.

---

## N. Cursor mode (2026-11-10)

A trackpad-style pointer for menus: the finger moves a drawn cursor by its travel instead of being
the pointer. A tap clicks where the cursor is, holding still is a right click, tap then drag holds
the left button, two fingers scroll. A Cursor/Touch button under Back switches it, and iMC
Settings > Cursor has "Cursor in inventory" (off by default) and "Cursor speed". Written and
unit tested for the pure part; the game glue is checked by the CI build only.

| File | Change |
|---|---|
| `crates/horizon-client-input/src/touch_cursor.rs` | **New**, pure state machine, the switch button's place, `source_for` (the switch wins; the setting only helps in an inventory). 28 tests. |
| `crates/horizon-client-input/src/lib.rs` | `pub mod touch_cursor;` |
| `crates/horizon-client-input/src/imc_settings.rs` | Two `Item`s (`CursorInventory`, `CursorSpeed`, keys `cursorInventory`, `cursorSpeed`), their fields, parse, serialize, `value`, `cycle`, `cursor_speed_scale`. 3 tests. `Item::ALL` is 22. |
| `crates/horizon-client-render/src/options_ui.rs` | A "Cursor" header and one row of the two settings on the iMC page. |
| `crates/horizon-client/assets/horizon/lang/en_us.json` | Header, captions and tooltips for the two settings. |
| `crates/horizon-client/src/game/touch_cursor.rs` | **New**, the glue: state, the switch finger, `cursor_event` (feeds the same `touch_apply` as plain touch), per-frame hold, drawing of the button and the crosshair. |
| `crates/horizon-client/src/game.rs` | `mod touch_cursor;`, the `cursor_mode` field and its default. |
| `crates/horizon-client/src/game/touch.rs` | Calls into the cursor from `touch_event` (after Back), `touch_frame`, `touch_release_all`; `draw_touch_controls` split so the cursor draws last (`draw_touch_pads`); `TouchState::pointer` and `touch_apply` are `pub(super)`. |

**Re-apply:** copy the two new files, then re-do the small hooks by their anchors.

## O. iMC Settings moved into Video Settings (2026-11-10)

The standalone iMC Settings list page (Options > Horizon Settings > iMC Settings) is gone. The same
settings are now a page of the Video Settings screen, after HDR, with the pages that hold Shaders and
Performance: searchable, a cost dot and a description for each row, a group header per block. Written
and unit tested in the render and input crates; the game crate edits are checked by the CI build only.

| File | Change |
|---|---|
| `crates/horizon-client-render/src/graphics_ui.rs` | `Page::Imc` (last; `Page::ALL` is 7), `Item::Imc(imc_settings::Item)` and `Item::ImcDo(ImcDo)` with every `match` on `Item` covered, `ImcDo` (Mobile preset, Edit touch controls, Calibrate touch, Extra buttons, Reset), `Action::Imc(ImcDo)`, the page's rows in five groups (Touch controls, Screen, Cursor, Safe Mode, Presets), and `blocked` greying an Safe Mode choice while it is off. Tests that meant "the last page" now name `Page::Imc`. |
| `crates/horizon-client-render/src/options_ui.rs` | Removed: `Page::Imc`, its row builder, its button on Horizon Settings, its title and tooltip, `Act::Imc`, `Act::ImcReset`, `Act::TouchEditor`, `Act::TouchCalibrate`, `Act::MobilePreset`, their tooltips and four click handlers. Added: `Page::GraphicsImc` (the Video screen opened on its iMC page), its arms beside `GraphicsHdr`, and the `Action::Imc` handler in `graphics_events` (the four old actions, plus `Extra buttons` pushing `Page::TouchButtons`). The old page test became "every item is a row of the iMC page, and Horizon Settings has no button for it". |
| `crates/horizon-client-render/src/ios_unused.rs` | `GraphicsImc` in the "page is used" arm (replaces `Imc`). |
| `crates/horizon-client/assets/horizon/lang/en_us.json` | Ten keys: the page name and its about line, the group headers that had no key, one blocked reason, and the tooltips of Extra buttons and Reset. |
| `crates/horizon-client/src/game/interface/touch_editor.rs` | Leaving the editor reopens `Page::GraphicsImc` (was `Page::Imc`). |
| `crates/horizon-client/src/game/runtime/control.rs` | The control socket's options page name `graphics-imc`. |

Sections D, I, J and K name `Page::Imc`, `Act::Imc` and the old buttons; they are replaced by this
section. **Re-apply:** the `graphics_ui.rs` additions are self-contained; let the compiler list each
`match` on `Item` and `Page`.

## P. Play without closing the app: the hold (2026-11-11, M24 stage 3, step 1)

The engine can now be started with the app and told to wait for Play before it reads any game file.
**Off unless the iOS shell arms it** (`launcher.txt` `inProcessPlay`, which the shell now defaults to true; the engine itself still does nothing unless armed): every other
build and run, including desktop, behaves exactly as before. This is step 1 of `IN_PROCESS_PLAY_DESIGN.md`
(start, wait, load on Play). **Not in this step:** returning from the game to the launcher (`App::Idle`,
Quit Game). Written and unit tested in the input crate (4 tests); the other edits are type checked on Linux
(`cargo check -p horizon-client --no-default-features`) and compiled for iOS by CI only.

| File | Change |
|---|---|
| `horizon/crates/horizon-client-input/src/ios_hold.rs` | **New, 252 lines with tests.** A process-wide state (`Disarmed`, `Waiting`, `Released`, `Cancelled`) behind a mutex and condvar: `arm`, `armed`, `play`, `cancel`, `state`, `wait_for_play`. No unsafe code, no dependency. |
| `horizon/crates/horizon-client-input/src/lib.rs` | `pub mod ios_hold;` |
| `horizon/crates/horizon-client/src/client_lib.rs` | `pub use horizon_client_input::ios_hold;` so the bridge reaches it as `horizon_client::ios_hold` and `Cargo.toml` and `Cargo.lock` do not change. |
| `horizon/crates/horizon-client/src/game/interface/startup_menu.rs` | `spawn_loader`: the loader thread first calls `ios_hold::wait_for_play()`. Unarmed it returns at once. If the hold is cancelled it sends `Done(Err)` and ends. |
| `horizon/crates/horizon-client/src/game.rs` | `run_with`: the "prepared files are missing" early return is skipped while the hold is armed (the window must exist first; the launcher only lets Play through with usable files, and the loader fails with its own message otherwise). `Options::read`: the `--session-file` read is skipped while armed. New `Options::apply_late_session`, the same read run after Play. |
| `horizon/crates/horizon-client/src/game/runtime/loading_screen.rs` | `Loading::finish` calls `options.apply_late_session()` first (a no-op unless the hold was armed). Why: the engine refuses a session file older than two minutes and the launcher writes it at Play, not at app start. |
| `horizon/platform/ios-bridge/src/lib.rs` | Four exported C functions: `horizon_ios_arm_hold`, `horizon_ios_play`, `horizon_ios_cancel_hold`, `horizon_ios_hold_state`. |

**Re-apply:** copy `ios_hold.rs`, add the two one-line exports, and put the three small hooks where the loader
is spawned, where the missing-files check and the session read are in `run_with` / `Options::read`, and at the
top of `Loading::finish`. **Risk:** low with the hold unarmed (each hook is one `armed()` or `wait_for_play()`
call that returns at once). Armed, the unknown is the phone: whether winit's window is presented behind the
launcher and what the orientation change does.

### P.2 Quit Game request (2026-11-11, step 2a, groundwork only)

Nothing calls it yet, so no behaviour changes. `ios_hold.rs` gains `allow_quit_to_launcher`, `request_quit`,
`take_quit_request` and `rearm_after_quit` (2 more unit tests, 6 in all). The two Quit Game sites call
`ios_hold::request_quit()` first: it answers `true` only when the hold is armed **and** the shell called
`allow_quit_to_launcher` (nobody does), so the process still ends exactly as before. What is NOT written:
the `App::Idle` state that drops the game and shows the launcher, and the bridge export that allows it.

| File | Change |
|---|---|
| `horizon/crates/horizon-client-input/src/ios_hold.rs` | The four functions above and two tests. |
| `horizon/crates/horizon-client/src/game/interface/startup_menu.rs` | `menu_action`: `Action::Quit if ios_hold::request_quit() => {}` before the old arm. |
| `horizon/crates/horizon-client/src/game/world/world_session.rs` | `title_action`: the same guard before `Action::Quit => event_loop.exit()`. |

### P.3 Orientation while the app waits for Play (2026-11-11, fix for the start-up swap)

Phone test of v43: the app still started in landscape and turned to portrait, and the engine's boot screen showed
for a split second. The engine created its window landscape-only (A7), so an app that waits for Play started in
landscape. Now, while the hold is armed and Play has not been pressed, the window is created **portrait**, like the
launcher over it; the first turn after Play switches it to landscape, once (`WindowExtIOS::set_valid_orientations`).
Unarmed (every other build and run) both calls answer "no" and the window is landscape-only as before.

| File | Change |
|---|---|
| `horizon/crates/horizon-client-input/src/ios_hold.rs` | `window_starts_portrait()` and `take_landscape_switch()` (one unit test, 7 in all). |
| `horizon/crates/horizon-client-input/src/window.rs` | `with_horizon_icon`: iOS window orientation is Portrait while `window_starts_portrait()`, else Landscape as before. |
| `horizon/crates/horizon-client/src/game/runtime/loading_screen.rs` | `Loading::about_to_wait`: iOS only, `take_landscape_switch()` then `set_valid_orientations(Landscape)`. |
| `horizon/crates/horizon-client/src/game/runtime/loading_screen.rs` | `Loading::about_to_wait` and `Loading::draw`: while `ios_hold::state()` is `Waiting` (Play without closing the app, waiting behind the launcher), nothing is drawn and the loop sleeps in 50 ms steps (`ControlFlow::WaitUntil`) instead of rendering the title panorama every frame under `ControlFlow::Poll`. Why: the covered engine window used the GPU and the main thread at full speed and made the launcher lag. A no-op unless the hold was armed. |

**Risk:** low unarmed. Armed, untested on the phone: whether the system now starts in portrait, and the switch to
landscape on Play. Only `horizon-client-input` was type-checked for aarch64-apple-ios locally; `horizon-client`
needs Apple's C toolchain (`ring`), so only CI compiles that hook.

### P.4 Quit Game back to the launcher: `App::Idle` (2026-11-15, step 2b, M24 stage 3)

With Play without closing the app on, Quit Game no longer ends the process. The shell allows it (`horizon_ios_allow_quit`, called next to
`horizon_ios_arm_hold`); the two Quit Game sites already asked `ios_hold::request_quit()` (P.2) and now something answers it:
`App::about_to_wait` takes the request (`take_quit_request`, from the title screen or from the startup menu while loading), runs the game's clean
stop (`exiting`: pads closed, world saved, reports), drops the game and its window by becoming **`App::Idle`**, re-arms the hold
(`ios_hold::enter_idle`) and tells the shell (`horizon_ios_engine_idle`, implemented in `platform/ios/App/EngineOverlay.m`), which shows a new
launcher. While Idle the loop wakes every 50 ms and draws nothing. The next Play (hold state Released) builds a new `Loading` from the first
start's options (`Relaunch`, kept on the main thread only when the hold is armed) and creates a new window; from there it is a first start.
Every other exit (a failed load, a window close, a signal) still ends the process. Unarmed, or armed without the shell's `allow_quit`, no new code
runs and Quit Game ends the process as before.

**One more edit, for memory.** `finish_game` leaked each game's loaded `Resources` (`Box::leak`) so the game could borrow them for the life of the
process; under repeated Play and Quit that would keep one copy per cycle. When the hold is armed the first copy is kept in a static
(`OnceLock`) and later Plays use it, dropping the copy they just loaded. This assumes the prepared game files do not change inside one run of the
app (the packs are loaded separately); after importing or deleting game files, close the app fully. Unarmed, the leak is as before.

**Status (README, 2026-12-07).** Play without closing the app is built, tested and on by default (v3.0). Whether dropping the game gives the memory back was the five-cycle test described in `IN_PROCESS_PLAY_DESIGN.md`.

| File | Change |
|---|---|
| `horizon/crates/horizon-client-input/src/ios_hold.rs` | `set_idle_notifier`, `enter_idle` (re-arms the hold and tells the shell once) and one test (8 in all). |
| `horizon/crates/horizon-client/src/game/runtime/loading_screen.rs` | `App::Idle`, `Relaunch` (thread-local), `go_idle` and `play_again` (each in its own frame), the quit and Play steps in `App::about_to_wait`, and the shared `Resources` in `finish_game`. |
| `horizon/crates/horizon-client/src/game/runtime/resource_loader.rs` | `loading_app` is `pub(super)`; `run_loading` keeps the `Relaunch` when armed and handles `App::Idle`. |
| `horizon/crates/horizon-client/src/game.rs` | Imports `loading_app`. |
| `horizon/platform/ios-bridge/src/lib.rs` | `horizon_ios_allow_quit`; registers the idle notifier that calls the shell's `horizon_ios_engine_idle`. |

### P.5 The iMC settings split: graphics side in Video Settings, touch side in Controls (2026-11-17)

The one iMC page of Video Settings is now two screens by what the settings do (`IMC_SETTINGS.md` lists which setting is where). **Video Settings > iMC**
(`graphics_ui::Page::Imc`) keeps Safe Mode, *Grey out unused settings* (group Interface) and the *Phone preset* and *Reset iMC settings*
presses. **Options > Controls > Touch Controls...** (new `options_ui::Page::ControlsTouch`, a button after *Controller Settings...* on the Controls page)
holds the touch controls, touch alignment (menu tolerance, safe margin, shifts, *Calibrate touch*) and the cursor, with the *Edit touch controls* and
*Extra buttons* presses.

How, so it can be re-applied: the touch rows are a new `graphics_ui::Page::Touch` in `rows()`, **not** in `Page::ALL` (so it is no tab of Video
Settings). The graphics settings screen is one `Shell<GraphicsScreen>`; `GraphicsScreen::touch_view` says how it was opened, and `sheets()` returns only
the Touch page when it is set and every page but that one when it is not, so neither side's search finds the other's rows (the flag is in `stamp()`, so
the rows are built again when it changes). `OptionsUi::show` sets the flag each time it opens a page that `graphics_page` maps (`ControlsTouch`
maps to `Page::Touch`); `video_open` leaves `ControlsTouch` out, as it is not a video screen. The touch editor now returns to `ControlsTouch` on Done
(`game/touch_editor.rs`). The agent's page names gain `controls-touch` (`game/control.rs`), `ios_unused::page` lists the page as used, and the page
button has a tooltip (`options_ui_pages.rs`) and language keys (`horizon.pages.open.touch`, `horizon.pages.touch.tooltip`). Nothing about the settings
themselves, their file (`horizon-imc.txt`) or the launcher's Controls tab (`ImcSchema`) changed.

### P.6 Frame counters for the session log (2026-11-17, M25 phase 0)

`horizon-client-input/src/frame_probe.rs` (new): five process-wide atomic counters (frames, sum of durations, longest, frames over 16.7 ms, over 33.4 ms),
added to once per rendered frame by one line in `game.rs` (next to `debug_charts.frame_times.log`, with the frame's `elapsed`), and read and cleared by
`take()`. The bridge exports `horizon_ios_take_frame_window(out: *mut u64)` (five `u64`), which the app's session log calls every 5 seconds
(`platform/ios/App/SessionLog.m`); `client_lib.rs` re-exports the module as `horizon_client::frame_probe` so the bridge needs no new dependency. It only
counts: nothing in the game reads it, and nobody calls `take()` outside the iOS app.

| File | Change |
|---|---|
| `horizon/crates/horizon-client-input/src/frame_probe.rs` | New (P.6), with three tests. |
| `horizon/crates/horizon-client-input/src/lib.rs` | `pub mod frame_probe;`. |
| `horizon/crates/horizon-client/src/client_lib.rs` | Re-exports `frame_probe`. |
| `horizon/crates/horizon-client/src/game.rs` | One line: `frame_probe::record(elapsed)`. |
| `horizon/platform/ios-bridge/src/lib.rs` | `horizon_ios_take_frame_window`. |
| `horizon/crates/horizon-client-render/src/graphics_ui.rs` | `Page::Touch`, the split rows, `GraphicsScreen::touch_view`, the filter in `sheets()`. |
| `horizon/crates/horizon-client-render/src/graphics_ui_hdr_tests.rs` | The test's `GraphicsScreen` literal gains `touch_view: false`. |
| `horizon/crates/horizon-client-render/src/options_ui.rs` | `Page::ControlsTouch`, its `graphics_page` mapping and title, the flag set in `show`, `video_open`, and the Controls page's button. |
| `horizon/crates/horizon-client-render/src/options_ui_pages.rs` | The page button's tooltip. |
| `horizon/crates/horizon-client-render/src/ios_unused.rs` | `ControlsTouch` is a used page. |
| `horizon/crates/horizon-client/src/game/runtime/control.rs` | The agent page name `controls-touch`. |
| `horizon/crates/horizon-client/src/game/interface/touch_editor.rs` | Done returns to `ControlsTouch`. |
| `horizon/crates/horizon-client/assets/horizon/lang/en_us.json` | `horizon.pages.open.touch`, `horizon.pages.touch.tooltip`. |

### P.7 No renderer while waiting for Play (2026-12-27)

Report: just after the app opens, the launcher sometimes ignores taps for a long time. `Loading::resumed` built the loading
screen's renderer (`pollster::block_on(Renderer::new)`: device and pipelines) on the main thread when the app became active,
with the launcher already on screen, although P draws nothing until Play. Now, while the hold is `Waiting`, `resumed` only
creates the window; `about_to_wait` builds the renderer (`boot_renderer`, the old second half of `resumed`) on the first turn
after Play, and logs how long it took (`boot renderer built in N ms`). The cost moves from app start to Play, where the
launcher shows "Starting". Unarmed builds and runs, and a Play after Quit Game, build it in `resumed` as before. The cause is
read from the code; it was not timed on a phone.

| File | Change |
|---|---|
| `horizon/crates/horizon-client/src/game/runtime/loading_screen.rs` | `Loading::resumed` returns after the window while `Waiting`; new `Loading::boot_renderer`; `Loading::about_to_wait` calls it once released. |

## Q. Bedrock-style touch, steadier cursor, Shift, presets (2026-11-13)

All in files that already carry iMC changes; no new file, no dependency or `Cargo.lock` change. The
pure logic is covered by `cargo test -p horizon-client-input` (339 tests when this landed; the crate now has 407 `#[test]` functions, not re-run for this count) and the render crate's
tests; the `game/` glue is compiled by CI only.

| File | What changed |
|---|---|
| `horizon-client-input/src/touch_cursor.rs` | The cursor stopped picking up and splitting by accident: a right click needs a 0.70 s rest (was 0.45), the slop is 18 px (was 10), a tap-drag grab is off unless asked (`allow_tap_drag`) and needs 2.5 slops of travel, and a second tap within 0.12 s of a click is dropped (`min_click_gap`). New `shift` module: the Shift button's rectangle, under the Cursor button. |
| `horizon-client-input/src/touch.rs` | `WorldStyle` (Classic or Bedrock) and two actions, `Tap` and `Hold(bool)`. Classic is unchanged. Bedrock: a quick tap is `Tap` (the game picks hit or use), a rest is `Hold`. |
| `horizon-client-input/src/imc_settings.rs` | Three settings: World controls, Cursor hold to split, Cursor drag grab (stored as `worldControls`, `cursorHold`, `cursorDragGrab`; an older file reads the same). |
| `horizon-client-input/src/imc_settings.rs` (2026-11-14) | Two more settings, `airHold` (off by default) and `airHoldDelay` (0.6 to 1.3 s, 0.8 default), greyed out unless Bedrock controls (and for the delay, air hold) are on. `touch.rs` gets the pure `air_hold_due`; `game/touch.rs` no longer presses Use when a hold begins on empty air: with the setting off it does nothing (a quick tap still places), with it on it presses Use after the extra delay (`air_wait`, `touch_air_frame`). Holding on a block or mob to break is unchanged. |
| `horizon-client-input/src/touch_layout.rs` | `COUNT` 16 to 18: slots `cursor` and `shift` appended, so the player can move, size, fade and hide them. |
| `horizon-client-input/src/touch_editor_tools.rs` | Two more built-in layouts, **Bedrock** (Use hidden) and **Big thumbs**, with tests that they stay in range, on screen and apart. |
| `horizon-client-render/src/mobile_preset.rs`, `graphics_ui.rs`, `options_ui.rs` | The iMC "Mobile preset" row is now "Phone preset": it names what is on (Mobile, Battery saver, Smooth, or Custom once changed by hand) and each press steps to the next. Before, the press changed other pages and the row showed nothing. |
| `horizon-client/src/game/touch.rs` | `PadKind::Menu` (Cursor, Shift) so the editor can arrange them; `Tap` and `Hold` resolved from what the crosshair is on (`pick_entity_hit`, `pick_unfiltered`). |
| `horizon-client/src/game/touch_cursor.rs` | The Shift button: a finger on it holds the left Shift in `modifiers` until it lifts; the cursor's new settings reach the logic; both buttons follow the layout. |
| `horizon-client/src/game/interface/touch_editor.rs` | Edits the two menu buttons, checks overlaps per group, says what Save, Delete and a layout change did, and Cancel puts World controls back. |
| `assets/horizon/lang/en_us.json` | Keys for the three settings; the preset row's text. |

**Re-apply:** the `COUNT` constant and the two appended names in `touch_layout.rs`, the `PadKind::Menu`
variant (a new match arm in `slot`, `label`, `base`), and the `Tap` and `Hold` arms in `touch_apply`.

## F. Index: all 74 files

`A` = new file, `M` = modified. Section in brackets.

```
M horizon/Cargo.lock                                                     [A5]
M horizon/Cargo.toml                                                     [A5]
M horizon/crates/horizon-client-input/Cargo.toml                         [A2]
A horizon/crates/horizon-client-input/src/safe_mode.rs            [E1]
M horizon/crates/horizon-client-input/src/gamepad.rs                     [M]
A horizon/crates/horizon-client-input/src/ios_pad.rs                      [U]
A horizon/crates/horizon-client-input/src/imc_settings.rs                [D1, N]
A horizon/crates/horizon-client-input/src/frame_probe.rs                  [P]
A horizon/crates/horizon-client-input/src/ios_hold.rs                    [P]
M horizon/crates/horizon-client-input/src/keybinds.rs                    [A3]
M horizon/crates/horizon-client-input/src/lib.rs                         [C2, I2, J2, K2, L2, N, P]
A horizon/crates/horizon-client-input/src/touch.rs                       [C1]
A horizon/crates/horizon-client-input/src/touch_cursor.rs                [N]
A horizon/crates/horizon-client-input/src/touch_calibration.rs           [J1]
A horizon/crates/horizon-client-input/src/touch_editor_tools.rs          [L1]
A horizon/crates/horizon-client-input/src/touch_extras.rs                [K1]
A horizon/crates/horizon-client-input/src/touch_layout.rs                [I1, K2]
M horizon/crates/horizon-client-input/src/window.rs                      [A4, A7, P]
M horizon/crates/horizon-client-render/src/gfx.rs                        [A1, B]
M horizon/crates/horizon-client-render/src/gfx/flat.rs                   [A6]
M horizon/crates/horizon-client-render/src/gfx/surface_setup.rs           [A1]
M horizon/crates/horizon-client-render/src/graphics.rs                   [A1]
M horizon/crates/horizon-client-render/src/graphics_ui.rs                [A1, D2, O]
M horizon/crates/horizon-client-render/src/graphics_ui_hdr_tests.rs       [P]
A horizon/crates/horizon-client-render/src/ios_unused.rs                 [D1, K2, O]
M horizon/crates/horizon-client-render/src/lib.rs                        [D2]
A horizon/crates/horizon-client-render/src/mobile_preset.rs              [D1]
M horizon/crates/horizon-client-render/src/logging.rs                    [A1]
M horizon/crates/horizon-client-render/src/options_ui.rs                 [A1, D2, I2, J2, K2, N, O]
M horizon/crates/horizon-client-render/src/options_ui_pages.rs            [K]
M horizon/crates/horizon-client-render/src/settings.rs                   [D2, I2, J2, K2, L2]
M horizon/crates/horizon-client/assets/horizon/lang/en_us.json           [D2, I2, J2, K2, N, O]
M horizon/crates/horizon-client/src/client_lib.rs                       [P]
M horizon/crates/horizon-client/src/game.rs                              [B, C2, E2, I2, J2, L2, M, N, P, S, T]
M horizon/crates/horizon-client/src/game/agent.rs                        [I2]
A horizon/crates/horizon-client/src/game/safe_mode.rs             [E1]
M horizon/crates/horizon-client/src/game/chat.rs                         [M2]
M horizon/crates/horizon-client/src/game/runtime/control.rs                      [I2, O]
M horizon/crates/horizon-client/src/game/debug_options.rs                [I2]
M horizon/crates/horizon-client/src/game/dedicated.rs                    [E2]
M horizon/crates/horizon-client/src/game/launch_options.rs                [P]
M horizon/crates/horizon-client/src/game/ime.rs                          [I2]
M horizon/crates/horizon-client/src/game/key_codes.rs                    [M2]
A horizon/crates/horizon-client/src/game/lifecycle.rs                    [C1]
M horizon/crates/horizon-client/src/game/runtime/loading_screen.rs               [A4, B, C2, P]
M horizon/crates/horizon-client/src/game/loading_window.rs               [B]
M horizon/crates/horizon-client/src/game/no_resources.rs                 [A4]
M horizon/crates/horizon-client/src/game/options.rs                      [E2, I2, J2]
M horizon/crates/horizon-client/src/game/pad.rs                          [C2, I2, M]
M horizon/crates/horizon-client/src/game/pad/hardware.rs                 [U]
A horizon/crates/horizon-client/src/game/pad/hardware/ios_pad.rs        [U]
M horizon/crates/horizon-client/src/game/pad_menu.rs                     [I2]
M horizon/crates/horizon-client/src/game/play_keys.rs                    [I2]
A horizon/crates/horizon-client/src/game/ios_loading_veil.rs            [S]
M horizon/crates/horizon-client/src/game/remote.rs                       [E2]
M horizon/crates/horizon-client/src/game/render_settings.rs              [E2]
M horizon/crates/horizon-client/src/game/runtime/resource_loader.rs               [P]
M horizon/crates/horizon-client/src/game/screens.rs                      [I2]
M horizon/crates/horizon-client/src/game/split.rs                        [C2]
M horizon/crates/horizon-client/src/game/split/players.rs                [B]
M horizon/crates/horizon-client/src/game/interface/startup_menu.rs                 [B, I2, J2, P, S]
A horizon/crates/horizon-client/src/game/touch.rs                        [C1, C2, I2, J2, K2, L2, N, T, U]
A horizon/crates/horizon-client/src/game/touch_calibration.rs            [J1]
A horizon/crates/horizon-client/src/game/touch_cursor.rs                 [N]
A horizon/crates/horizon-client/src/game/touch_guide.rs                  [T]
A horizon/crates/horizon-client/src/game/interface/touch_editor.rs                 [I1, K2, L2, O]
M horizon/crates/horizon-client/src/game/window_handler.rs               [A4, C2]
M horizon/crates/horizon-client/src/game/world/world_session.rs                [P]
M horizon/crates/horizon-hdr/Cargo.toml                                  [A1]
M horizon/crates/horizon-hdr/src/lib.rs                                  [A1]
M horizon/crates/horizon-threads/src/process_memory.rs                   [A3]
M horizon/crates/horizon-threads/src/allocator_stats.rs                   [A3]
A horizon/platform/ios-bridge/Cargo.toml                                 [A5]
A horizon/platform/ios-bridge/src/lib.rs                                 [A5, P, U]
```

## R. Moving horizon/ to upstream `2832168` (2026-11-15)

`horizon/` was rebuilt on upstream `horizon-rust/horizon` `28321687063c25b5e0e2a9d5de96c5b2074343c7` (from `77af961`) and every change in A to Q
re-applied by hand, because the 3-way patch conflicted too much (section G). What the new upstream changed under our edits, and where each edit
went:

- **HDR is a mode now, not a flag** (`graphics::HdrMode`): the Mobile preset sets `HdrMode::Off` (`mobile_preset.rs`); the Apple `cfg` edits of
  `horizon-hdr` and `gfx/surface_setup.rs` (the Vulkan device open moved there from `gfx.rs`) keep HDR off on Apple (A1).
- **The options screens were rewritten**: the iMC page is registered through `options_ui.rs`/`options_ui_pages.rs` (the page tooltip for
  `Page::TouchButtons`, K) instead of the old row list; `graphics_ui.rs` keeps its iMC rows.
- **`Options` moved to `game/launch_options.rs`**, so the late session read (P) lives there (`apply_late_session`, and the `ios_hold::armed()` check at the
  session read).
- **The pause-screen list moved to `game/screens.rs`**, which already names `Screen::TouchEditor`, so `game/pointer_capture.rs` is no longer edited.
- **One edit was lost in the re-port and is restored**: the server's `SetChunkCacheRadius` arm in `game/remote.rs` takes the render distance through
  `capped_render_distance()` (Safe Mode's cap, E), like the three other streaming-radius sites.
- **`horizon-threads/src/allocator_stats.rs`**: `CStr::from_ptr(raw.cast())`, because the C character type differs per platform on newer Rust (A3).
- `game/resource_loader.rs` is new to the list (P.4); the engine moved `run_loading` there.

**The baseline.** The rebuild was committed as one commit on `horizon-update`, so the pristine upstream was added afterwards as its own commit (the
`HORIZON_BASELINE` id) and joined to the branch with a no-change merge; `tools/horizon_diff.sh` diffs against it. Checked: the baseline's tree is
upstream `2832168` byte for byte. At the time of the move, `git diff <baseline> HEAD -- horizon` was 69 files. Section F now lists 71, after sections S and T.

## S. The title menu says it is still loading (2026-12-06)

A play tester reported the game freezing in the game menu. Cause (read from the code, not yet seen in a tester's log): while the resources load, the
title menu is already drawn by the loading screen (`Loading`, `game/loading_screen.rs`), but a finger does nothing on it, because touch is only read by
`Game` (`touch_event`) and the loading screen's `menu_event` handles mouse and keyboard only; when loading ends, the main thread builds the world renderer
and the game (`Loading::finish`) and the panorama stops for that time. A live-looking, dead title screen reads as a frozen one.

| File | Change |
|---|---|
| `crates/horizon-client/src/game/ios_loading_veil.rs` | **New, 85 lines.** `draw` dims the whole screen (black, about 60 %) and draws "Loading game files..." with a turning ring of twelve dots at the bottom right (GUI pixels, so the phone's GUI scale applies). `dots_shown` and `dot_alpha` are the pure parts, with two tests. |
| `crates/horizon-client/src/game.rs` | `mod ios_loading_veil;` |
| `crates/horizon-client/src/game/interface/startup_menu.rs` | `Loading::draw_menu`: before the narrator toast, `if cfg!(target_os = "ios") && self.menu.pending.is_none()` calls the veil with the loading screen's age. Not drawn when a world was picked (that has its own loading screen). |

**Risk:** low. iOS only (`cfg!`, so it compiles everywhere), nothing outside drawing, no dependency change. **Not done:** touch on the loading screen's title menu
still does nothing (the veil says so instead); the world renderer and game are still built on the main thread, so the ring stands still for that moment.
**Re-apply:** copy the new file, add the `mod` line, and add the one call in `draw_menu`.

## T. The Guide button on the title screen (2026-12-06)

The fork had no about or help page, and nothing told a new player where the phone settings are. A **Guide** button sits at the title screen's bottom left
(iOS from the first frame; elsewhere only once touch was used); a tap opens one card of plain text (where the Phone preset, Touch Controls, Edit touch
controls, Calibrate touch, the Cursor button and Safe Mode are, and that the launcher's Controls tab edits the same), and a tap anywhere closes it.
While the card is open it takes every finger. It reads and writes no setting, and it shows only on the title's first page, not over Options or a prompt.

| File | Change |
|---|---|
| `crates/horizon-client/src/game/touch_guide.rs` | **New.** `Guide` (open, the finger on the button, the last drawn rect), `guide_wanted`, `guide_event`, `draw_touch_guide`, the text, two tests. |
| `crates/horizon-client/src/game.rs` | `mod touch_guide;` |
| `crates/horizon-client/src/game/touch.rs` | `TouchState::guide` (field and default); `touch_event` calls `guide_event` first, after the finger's place is worked out; `draw_touch_controls` ends with `draw_touch_guide`. |

**Risk:** low: iOS-visible only, drawing and touch routing, no dependency change. The card's wording names menu pages, so if a page is renamed (sections O, Q)
the text in `touch_guide.rs` must follow. **2026-12-09:** the button is drawn as a vanilla one (`widget/button`, `button_highlighted` while a finger is on it, via `ui::blit_sprite`, 60x20 GUI units, text with shadow) instead of the translucent touch-control box; the draw leaves its rect (fractions) in `Guide::rect` (a `Cell`) for the finger hit test. The card is unchanged.
**Not done:** a version/about line (the card has no version or credits), a Guide in the pause menu.
**Re-apply:** copy the new file, add the `mod` line, the field and its default, and the two calls.

**2026-12-24: the Guide is now a first-launch tutorial.** This replaces the text card described above. With no saved
progress and no calibration (iOS), a card opens over the title: calibrate touch ("Get started"; "Skip" appears only
after a try), set up controls (opens the Touch Controls page; skippable), set graphics (opens the iMC graphics page;
skippable), done. Progress is saved in `horizon-imc-guide.txt` beside `options.txt`. Afterwards the Guide button
opens a card of shortcuts (calibrate, touch controls, phone graphics, all options, restart the tutorial). Cards use
the vanilla `ui::button`; a button fires on lift. `touch_calibration.rs` calls `guide_calibrated` when a fit is
saved. The tutorial's controls step opens the layout editor itself.

**2026-12-25: the layout editor works from the title screen, and its panel floats.** `open_touch_editor` no longer
needs a world; over the title only the editor draws (the panorama behind it) and `title_input_active` lets it have the
input. `panel2` is now a small card in the middle of the screen that is dragged by its header, folds to a bar, hides
while a button is dragged, and has Undo; Reset all and Delete take two presses. A tap picks a button without moving it,
a press just outside a button still takes hold of it, and the cursor mode is off in the editor. The launcher's editor
matches it and gained the Cursor and Shift buttons and the Layout, Save and Delete controls
(`touch_factory_check.py` compares the built-in names and the menu button places).

## U. Controller support on iOS (2026-12-07)

The game could not see any controller on iOS: winit gives an iOS app no controller events and gilrs has no iOS backend (it builds as a
stub that opens nothing), so a paired Xbox, PlayStation or Switch controller did nothing. The shell now reads Apple's GameController
framework and hands the controller in use to the engine, which plays it through the same pad code as a gilrs controller: the rebinding,
deadzones, look speed, menu cursor and focus, radial menu, glyph families, vibration. Nothing of that was rewritten.

| File | Change |
|---|---|
| `crates/horizon-client-input/src/ios_pad.rs` | **New.** The one controller's state behind a lock: connect (with its family and name), disconnect, update (buttons in the engine's bit set, sticks, triggers), `take` (a snapshot, with the furthest each stick leant since the last, for the radial menu), `peek`, and the vibration steps the engine queues for the shell. Dependency-free, six tests. |
| `crates/horizon-client-input/src/lib.rs`, `crates/horizon-client/src/client_lib.rs` | `pub mod ios_pad;` and its re-export, as `ios_hold`. |
| `horizon/platform/ios-bridge/src/lib.rs` | Four exports for the shell: `horizon_ios_pad_connect`, `_disconnect`, `_update` and `_next_rumble`. |
| `crates/horizon-client/src/game/pad/hardware.rs` | `mod ios_pad;` (iOS only), two fields of `Devices` (the generation last seen, was it connected); `Pads::read` calls `read_ios` where gilrs did not open (always on iOS); `pad_vibrate` calls `pad_vibrate_ios` there; `pad status` lists the controller. |
| `crates/horizon-client/src/game/pad/hardware/ios_pad.rs` | **New.** `Pads::read_ios` (the snapshot as a `PadState`, a connection notice when one comes or goes after the start, the radial menu and a held menu button let go when the controller goes), `Game::pad_vibrate_ios` (the rumble's steps queued for the shell). |
| `crates/horizon-client/src/game/touch.rs` | A finger going down hands the game back from a controller (`pad_yield_input`), and the on-screen buttons are not drawn or heard while a controller is in charge (`!pad.in_use`), so they step aside for it and return on touch. |

**Shell side** (not in `horizon/`): `platform/ios/App/ControllerBridge.m` (GCController: the latest controller with an extended gamepad plays;
buttons by position, not letter; family from its product category; vibration with Core Haptics), started from `main.m`; the launcher's
Controls tab has a Controller section (`PadStore`, edits `home/horizon-controller.txt`).

**Risk:** low for everything else: iOS-only code, and the touch change only acts while a controller is in use. **Not seen on a phone or
compiled here**: the Rust is compiled by CI, the Objective-C by the shell check, the Swift by the app build. **Not done:** the controller's
touchpad, gyro and lightbar, and more than one controller at a time. **Re-apply:** copy the two new files and the module line, the bridge
exports, the `hardware.rs` hooks and the two touch lines.

## V. Launcher settings reach the game at Play (2026-12-09)

An owner report: a setting changed in the launcher's Controls tab was sometimes ignored by the game, and had to be set again in the game. Cause (read from the
code): with Play without closing the app the engine starts with the app and loads its settings then (`early_settings`), and then waits for Play. Whatever the
launcher writes while the engine waits (`horizon-imc.txt`, the touch layout, `horizon-controller.txt`) was never read: the game ran on the values from the app's
start, and its next save wrote them back over the launcher's. A Play after Quit Game was worse: `play_again` started from the copy kept at the app's start, so the
changes made in the game that just ended were lost as well.

| File | Change |
|---|---|
| `crates/horizon-client-render/src/settings.rs` | `Settings::reload_launcher_files`: the same reads as `load` for the controller file, `horizon-imc.txt`, the touch layout, calibration, extras and presets, and nothing else. |
| `crates/horizon-client/src/game/runtime/loading_screen.rs` | `Loading::finish`: when the hold is armed, calls it first (next to `apply_late_session`). `play_again`: starts from `Settings::load(&Game::options_path())` instead of the copy kept at the first start. |

**Risk:** low: acts only when the shell armed the hold (the first is behind `ios_hold::armed()`, the second is only reached from Idle), no dependency change.
`play_again` gets one more `Settings` on its stack (it is `#[inline(never)]`; CI's stack budget check decides). **Not seen on a phone.**
**Re-apply:** add the method and the two lines.

## W. Shader packs written for a newer Horizon: `[frame] fog` (2026-12-10), superseded by section X

A player's shader packs (vanilla_horizon 2.11.1, montarc 1.7.1) were refused in game: `horizon-shaders.toml: TOML parse error at line 36: unknown field "fog", expected "blend" or "primaries"`. Both packs write `fog = "pack"` under `[frame]`, a key newer than the `2832168` snapshot. v3.8 shipped a parse shim in `horizon/crates/horizon-shader-api/src/manifest.rs` (ignore unknown `[frame]` keys, map `fog = "pack"` to the material stage's `fog = false`). It only moved the error: the packs also use `vanilla_fog`, `coverage`, `jitter`, `entity_surface` and larger limits, all newer than the snapshot. **The shim is gone**: upstream `6e51d03` implements `[frame] fog` (`Fog::Pack`), so `manifest.rs` is upstream's again and no longer changed here. The real fix is section X.

## X. Moving horizon/ to upstream `6e51d03` (2026-12-11)

Why: the shader packs of section W are written for the shader API of upstream `6e51d03` (`[frame] fog = "pack"`, `vanilla_fog`, `coverage`, `jitter`, `entity_surface`, `MAX_POST_PASSES` 40, `MAX_OPTIONS` 128), which `2832168` lacks. A backport was not possible (the shader API and renderer differ by tens of thousands of lines), so `horizon/` moved. The owner approved the lockfile and dependency changes the move needs.

**Method.** Not a hand port this time: a real 3-way `git merge`. The new pristine upstream was committed as `80172424` (its parent is the old baseline `6a824fc`, an ancestor of the branch, so the merge base is the old pristine upstream), and the iOS branch merged with it. Git carried every change that still applied and flagged 26 files; those were resolved by hand, each iOS change re-applied where its code lives now. The baseline's `horizon/` tree is upstream `6e51d03` byte for byte (verified). `Cargo.lock` is upstream's plus one entry (`horizon-ios-bridge`, `+9` lines); no dependency version changed.

**What upstream changed under our edits, and where each edit went.**

- **`game/` was split into folders** (`interface/`, `runtime/`, `world/`, `network/`, `administration/` ...), and its modules are no longer listed in `game.rs`: `horizon/crates/horizon-client/build.rs` discovers them from the folder. Every file there must sit in an area folder (a `.rs` at the top of `game/` makes the build script fail), so our new files moved into `interface/` and `runtime/` (table below); their `mod` lines are gone from `game.rs` and the modules keep their flat names.
- **Files that moved** (our edits in them moved too):

| Before | Now |
|---|---|
| `game/agent.rs`, `control.rs` | `horizon/crates/horizon-client/src/game/runtime/agent/mod.rs`, `horizon/crates/horizon-client/src/game/runtime/control.rs` |
| `game/chat.rs`, `debug_options.rs`, `dedicated.rs`, `ime.rs`, `key_codes.rs`, `options.rs`, `pad_menu.rs`, `play_keys.rs`, `render_settings.rs`, `screens.rs`, `startup_menu.rs` | `horizon/crates/horizon-client/src/game/interface/chat.rs`, `horizon/crates/horizon-client/src/game/interface/debug_options.rs`, `horizon/crates/horizon-client/src/game/interface/dedicated/mod.rs`, `horizon/crates/horizon-client/src/game/interface/ime.rs`, `horizon/crates/horizon-client/src/game/interface/key_codes.rs`, `horizon/crates/horizon-client/src/game/interface/options.rs`, `horizon/crates/horizon-client/src/game/interface/pad_menu.rs`, `horizon/crates/horizon-client/src/game/interface/play_keys.rs`, `horizon/crates/horizon-client/src/game/interface/render_settings.rs`, `horizon/crates/horizon-client/src/game/interface/screens.rs`, `horizon/crates/horizon-client/src/game/interface/startup_menu.rs` |
| `game/pad.rs`, `pad/hardware.rs`, `pad/hardware/ios_pad.rs` | `horizon/crates/horizon-client/src/game/interface/pad/mod.rs`, `horizon/crates/horizon-client/src/game/interface/pad/hardware.rs`, `horizon/crates/horizon-client/src/game/interface/pad/hardware/ios_pad.rs` |
| `game/launch_options.rs`, `loading_screen.rs`, `loading_window.rs`, `no_resources.rs`, `resource_loader.rs`, `window_handler.rs`, `split.rs`, `split/players.rs` | `horizon/crates/horizon-client/src/game/runtime/launch_options.rs`, `horizon/crates/horizon-client/src/game/runtime/loading_screen.rs`, `horizon/crates/horizon-client/src/game/runtime/loading_window.rs`, `horizon/crates/horizon-client/src/game/runtime/no_resources.rs`, `horizon/crates/horizon-client/src/game/runtime/resource_loader.rs`, `horizon/crates/horizon-client/src/game/runtime/window_handler.rs`, `horizon/crates/horizon-client/src/game/runtime/split/mod.rs`, `horizon/crates/horizon-client/src/game/runtime/split/players.rs` |
| `game/touch.rs`, `touch_calibration.rs`, `touch_cursor.rs`, `touch_editor.rs`, `touch_guide.rs` (our files, C, I, J, L, N) | `horizon/crates/horizon-client/src/game/interface/touch.rs`, `horizon/crates/horizon-client/src/game/interface/touch_calibration.rs`, `horizon/crates/horizon-client/src/game/interface/touch_cursor.rs`, `horizon/crates/horizon-client/src/game/interface/touch_editor.rs`, `horizon/crates/horizon-client/src/game/interface/touch_guide.rs` |
| `game/lifecycle.rs`, `safe_mode.rs`, `ios_loading_veil.rs` (our files, E, P, S) | `horizon/crates/horizon-client/src/game/runtime/lifecycle.rs`, `horizon/crates/horizon-client/src/game/runtime/safe_mode.rs`, `horizon/crates/horizon-client/src/game/runtime/ios_loading_veil.rs` |
| `game/world_session.rs` | `horizon/crates/horizon-client/src/game/world/world_session.rs` |
| `game/remote.rs` (deleted upstream) | `horizon/crates/horizon-client/src/game/network/remote/connection.rs`: the two streaming-radius sites take `capped_render_distance()` (E); the third and fourth went through the one function `streaming_render_distance` in `interface/render_settings.rs`, which now calls `capped_render_distance()` |
| `game/remote.rs` (same move) | `horizon/crates/horizon-client/src/game/network/remote/menus.rs`: the `Screen` match that runs when a screen closes lists `Screen::TouchEditor` with the screens that need no cleanup (the editor closes itself in `close_touch_editor`) |
| (new upstream code, no iOS API) | `horizon/crates/horizon-client-input/src/keybinds.rs` `raw_key_code` and `horizon/crates/horizon-client/src/game/runtime/window_handler.rs` (the key hook's `layout_key`): upstream 6e51d03 reads `winit::platform::scancode` and `key_without_modifiers`, which winit does not have on iOS. The `not(android)` gates became `not(any(android, ios))`; iOS takes Android's fallback (`0` for the raw code, the logical key for the layout key) |
| (Vulkan-only code gated off macOS only) | `horizon/crates/horizon-hdr/src/lib.rs` `vulkan_multi_draw_limit` and its one caller in `horizon/crates/horizon-client-render/src/gfx.rs` `native_multi_draw_limit`: `not(target_os = "macos")` became `not(target_vendor = "apple")`, since wgpu-hal has no Vulkan on iOS either (as the neighbouring `open_vulkan_device` already says) |
| (new upstream code, hidapi) | `horizon/crates/horizon-dualsense/src/xbox/device.rs`: upstream's Bluetooth `write_bluetooth` (non-Windows) and `log_open` use hidapi types, so both are `not(target_os = "ios")`, like the rest of that file; `is_sonys_dualshock` is allowed dead code on iOS |
| (stack budget: 941 KB, budget 760) | `horizon/crates/horizon-client/src/game.rs` (`Game.renderer`), `horizon/crates/horizon-client/src/game/runtime/loading_screen.rs` (`Loading.renderer`, `Handoff.renderer`, `finish_started`), `horizon/crates/horizon-client/src/game/runtime/loading_window.rs` (`build_renderer`), `horizon/crates/horizon-client/src/game/interface/render_settings.rs` (`renderer_for`, `new_renderer`, `adopt_renderer`) and the call sites in `horizon/crates/horizon-client/src/game/runtime/window_handler.rs`, `horizon/crates/horizon-client/src/game/runtime/split/players.rs`, `horizon/crates/horizon-client/src/game/runtime/split/mod.rs`, `horizon/crates/horizon-client/src/game/runtime/replay.rs`, `horizon/crates/horizon-client/src/game/runtime/export.rs`, `horizon/crates/horizon-client/src/game/world/packs/mod.rs`, `horizon/crates/horizon-client/src/game/world/world_update.rs`, `horizon/crates/horizon-client/src/game/interface/profile_capture.rs`, `horizon/crates/horizon-client/src/game/interface/entity_culling/mod.rs`, `horizon/crates/horizon-client/src/game/interface/particle_culling.rs`: the `Renderer` is 70 KB and sat by value in `Game` (now 206 KB), `Loading` and `Handoff`; on 6e51d03 the startup chain measured 941 KB. It is `Box<Renderer>` in those three, so the frames that hold them shrink (`as_deref()` at the readers). No logic change |
| (upstream threads reserve 136 MiB each) | `horizon/crates/horizon-guest-stack/src/lib.rs` (`builder`, new `thread_stack_bytes`) and `horizon/crates/horizon-client/src/game/world/integrated.rs` (`SERVER_THREAD_STACK`): upstream starts every worker, loader and server thread with a 128 MiB guest stack plus 8 MiB headroom so a mod's wasm guest can run on it. Mods cannot run on iOS, and the old snapshot's threads had std's default; on iOS these are 16 MiB (`cfg!(target_os = "ios")`, no change elsewhere). Also `horizon/crates/horizon-client/src/game/runtime/loading_screen.rs` `about_to_wait`: while loading, an iOS-only log line every 5 s names the loader's stage. |
| (loader stall with no log line) | `horizon/crates/horizon-client/src/game/interface/startup_menu.rs` (`ios_start_watch`, `START_DEADLINE`, `spawn_loader`), `horizon/crates/horizon-client/src/game/runtime/loading_screen.rs` (`about_to_wait`) and `horizon/crates/horizon-client-input/src/ios_hold.rs` (`note_loop_turn`, `loop_turns`): iOS-only. A watchdog thread logs every 5 s where the loader is and how many turns the main thread has made, and the loader logs when Play releases it; the main thread's own watchdog cannot speak if that thread is the one that stopped. No effect on other platforms. |
| (failed start left a frozen frame) | `horizon/crates/horizon-client/src/game/runtime/loading_screen.rs` (`ios_hold_failure`, `Loading::about_to_wait`, `App::about_to_wait`), `horizon/crates/horizon-client/src/game/runtime/ios_loading_veil.rs` (`draw_failure`), `horizon/crates/horizon-client/src/game/interface/startup_menu.rs` (`draw_menu`), `horizon/crates/horizon-client/src/game/runtime/resource_load.rs` (the rest loader's error is logged) and `horizon/crates/horizon-client-input/src/ios_hold.rs` (`note_failure`, `failure`): iOS-only. When the start fails (a loader, a renderer or the world resources) the loop is no longer asked to exit, which on iOS ended nothing and left the last frame frozen; the reason is logged as `Horizon: the game could not start: ...` and drawn on the loading screen with what to do. Other platforms still exit. |
| (game files prepared before the fluid export) | `horizon/crates/horizon-world/src/fluid_definitions.rs` (`legacy_export`, `load`): iOS-only. A preparation without `fluid_state_definitions` made the start fail with "re-run horizon-prepare" after everything had loaded; on iOS vanilla's fluid definitions are rebuilt instead (a unit test checks they pass the same validation), with a log warning. A preparation that has the export is read as before. |
| (start that hangs or fails after the loading screen) | `horizon/crates/horizon-client-input/src/ios_hold.rs` (`begin_start`, `note_started`, `take_failure`), `horizon/crates/horizon-client/src/game/interface/startup_menu.rs` (`ios_start_watch`), `horizon/crates/horizon-client/src/game/runtime/loading_screen.rs` (`finish_started`) and `horizon/platform/ios-bridge/src/lib.rs` (`horizon_ios_take_failure`): iOS-only. The start watchdog records a failure if the game is not built 180 s after Play; the shell's alert (`StartFailure.m`) shows any recorded failure once. |
| (main thread spun during loading) | `horizon/crates/horizon-client/src/game/runtime/event_loop.rs` (`loading_flow`, `LOADING_TURN`, a test) and `horizon/crates/horizon-client/src/game/runtime/loading_screen.rs` (the last line of `Loading::about_to_wait`): iOS-only. The loading screen asked for `ControlFlow::Poll` every turn; the watchdog's turn counter showed the main thread turning ~100,000 times a second for the whole 26 s load on an A14. On iOS it now asks to wake 16 ms later (`WaitUntil`), about the screen rate, as the title screen already does while the engine waits for Play. Other platforms still poll. Not measured on a phone after the change. |
| (no step-down on heat) | `horizon/crates/horizon-client-input/src/safe_mode.rs` (`Thermal`, `Governor::tick_with_thermal`; `tick` is the same call with no heat reading), `horizon/crates/horizon-client-input/src/ios_hold.rs` (`set_thermal_state`, `thermal_state`), `horizon/platform/ios-bridge/src/lib.rs` (`horizon_ios_set_thermal_state`) and `horizon/crates/horizon-client/src/game/runtime/safe_mode.rs`: iOS-only input to Safe Mode. `SessionLog.m` passes `ProcessInfo.thermalState` to the engine on each 5 s sample. Serious holds back half of the steps the player's Safe Mode settings allow (far terrain, then render distance; resolution only if they opted in), one per 10 s; critical all of them at once; fair nothing. Quality heat cost returns only after 24 readings (2 min) in a row at nominal, and then at the memory pace. Only acts while Safe Mode is on (on by default since 2026-12-19: `ImcSettings::default` in `horizon/crates/horizon-client-input/src/imc_settings.rs` sets `auto.enabled`, so a settings file without the key gets it on and `autoPerformance:false` keeps it off; `Config::default` in `safe_mode.rs` stays off). Unit-tested in the crate; not seen on a phone, thresholds are untuned. |
| (Mojang republished 26.3, 2026-12-19) | `horizon/research-lock.json`: one version JSON hash (`8a56e718...`) appended to `accepted_manifest_sha1` and its asset index hash (`56132402...`) to `accepted_asset_index_sha1`, the snippet upstream's `horizon/tools/ci/mojang_republish.py` and `horizon/docs/operations.md` prescribe when the jars are unchanged. CI checked it (`tools/fetch_minecraft_dir.py` in `tables-equivalence.yml`): client jar, server jar and Java major equal the lock; libraries are not in the lock and were not checked. Upstream's own lock did not have it yet (not in PR #20); drop this row when a sync brings it. |
| (prepare on the phone: tables pack and `assemble`) | `horizon/crates/horizon-prepare/src/tables.rs` (new: `pack_facts`, `read_index`, `TablesIndex`), `horizon/crates/horizon-prepare/src/assemble.rs` (new: `assemble`, `derive`, `AssembleOptions`), `horizon/crates/horizon-prepare/src/sounds.rs` (`copy_sounds`: the sounds stage's copy on an `Assets` already loaded, so `assemble` can run it inside its own lock), `horizon/crates/horizon-prepare/src/lib.rs` (`pub mod assemble`/`tables`; `zip_names` is `pub(crate)`; the body of the `files` lane of `steps` moved unchanged into `client_files`, and the lane still opens its stage itself; the block-tags step of `steps` became `block_tags`, which `client_files` also runs, so `assemble` makes `block-tags.json` from the jars) and `horizon/crates/horizon-prepare/src/main.rs` (`pack-facts` and `assemble` subcommands with `--pack`/`--tables`; they accept `--prepare` and `--server-jar`). `pack-facts` needs a current prepared folder (`check`), compares with the client and server game jars the preparer found, and packs only what the Java exporters and data generator compute: never `assets/`, `sounds/`, `pack.png`, `asset-index.json`, the lock file, the manifest or the stamp, and not a file that equals the same path in the folder `derive` makes (what the Rust stages regenerate from the jars); any other file equal to a jar member (32 bytes or more) is an error. The pack carries the desktop manifest as `horizon-resources.template.json` and `tables-index.json` with each file's SHA-256 and the preparer's `SCHEMA` and `OUTPUT_VERSION`. `assemble` refuses a pack for another Minecraft version, schema or output version, checks every pack file's hash and that the manifest template's schema, version and jar hashes fit this build and these jars (all before the folder is touched), checks free space when the caller gives it, places the tables, runs only the Rust stages (`client_files`, `worldgen_tables`; no JVM; `client_files` takes `with_sounds`, true for `assemble`, which copies the sounds from the launcher asset store the download already filled, via `sounds::copy_sounds` inside its own lock, about 380 MB of extra disk; `steps` passes false as before), then writes the manifest (template with `data_version` and `resource_files`) and the stamp last; on failure the manifest and stamp are gone, and a folder it created is removed. `assemble_at` is the same call from paths, with a cancel flag checked between steps. The iOS bridge (`horizon/platform/ios-bridge/src/lib.rs`, `horizon/platform/ios-bridge/Cargo.toml`: a path dependency on `horizon-prepare`, one new line in `horizon/Cargo.lock`, approved by the owner 2026-12-18) exports `horizon_ios_assemble` and `horizon_ios_assemble_cancel` over it (research-lock.json is embedded with `include_str!` and written to the working folder; panics are caught); `platform/ios/App/Assembler.{h,m}` (`HZAssembler`) calls it. Design: `docs/superpowers/specs/2026-12-15-prepare-on-phone-design.md`. Unit-tested; not yet run on a real prepared folder (the equivalence workflow does that). |
| `gfx.rs` (device open, `backend_order`, `NO_GPU_DRIVER`) | `horizon/crates/horizon-client-render/src/gfx/device.rs` (Metal only on macOS and iOS; the driver message keeps `target_vendor = "apple"`) |
| `options_ui.rs` (`layout`) | `horizon/crates/horizon-client-render/src/options_ui/layout.rs`: the `grey_unused` call (D); the rest of the iMC rows stay in `options_ui.rs` |
| `horizon-client-render/src/logging.rs` (`data_dir` for Apple) | `horizon/crates/horizon-mod-package/src/selection/context.rs` (`target_vendor = "apple"`); `logging.rs` is upstream's again |

- **Splitscreen is a hook now** (`horizon/crates/horizon-client/src/game/runtime/loading_screen/app_hook.rs`): the event loop runs a `Box<dyn GameApp>` and the game is its own handler unless a part registers `Split`, which nothing on iOS does. The stack-budget path (B, P) was kept in its shape: `finish` and `finish_game` stay two `#[inline(never)]` functions, `start_boxed` and `Game::new_boxed` keep the `Game` on the heap, and `app_for_boxed` (new, same file) makes the handler from the box without moving the `Game` by value when no factory is registered. `Split` forwards `suspended` and `memory_warning` (P.4) in `horizon/crates/horizon-client/src/game/runtime/split/mod.rs`.
- **Graphics options** gained a Benchmark page upstream; the iMC page sits before it in `Page::ALL` (`[Page; 8]`), and the iMC rows and touch view merged next to the Benchmark sheet in `horizon/crates/horizon-client-render/src/graphics_ui.rs`.
- **`horizon-threads/src/allocator_stats.rs`** is no longer changed (upstream has the `.cast()` fix, A3). **`horizon-shader-api/src/manifest.rs`** is no longer changed (section W).
- **The bridge** (`horizon/platform/ios-bridge`): upstream no longer has `horizon_client::entry::main`, `horizon-mods`' `api_level::MARK`, or an allocator in the executable. The allocator now lives in the `horizon-client` library, so the bridge sets none (a second one is a link error). The entry is `horizon_game::main` less two steps: `horizon_guest_stack::prepare_main`, which refuses to start unless the main thread has 136 MiB of stack (only the mod guests need that; an iPhone's main thread has 1 MB) and the launcher's native-mod compile child. The bridge calls `horizon_game::give_menu_look()`, `horizon_client::entry::prepare()` and `horizon_mod_host::main_with(Vec::new(), &[], &[], startup)` in that order. The mod host links wasmtime; a guest still refuses to run on a small stack (`check_current`), so mods stay unsupported on iOS as before.

**Risk:** high for a change of this size, and not seen on a phone: it compiles in CI or it does not, and the stack budget (760 KB, `tools/check_stack_budget.py`) is measured by CI. **Re-apply** next time with the same method (section G): merge the new pristine commit, resolve the flagged files from this table.

## Y. The layout a player starts with (2026-12-23)

The owner's own arrangement is now the default, with Chat, F3, F2 and View on (Chat was off, and players could not find it). The owner arranged it with Screen margin at None; `FACTORY` holds it measured from the default margin, so a new player with default settings sees the same places.

| File | Change |
|---|---|
| `crates/horizon-client-input/src/touch_layout.rs` | `FACTORY` (the lines of the file) and `ControlLayout::factory()`; `reset` and `reset_slot` go back to it. `Default` is unchanged: it is what a file's lines are relative to, so saved layouts do not move. 2 tests. |
| `crates/horizon-client-input/src/touch_extras.rs` | `FACTORY` and `Extras::factory()`: chat, debug, shot and view on; Key 1's key is V, the button off. 1 test. |
| `crates/horizon-client-input/src/touch_editor_tools.rs` | Built-in "Default" is the factory layout; new built-in "Horizon" is the untouched one. |
| `crates/horizon-client-render/src/settings.rs` | No file means the factory values (both loaders and both constructors); a file is written once the value differs from the factory one. |

**Re-apply:** the two `FACTORY` constants and their `factory()` functions, then use them wherever `settings.rs` used the type's default. The launcher carries the same lines (`ControlsModel.swift`); `platform/ios/tests/touch_factory_check.py` fails when they differ.

## G. Rebase checklist

### What a rebase costs (tested 2026-11-10, not guessed)

The patch was replayed onto the newest upstream of that day, `horizon-rust/horizon` `1405044`
(2026-11-10), which is **4,309 commits** and 1,091 commits touching our files ahead of the snapshot
`77af961`. Nothing in `horizon/` was touched for the test; it ran in a scratch clone.

| Check | Result |
|---|---|
| Is the baseline really upstream `77af961`? | Yes. All 5,615 files are byte-identical (blob ids compared). |
| Does the patch rebuild `horizon/` from the baseline? | Yes. Applied to `77af961`, the resulting tree hash is identical to `horizon/` here. |
| Did upstream delete or rename a file we modified? | No. All 42 modified files still exist. |
| `git apply --3way` onto `1405044` | **40 of 60 files apply cleanly; 20 conflict (37 hunks).** No file is missing. |

The 20 conflicted files and their hunk counts: `graphics_ui.rs` 7, `game.rs` 6, `options_ui.rs` 5,
`horizon-hdr/src/lib.rs` 2, `settings.rs` 2, and one each in `gfx.rs`, `gfx/flat.rs`,
`en_us.json`, `agent.rs`, `control.rs`, `debug_options.rs`, `no_resources.rs`, `options.rs`,
`pad.rs`, `pointer_capture.rs`, `remote.rs`, `screens.rs`, `horizon-client-input/Cargo.toml`,
`Cargo.toml` and `Cargo.lock`. The ones read in detail were all two sides adding lines in the same
place: upstream's new `Screen::Studio` beside our `Screen::TouchEditor`, `mod hud_room;` beside our
`mod touch_*;`, the workspace member `crates/horizon-addresses` beside `platform/ios-bridge`, and
`wayland-data-control` / `horizon-dualsense` lines in `horizon-client-input/Cargo.toml`. Two need
thought rather than keeping both: `horizon-hdr` (upstream's `set_metadata(device, surface, peak, black)` is
now `set_metadata(device, surface, paper_white, peak, black)` on one side, with our `target_vendor`
change on the other) and `remote.rs` (upstream rewrote the render-distance cap; ours uses
`capped_render_distance()`). This will drift: the numbers above are for `1405044` only.

New upstream things to look at that this test did not cover (it applies text, it does not compile):
`crates/horizon-dualsense` already gates itself with `target_os = "ios"`, so upstream knows about iOS;
any new crate or dependency since `77af961` may need the same Apple treatment as section A.

### The procedure

1. Work in a **clone of upstream**, not in this repo: `git clone https://github.com/horizon-rust/horizon.git`,
   then `git checkout <the commit you want>`. As of 2026-12-06 that URL answers 404 (GitHub is not serving the
   `horizon-rust` organisation; [playhorizon.dev](https://playhorizon.dev) still links it and says so). Do not
   point this step at a third-party fork unless the owner names one.
2. Apply the upstream-relative patch: `git apply --3way /path/to/iMC/docs/horizon-changes-upstream.patch`.
   (`docs/horizon-changes.patch` has `horizon/` in every path and does not apply there.) Git writes
   conflict markers into the 20-ish files above and applies the rest; `git diff --name-only --diff-filter=U`
   lists them.
3. Resolve conflicts section by section using this file: A is mechanical (`target_vendor = "apple"`),
   B is by intent (measure the stack with `tools/check_stack_budget.py`), the hooks are C2, D2, E2, I2 to O.
   Sections D, I and J name hooks that O removed: follow O for those.
4. `cargo test -p horizon-client-input` (touch, settings, Safe Mode, cursor logic) needs no engine
   build. The render and client crates build on CI only.
5. Copy the result into this repo's `horizon/` (replacing it), commit it **as one commit with the new
   upstream commit id in the message**, and change the commit id in `README.md` and the roadmap.
6. **The baseline moves.** `docs/HORIZON_BASELINE` must become the *new pristine upstream import* (commit
   the untouched new upstream first, put that commit id in `HORIZON_BASELINE`, then commit our changes on
   top). Otherwise `tools/horizon_diff.sh` would diff against the old snapshot and list thousands of upstream
   files as ours.
7. Run `tools/horizon_diff.sh --patch` then `--check`, and update this file for anything that moved
   (the numbers in "How this stays true" and the index).
8. The `Cargo.lock` change is one workspace package; if upstream's lock changed, regenerate rather than
   merge, and have the owner approve it (standing rule: no `Cargo.lock` or dependency changes without approval).

## H. Changes not in `horizon/` that depend on it

`platform/ios/` (the app shell, launcher, crash reporter) calls `horizon_ios_main`, reads
`horizon-imc.txt`'s folder, and uses the breadcrumb function. If the bridge's C name or signature
changes, `platform/ios/App/main.m` changes with it. The launcher's own `launcher.txt` is not in
`horizon/`.
