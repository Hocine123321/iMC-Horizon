---
title: The iMC Horizon launcher
summary: What the native launcher screens do, how Play works, the look and Settings, the source files, and what is not built yet. The SwiftUI launcher has been used on the owner's phone (2026-11-15). Sections dated 2026-11-09 and 2026-11-10 describe the earlier UIKit shell.
---

# The launcher

The app opens to a native launcher, not to the game. Source: `platform/ios/App/Launcher*.{h,m}` and, since v36, `platform/ios/App/Swift/`.

## The launcher UI, remade (2026-11-11 and 12; the owner has used it on the phone since 2026-11-15)

Every launcher screen is SwiftUI now (`platform/ios/App/Swift/`); the Objective-C side keeps only the logic (account,
download, marketplace, file rules, diagnostics readings). `Launcher.m` makes `HZLauncherHost.makeRoot()` the window's root.

**Look.** Two colours (`Palette.swift`, tuned for dark and light) over a navy-to-wine ground with a faint block grid
(`Backdrop` in `Look.swift`). The defaults are blue with a little red. Settings > Look has nine built-in presets (Blue and red,
Red and blue, Ocean, Sunset, Forest, Violet, Ember, Mint, Slate), two colour pickers for any pair, a swap button, a colour
balance slider and a backdrop strength; the pair is saved as `colour1:` and `colour2:` (RRGGBB) in `launcher.txt`.
**Lightweight visuals** (Settings > Look > Performance, and automatically in Low Power Mode) draws list rows, groups, chips and
pills as flat tinted shapes instead of Liquid Glass; the big hero cards, the primary buttons and the system's bars keep their
glass. The file manager always uses the flat tinted cards. A surface marks itself `repeated: true` to take part in that switch
(`SurfaceModifier` in `Look.swift`).
Glass is only the system's: `glassEffect`, `GlassEffectContainer`, `.glass` and `.glassProminent` on iOS 26 and later, the system's
materials before that; nothing imitates glass. The mark (`BrandMark`) is drawn in code and matches the app icon
(`tools/make_app_icon.py` writes the three icon files). The mark and the icon are one picture: a Minecraft dirt block drawn the same way (six cells to a face, the same browns by the same formula) on a plain background: a navy-to-wine gradient with the theme's first colour glowing in the top left corner and its second in the bottom right, and nothing else (no ground, no horizon, no pattern). There is one icon per colour theme (the same picture in that theme's two colours: `AppIcon` for Blue and red, `AppIcon-<theme>` for the other eight). `AppIconTheme.swift` puts the home screen icon on through iOS alternate icons: while Settings > Look > App icon > Match the colour theme is on, the icon follows the theme (a custom colour pair gets the nearest theme's), changing once the colours have been still for a moment; the nine icons in that section can also be picked by hand, which turns the matching off and keeps that icon whatever the theme does. iOS shows its own short notice each time the icon changes; that cannot be turned off. `tools/make_app_icon.py --check` (run by the shell-check workflow) keeps the theme list, the icon sets and `project.yml` in agreement, and the app build fails if the built Info.plist lacks an alternate icon..

**Game files are verified, not only read (2026-12-07).** The engine's own test and the launcher's old one only asked that `horizon-resources.json` be
valid JSON, so a folder with one file missing (a tester's did not get across) passed, and the game then waited at the title screen for it. `GameFilesVerifier`
(`GameFilesVerifier.swift`) now checks the folder against that manifest: every table whose SHA-256 the manifest records is there, not empty and
that file; the parts a preparation adds (built-in packs, Unifont, languages, sounds, the six-face panorama) are there (noted only, the game starts without
them); and the folder holds about as many files as the manifest says it made (a lower bound with room for case-folded names). It runs **once, the first
time these files are sensed** (and again when they are replaced: the manifest's size-date signature changes), when **the last start did not finish**,
and from **Game files > Verify** and **Diagnostics > Verify every game file**. The Play tab shows a card while it runs, a warning naming the missing files
(with Import again) when it fails, and the Play confirmation says so. The answer is kept in `verify-report.json`. **A start that did not finish**:
`CrashReporter.m` counts a start that never reached the engine's "game started" step (the app sent away after twenty seconds of loading, killed, or crashed
while loading) in `start-trouble.txt`, and the Play tab then suggests verifying; a start that reaches "game started" removes it. Rules mirrored in
`platform/ios/tests/game_files_verify_check.py`.

**Block style, an optional second look (2026-12-15).** Settings > Look > Style > Block style (`blockStyle` in `launcher.txt`, off by default, reset with the other launcher settings) swaps the Liquid Glass look for flat stone greys, the accent colour you picked, 2 pt borders and bevelled buttons, like the game's blocks. It is a style, not a colour pair: the nine presets, your colours and the app icons are untouched, and the accent (buttons, tinted-card borders) is the first colour of the pair you picked (until 2026-12-19 it was pinned to redstone red). A prominent button's text is black or white by the accent's luma (`Palette.readable(on:scheme:)`). Block buttons click (a rigid haptic, `Haptics.blockDown`) as they go down, if Haptics is on. It works through the shared pieces, so every tab follows without per-screen code: `glassCard`/`glassCapsule`/`glassCircle` (solid stone surface, 3 pt underside, 2 pt border; a tinted card gets the accent border), `Backdrop` (`BlockSky` instead of the bitmap), `IconTile` (flat square with a 2 pt border), `primaryAction`/`secondaryAction` (`BlockButtonStyle`) and `circleShape`. `AccentLook` publishes it at the top of the tree (`\.blockStyle`), next to the colours. Since 2026-12-24 (`BlockArt.swift`, all drawn in code): the ground is a smooth sky with stars by night and wind by day (`BlockSky`), cards, buttons and icon tiles are raised slabs with a hard shadow (`BlockPanel`), and the Play card has a landscape that is day in light mode and night in dark mode (`BlockScene`). Titles use Pixelify Sans Bold (`platform/ios/App/Fonts/PixelifySans-Bold.ttf`, SIL Open Font License 1.1, whose text sits beside it as `PixelifySans-OFL.txt` and so travels with the app; registered through `UIAppFonts` in `project.yml`). Since 2026-12-24 the typeface follows Settings > Look > Font alone (see Storage and Font below). `platform/ios/tests/block_style_check.py` checks the wiring and brace balance; the look itself is untested on a phone (CI compiles it).

**Out-of-date game files are caught up front (2026-12-14).** The one-time "prepare again" notice (which told everyone, whatever their files) is gone. `GameFilesFreshness.swift` reads two small files of the prepared folder when the files are first sensed (once per manifest signature, off the main thread, no hashing): `horizon-resources.json` for `schema` and `minecraft`, and the stamp `horizon-prepare.json` for the preparer's `output_version`, and compares them with the numbers this build was made for (`schema` 7, `outputVersion` 5, `GameVersion.minecraft`). An older layout, an older output version or another Minecraft version is **outdated**: the Play tab shows a card that says which number differs, and Play asks first with the same sentence, even when "Confirm Play" is off. No stamp (the folder predates output versions, or the stamp did not get across) with nothing else wrong is **unknown** and gets the milder wording. A newer output version is noted and not warned about. Dismissing the card is remembered for those files in that state (`staleNoticeDismissed`); importing a folder changes the signature and asks again. The constants are copied from `horizon-prepare` (`SCHEMA`, `OUTPUT_VERSION` in `lib.rs`): when the preparer bumps either, change `GameFilesFreshness.swift` too; `platform/ios/tests/files_freshness_check.py` fails when they disagree. Not tested on a phone (CI compiles it).

**Controllers (2026-12-07).** A paired Xbox, PlayStation or Switch controller plays the game: `ControllerBridge.m` reads it with GameController and the
engine's own pad code does the rest (docs/HORIZON_CHANGES.md section U). The Controls tab has a **Controller** section (status, Use controllers,
Vibration, Look speed, Invert look, Sneak toggles, Button pictures: `PadStore`, the lines of `home/horizon-controller.txt`); the game's Options > Controls >
Controller Settings has the rest.

**One colour for icons (2026-12-06).** Every row icon (`IconTile`) is a gradient of the theme's first colour; the second colour (`brand2`) is only for the two colour pickers in Settings > Look, whose icons show the colour they change. State icons keep their own colours: green (`.ok`), amber (`.warn`), red (`.bad`, the fixed `Palette.red`, for something wrong). **The icon picker shows the real icons**: `IconPreview` draws `IconPreview-<theme>.imageset`, which `tools/make_app_icon.py` writes from the same drawing as the icon (the any and the dark picture, as the home screen picks them), instead of a SwiftUI redrawing that never matched; `make_app_icon.py --check` (CI) fails when a set is missing. **Motion**: `Motion` (in `Look.swift`) holds the app's springs and eases and `PressStyle` (`.buttonStyle(.press)`) the press of every card-like button, so screens move the same way.

**Tabs** (the system tab bar): **Play**, **Packs**, **Controls**, **Settings**.

| Tab / page | File | What it does |
|---|---|---|
| Play | `PlayTab.swift`, `GameFilesVerifier.swift` | Game state, Play, a Download tile, Game files, the prepared-folder check, a start-trouble hint, storage, a banner for a crash report not yet opened |
| Packs | `MarketplaceTab.swift`, `MarketDetailPage.swift`, `MarkdownText.swift` | The Marketplace. **Modrinth is the first tab and the default** (resource packs only). Then Horizon packs, and Mods, Shaders and Everything once their switches are on. Page arrows (Modrinth's pages come from its server 30 at a time, the other tabs are cut into 25), a page per project with install, update, remove, and a Markdown description with Expand |
| Controls | `ControlsTab.swift`, `TouchEditor.swift`, `ControlsModel.swift` | The game's touch and performance settings (the same `horizon-imc.txt` the game reads), and the **touch editor**: full-screen landscape, drawn like the game's own editor (flat translucent buttons with the game's frame colours, the safe-area outline, snapping with guide lines, red flags for overlaps, and the same side panel: Size, Fade, Hide, Grid, Reset, Reset all, Cancel, Done; sizes in the game's GUI units, `GameGui.size`); saved to `horizon-touch-layout.txt` (the game's own format). The extra buttons that are on (`horizon-imc-buttons.txt`) are on the canvas too. Without a file it shows the factory layout (`TouchLayoutFile.factoryText`, the game's `FACTORY`), and Reset goes back to it. Not in it: saved layouts (presets), switching extra buttons on or off, the Cursor and Shift buttons |
| Settings | `SettingsTab.swift` | Account card, then Look, Game, Marketplace, Download, Game files, File manager, Diagnostics, About |
| Account | `AccountPage.swift`, `SkinHead.swift` | Profile with the player's head (cut from the skin on Mojang's servers, off in Settings > Account > Privacy), the sign-in code card, ownership, check again, sign out, switch account |
| Download, Game files | `DownloadPage.swift`, `GameFilesPage.swift` | The download (a ring-less progress card, speed, time left) and importing, checking and deleting the prepared files |
| File manager | `FileManagerPage.swift` | A list with swipe actions, rename, new folder, add files, text viewer, share |
| Diagnostics | `DiagnosticsEngine.swift`, `DiagnosticsPage.swift`, `LogsView.swift` | **Check-up**: thirty-five checks the person runs (phone, memory left, heat, storage, game files, network reachability and speed to Microsoft, Xbox, Mojang and the registry, account, settings files, last crash and session, signing and JIT), with advice, a report to share, and tools. **Logs**: crash report with a plain reading, game log with filters, session timeline chart, start-up report |
| About | `AboutPage.swift` | Version, what this is, licences (the upstream `LICENSE` and notices are bundled unchanged) |

The old UIKit screens (Home, Settings, Account, Download, Files, File manager, Marketplace, Diagnostics, About) and the
glass UIKit controls were removed. `HZTheme` keeps only the appearance setting, `launcher.txt` and the window colour.

## How Play works

winit's `EventLoop::run` asserts that `UIApplicationMain` has not been called, and the game's event
loop owns it. So the launcher and the game cannot be two screens of one running process. They are
two runs of the app:

1. **Open** the app: `main.m` looks for `Documents/Horizon/start-game`. It is not there, so the
   launcher runs (`HorizonRunLauncher`).
2. **Play**: the launcher writes `start-game` and closes the app (iOS cannot relaunch an app).
3. **Open** again: `main.m` finds the flag, deletes it, checks the game files, and starts the engine.
4. Close the game and open the app: no flag, so the launcher is back.

**Play without closing the app (built, tested, ON by default since v3.0; the way Play works now).** It was built 2026-11-11 and has been verified working on the owner's phone. The relaunch route above is what happens when the switch is off, and the launcher recommends turning the switch off only if the app fails to launch with it on. The idle-engine fix is from 2026-11-13. Quit Game returns to the launcher (2026-11-15).
The switch is **Settings > Game > Play without closing the app** (no longer in Developer options). Changing it takes effect after the app is closed fully and opened again (the flag is read once, at launch). With no `inProcessPlay` line in `launcher.txt`, the default is on; the switch writes the line `inProcessPlay:true` or `inProcessPlay:false` in `Documents/Horizon/launcher.txt`; typing the line by hand works too (true, 1, yes or on, any capitals, stray spaces tolerated).
Then `main.m` always starts the engine, arms its hold (`horizon_ios_arm_hold`), and the engine opens its window
and waits. `EngineOverlay.swift` puts the SwiftUI launcher in a window of its own above that one (since 2026-11-11; the first version presented it from winit's controller, and the engine's black boot screen flashed in and out behind it). The cover is raised from a `didFinishLaunching` observer registered before winit's, and while the hold waits the engine's window is portrait (`ios_hold::window_starts_portrait`), switched to landscape on Play. Play writes the signed-in
account's session file, calls `horizon_ios_play()` (the engine's loader goes on), and dismisses the launcher.
Quit Game goes back to the launcher (built 2026-11-15; Play without closing itself was verified on the owner's phone, 2026-12-08): the game and its window are dropped, the launcher comes back, and the next Play loads a fresh game. If the app misbehaves after a Quit, close it fully. Set the line to false to go back to the
relaunch. If the engine's window never appears the launcher is not shown (20 s limit, noted in the breadcrumb);
the app then switches the flag off itself, so the next open is the normal launcher (or remove the line in the Files app). `openGame:1` and `start-game` are ignored in this mode.

**Open straight into the game** (a switch in Settings under Start-up, off by default) skips steps 1 and 2:
with it on and the game files ready, opening the app starts the game. The setting is a line,
`openGame:1`, in `Documents/Horizon/launcher.txt`, because `main.m` reads it before the engine and
the engine's own settings live in `home/`. The launcher still opens when:

- the previous run left a crash report or the `.running` marker. **Swiping the game away also leaves
  that marker**, so the launcher shows once after that; it is the safe direction, and one Play tap
  gets back in;
- a file named `open-launcher` is in the `Horizon` folder (create it in the Files app, delete it to
  go back). This is the way out if the game starts and cannot be left;
- the game files are missing or damaged.

It is decided before the crash reporter starts, because the reporter rewrites `crash.txt`.
Written 2026-11-09, **compiled on CI only, never run on a phone.**

The flag is one-shot on purpose: a crashing game does not trap the person in a crash loop, the
next open is the launcher with the crash report on the Diagnostics screen.

If the flag is set but the files fail the check, the launcher opens instead of the engine.

## Screens (the earlier UIKit launcher, kept as history; replaced by the table above)

- **Home** (redesigned 2026-11-10, never run): name and versions, a status card for the game files,
  a large **Play**, and a 2x2 grid of the things needed most (Download, Marketplace, Game files,
  Account). Everything else is behind the **...** button at the top right: Library (File manager,
  Game files), Tools (Diagnostics), Appearance (System, Dark, Light), Settings and About. The
  "open straight into the game" switch is on the Settings page, not here.
- **Game files**: **Import a folder** (the system folder picker; the copy is made beside the old
  files and swapped in only when complete, with a free-space check first), **Check**, **Delete**.
  The check is the engine's own rule (`missing_resources` and `damaged_prepared` in
  `loading_screen.rs`): `horizon-resources.json` present, not blank, valid JSON, and no other
  top-level `.json` empty.
- **Download Minecraft** (Settings, and the Download tile on Play; available since 2026-12-20): downloads the game from Mojang with a progress
  bar, behind the sign-in check, then prepares it on the phone and checks it. See `IOS_DOWNLOAD_PLAN.md`.
- **File manager** (M13, written 2026-11-10, never run): browses `Documents/Horizon` and nothing else.
  Folders first, sizes (folder sizes fill in as they are measured), dates and free space; tap a folder to
  open it, a small text file to read it, any other file to share it; swipe a row for Delete, Rename and
  Share; the **+** menu makes a folder or copies files in from the Files app (refusing a name already
  taken and a copy that would leave less than 100 MB free). Rules in `FileBrowser.m`: see below.
- **Marketplace** (M14, written 2026-11-10, never run): browses Horizon's registry (tabs, search, project pages). It installs, updates and removes resource packs (always shown), mods and shaders (shown once turned on in Settings), with an Installed tab, and can search Modrinth for resource packs once that is turned on. See `IOS_MARKETPLACE.md`.
- **About** (M12, written 2026-11-10, never run): what the app is, that it is not a Minecraft product,
  the Horizon MIT licence in full, Horizon's third-party notices (bundled from `horizon/THIRD_PARTY_NOTICES.md`), links, and what the game sends.
- **Settings** (written 2026-11-10, never run): see "Second pass" below for the exact contents.
- **Account** (M9, built, never run): sign in with Microsoft, or the private test mode. See `IOS_SIGN_IN.md`.
- **Diagnostics**: the newest crash report (native `crash.txt` or the engine's
  `home/crash-reports/`, whichever is newer) and `home/logs/latest.log`, with a Share button.

## The file manager's rules (`FileBrowser.m`, checked by `tests/file_browser_check.py`, 61 checks)

- **Confinement.** A path is refused if it is absolute, has `..`, a backslash or an empty part. Otherwise
  the folder holding it is resolved through links and must still be inside the Horizon folder. A link
  planted inside pointing out is shown as a file, never opened as a folder, never counted for size, and
  deleting it removes the link only.
- **What a delete says first.** An ordinary file or folder: its size and "cannot be undone". Worlds
  (`home`, `home/saves`, anything under it): a strong warning that they cannot come back. Game files
  (`resources`, `minecraft`): the game will not start until downloaded or imported again. The sign-in
  record (`account.txt`): refused, with a pointer to the Account screen. The Horizon folder itself:
  refused. Names that only start like these (`homework`, `resources2`) are ordinary.
- **Names.** Not empty, not `.` or `..`, no slash, backslash or control character, at most 255 bytes, so
  a rename cannot move a file out of its folder.
- **Not there yet.** Exporting a folder as a zip (the Share swipe says so for folders), importing a
  folder, a backup copy offered before deleting a world, and Quick links to saves and packs.

## Storage and Font (2026-12-22, not yet tried on a phone)

- **Settings > Storage**: the app's total use, a bar split by part and the parts listed biggest first (app, game files, Minecraft download, worlds, packs, mods, screenshots, logs, cache, the rest). A part with a folder opens it in the file manager. It only reads.
- **Settings > Look > Font**: System, Minecraft Java or Pixelify Sans, for the launcher only. Minecraft Java is not shipped: `MinecraftFont.swift` reads `font/include/default.json` and its bitmap pictures from the prepared game files and builds a font in the Caches folder, so it can be picked only once the game is on the phone. Turning Block style on picks Pixelify Sans; turning it off goes back to System unless another face was chosen since. System is the iOS font everywhere, in either style. Pixelify is set 10 % larger than the system size, Minecraft Java at the system size.
- **File manager fix**: folders and text files would not open, because the Settings stack's path was `[Route]` and ignored their routes.

## Not built yet

Checked against the tree on 2026-12-06. The paragraphs under this list that describe upgrading winit, or refusing to start the launcher inside winit's run, are the 2026-11-09 options. The second of those was built later, behind Developer options (`IN_PROCESS_PLAY_DESIGN.md`, `HORIZON_CHANGES.md` section P).

- Launcher controls for the engine's graphics API and render-distance preset. The Controls tab edits the iMC touch and performance settings (`horizon-imc.txt`). The graphics side of iMC Settings stays in the game, under **Options > Video Settings > iMC** (`IMC_SETTINGS.md`).
- Preparing the game files on the phone, with no PC (M8) is available: Settings > Download Minecraft, or the Download tile on Play (see `IOS_DOWNLOAD_PLAN.md`). Game files can still come from a folder prepared on a computer (`PC_PREPARATION_GUIDE.md`).
- Worlds and Screenshots pages (M12). Logs exist (`LogsView.swift`).
- With Play without closing the app off, closing the app is how you get back to the launcher. The switch is on by default.

winit 0.30's `EventLoop::run` asserts that
`UIApplicationMain` has not been called and calls it itself with no app class and no delegate
(read in 0.30.13's `ios/event_loop.rs`), so the launcher cannot also call it. Two ways were open on 2026-11-09:

- **Upgrade winit.** Only `0.31.0-beta.4` exists (stable is 0.30.13); it is a restructure into
    `winit-core`, `winit-uikit` and others on Rust edition 2024. 107 files and about 270
    `winit::` uses across four crates change, and `Cargo.lock` with them. Needs the owner's
    approval and a machine that can build the render crate; **not started**.
- **Start the launcher inside winit's own run**, as a window over winit's, with a hold in the
    engine's `Loading::resumed` / `about_to_wait` (`horizon-client/src/game/loading_screen.rs`)
    until Play. Read through on 2026-11-09 and left unbuilt that day: it needs a second
    `UIWindow` raised above winit's and handed back (window level, scene and key-window rules
    differ for a winit-made window), a flag shared between Objective-C and the engine, and the
    launcher's navigation stack torn down without a leak. Each failure is a **black screen with
    no log**, because the engine's logging has not started and the crash reporter sees a healthy
    process, and each try costs a 25 minute build. It would also add a `horizon/` change to the
    rebase list in `docs/HORIZON_CHANGES.md`. The skip switch above already removes the relaunch
    from the normal path, which is most of the gain. If it is wanted anyway, do it behind an
    off-by-default switch so a bad build cannot lock the owner out. **This path was built from 2026-11-11** (a second window, the hold, Quit Game back to the launcher). The constraints in this paragraph are why it stayed behind Developer options.

## Checked and not checked

This note is from the UIKit shell. The SwiftUI launcher has since been used on the owner's phone. `ios-shell-check.yml` still syntax-checks the Objective-C. There is no recorded formal walkthrough of every page.


## Look: dark and light (written 2026-11-10, the UIKit shell; replaced by the SwiftUI remake above)

`LauncherTheme.{h,m}` is the one place for colours, buttons and the Background colour strength (`glass:` in `launcher.txt`, the name of the first version). Every colour is dynamic, so all
screens follow dark or light. The choice is the line `appearance:system|dark|light` in
`Documents/Horizon/launcher.txt` (the same file as `openGame:`; both setters keep the other's line)
and is applied to the window with `overrideUserInterfaceStyle`.

**Liquid Glass was tried and removed.** The first pass drew surfaces, buttons and controls on `UIGlassEffect`, found at run
time because CI builds with the iOS 18.5 SDK. On the test phone (iOS 27.2) it did not read as glass and came out as flat
black on the dark background, so everything is solid now (see the second pass). If the runner ever gets an iOS 26 SDK, the
system's own controls turn into glass without any code, and the custom ones could be dropped.

## Second pass (2026-11-10)

- **Glass did not work, so it is gone from the controls.** The first pass drew the slider, switch, tabs and progress bar
  on `UIGlassEffect` and called `glassButtonConfiguration` for buttons. On a phone (iOS 27.2) none of it looked like
  glass: over the launcher's near-black background there is nothing to refract, and the tabs came out as a black slab with
  no visible selection. The controls (`GlassControls.{h,m}`, names kept) are now plain: a clear track, an accent fill or
  pill, a white knob. The Home card is a system blur material with a hairline edge. Buttons still ask the system for
  `glassButtonConfiguration` / `prominentGlassButtonConfiguration` where it exists (iOS 26+); the owner said they did
  not look like glass either, so (polish pass) buttons are solid too: a primary button is the accent fill with the
  on-accent text, a secondary one is the surface colour. Contrast is the same on every iOS and in both themes.
- **Marketplace redesign.** Cards (a coloured icon tile per kind, name, kind and source, one-line summary, a pill that
  says Get / v1.2 / Desktop only) in a plain list, with one row of scrolling chips for the tabs. Both project pages share
  one layout (`HZMarketPageController`): header, a big Install button with a progress bar, one line saying what happens,
  the facts on the right.
- **The Download page remembers (2026-12-20).** `DownloadedGame.swift` leaves a marker (`.downloaded-<version>`) in `<root>/minecraft` when the downloader reports every file whole; a download from before the marker counts when both jars and an asset index are there. `DownloadCenter.refreshState()` reads this and the launcher's own files check when the page opens, so a restart no longer offers "Download" for a game that is already downloaded. States: nothing (Download), downloaded but not prepared (a **Prepare** button, with Download again beside it), prepared ("The game files are ready", Download again). **Prepare** runs the tables pack, `assemble` and the check on files that are already here, with no account check (nothing is fetched from Mojang). A stopped or failed preparation leaves the button. A build that cannot prepare reports a failure instead of "finished". Checked by `prepare_button_check.py`.
- **Free up space after installing (2026-12-20).** `FreeUpSpace.swift` and `DownloadCenter` (`DownloadPage.swift`). After the game is downloaded, assembled and the prepared folder passes the check (`report.ok`), the app asks "Free up N?" and, on yes, removes `<root>/minecraft` (the files downloaded from Mojang, about 1 GB with the copied sounds). With less than 5 GB free it removes them without asking. The switch `freeUpAfterInstall` (Settings > Game > Downloads, on by default) turns it all off. The prepared resources, worlds and the account are never touched; a failed removal leaves the files and the game ready. Afterwards a repair, a new Minecraft version or a Horizon update that changes the prepared output downloads the game again (the page then says "Download again"). Checked by `free_up_space_check.py`; written, not run on a phone.
- **Settings page** (Home > ... > Settings): a setting lives on the page of the thing it changes (checked by `settings_layout_check.py`). **Look** (Appearance, Block style, Colours, App icon, Lightweight visuals, Haptics, Reduce motion), **Game** (Play without closing, Open straight into the game, Ask before Play, High refresh rate, Keep the screen on while downloading, Free up space after installing), **Marketplace** (sources, what to show, Compact lists, Ask before installing, Classic project page), **Updates** (Check for updates, Include beta and alpha builds). All saved in `launcher.txt` (`LauncherPrefs.{h,m}`), defaults the safe way.
- **What the Marketplace shows** (owner's rule): resource packs and Installed by default. Mods, Shaders and Everything are
  tabs that exist only once their switch is on. **Modrinth is the first tab and the default** (v3.0: it is the source with the best Horizon compatibility, resource packs only); its switch defaults to on. Checked by `launcher_prefs_check.py`.
- **The ... menu** is grouped: Library (File manager, Game files), Tools (Diagnostics), Appearance, Settings, About.

## Developer options (2026-11-12)

Features that are off by default because they are unfinished, untested or only useful to testers live on one page, **Developer options** (`Swift/DeveloperPage.swift`), hidden until unlocked, as on Android:

- **Unlock:** About > tap the app mark three times, each within two seconds of the last. The second tap shows "One more tap to open developer options"; the third turns developer mode on (`devMode:true` in `launcher.txt`, so it survives restarts), gives a success haptic and opens the page. Tapping three times again when it is already on just opens the page.
- **Where it is afterwards:** a **Developer options** row under About in Settings, shown only while developer mode is on. **Turn off developer mode** (bottom of the page) removes the row again. It does not switch the features back off: each keeps the value it has. **Reset launcher settings** also turns developer mode off.
- **What is on it:** the **In testing** section, the switches for features that are written but not proven on a phone (empty today: *Download Minecraft on this phone* left it on 2026-12-20 and is in Settings, and *Play without closing the app* is in Settings > Game, on by default); the sign-in state (built-in app ID, or one you set) and **Use a different app ID**: a field to paste another launcher's legacy app ID (Paste, Save, and a control that goes back to the built-in ID). It is written to `Documents/Horizon/app-id.txt` (the older `test-client-id.txt` is still read, then removed when a new ID is saved), checked as letters, digits and dashes (8 to 64), shown masked, and applies to the next sign-in; and a read-only list of this build (launcher version, whether Play-without-closing and open-straight-into-the-game are on). The build's own Azure app ID and the "test mode" wording were removed on 2026-11-18 (`IOS_SIGN_IN.md`).
- **Adding a feature to it (the rule, owner 2026-12-19):** every new untested feature gets an off-by-default switch in the **In testing** section of `DeveloperPage.swift`, with a `Prefs` property, a `launcher.txt` line, a line in `resetLauncherSettings`, and a mention here; never a compile-time constant in `Features.swift` (`dev_options_check.py` fails on one). When a feature has been run on a phone and the owner says so, it moves to its own Settings page.

Not a security boundary: anyone can find it. It only keeps unfinished things out of the normal settings.

**Glass and the 2026-11-12 screenshots.** `GlassStack` no longer wraps its content in a `GlassEffectContainer`: a container merges glass shapes that are within its spacing into one, which pinched the Logs buttons (Share, Copy, trash) and the Marketplace tabs into waisted shapes. Each card and chip now stays its own shape. The Marketplace tab row is a fixed 50 pt band with space below it, so the first card no longer slides under the chips, and the Logs trash button is an explicit circle.

## Updates, bug reports and iPhone Duo (v3.0)

- **Update check** (`Swift/UpdateChecker.swift`). The app asks GitHub Releases (`Hocine123321/iMC-Horizon`, newest 30) when the launcher opens and when it returns to the foreground, at most every 15 minutes, and shows a banner on Play and an **Updates** page (Settings > Updates, About) with each newer release and its "What's new" (the commit list the workflow writes into the release notes). The page has **Check now**, which ignores the 15-minute rest. Only a `v3.N` tag newer than the running build counts; a build from the old numbering (v1 to v67) is older than every v3.N, and a local or `v3.N-dev` build is never told to update. A switch, **Settings > Game > Updates > Check for updates** (`checkUpdates`, default on), stops the automatic check. The only thing sent is the request to api.github.com.
- **How to prepare the files** (`Swift/PrepareGuide.swift`; a button under Import game files on Play and at the top of Game files). The page is not text in the app: it reads `docs/PC_PREPARATION_GUIDE.md` from the repository's main branch (`raw.githubusercontent.com/Hocine123321/iMC-Horizon/main/...`, the only address it ever fetches, 15 s timeout, 256 KB cap, must be UTF-8 Markdown and not an HTML page) every time it opens or is pulled to refresh, so a fix to the guide reaches every build without a release. The last copy that arrived is kept in `prepare-guide.md` in the launcher folder: it shows at once, and stays when the network is down, with a line saying so. With no copy and no network the page says it needs a connection once, with Try again and Open on GitHub. Nothing about the phone or player is sent; the request carries only a User-Agent. v3.0 is never pruned from Releases (it is the iPhone Duo build, see below); a Duo user on v3.0 is still shown newer releases.
- **Report a bug** (`Swift/BugReport.swift`; a small capsule button at the top left of Settings, and a row in About, not a page). Pressing it opens a dialog with two buttons: **Add diagnostics zip** and **Open GitHub only** (plus Cancel). GitHub Issues opens with a short template (build, iOS, device model, whether Play without closing is on). The zip is crash reports, the last 300 KB of each log and the start-up report, with the player's name, the phone's name, emails, UUIDs, IPs, server addresses, tokens and the phone's folder paths replaced by placeholders (`Redactor`), plus a README listing what was removed. Worlds, screenshots, the account file and passwords are never included. The zip is saved in `Documents/Horizon/bug-reports` and shown in the share sheet; GitHub opens when the sheet closes (cancelling the sheet skips the zip, not GitHub). If the zip cannot be made, GitHub opens without it.
- **iPhone Duo (iOS 27 foldable): paused (owner, 2026-12-08).** **v3.0 is the only release that supports iPhone Duo**: it is the only one built with the iOS 27 SDK, which resizes the app with the fold. v3.1 and later are built with the iOS 26 SDK (macOS 26 runner) and run in the small iPhone-sized window on a Duo. The v3.0 build closed instantly on the owner's iPhone 12 (iOS 27.2): apps built with the latest SDK must adopt the UIScene life cycle or iOS 27 fails to launch them, and this app's life cycle is winit's (no scene manifest). A Duo user who stays on v3.0 will be shown v3.1 as an update by the Updates page. Not tested on a Duo. The launcher already reads sizes from the window scene, never `UIScreen.main` (`Swift/SceneGeometry.swift`; the overlay uses `UIWindow(windowScene:)` when a scene exists). The plan that was dropped: adopt UIScene on the iOS 26 SDK first (scene manifest, a scene delegate that attaches winit's windows and forwards the app-delegate lifecycle calls winit relies on), prove it on the iPhone 12, then ship an iOS 27 SDK test IPA, with a CI simulator launch check before release.
- **Touch editor orientation.** In Play-without-closing the overlay window used to answer portrait always, so the editor stayed portrait. `LauncherOrientation.mask` (in `TouchEditor.swift`) now drives both the overlay window and the editor, and the editor turns itself 90 degrees if the scene stays portrait. Tested on the owner's phone (2026-12-08): works.

## The source files (`platform/ios/App`)

| Files | What they do |
|---|---|
| `main.m`, `GameSession` | Entry point and the Play / flag logic; the signed-in profile handed to the engine |
| `Launcher`, `LauncherModel`, `Swift/*` | The window and the SwiftUI launcher (see the table above), and the shared model (game folder, checks, diagnostics list) |
| `LauncherPrefs`, `LauncherTheme` | The saved Marketplace choices; the appearance setting, `launcher.txt` and the window colour |
| `DownloadPlan`, `Downloader`, `DownloadStore`, `DownloadRate` | Downloading Minecraft (`IOS_DOWNLOAD_PLAN.md`) |
| `AccountClient`, `AccountModel`, `AccountStore` | Sign-in (`IOS_SIGN_IN.md`) |
| `FileBrowser` | The file manager's rules |
| `MarketIndex`, `MarketClient`, `MarketFetcher`, `MarketInstaller`, `ModrinthClient` | The Marketplace (`IOS_MARKETPLACE.md`) |
| `Diagnostics`, `CrashReporter`, `SessionLog` | The start-up report and the small readings the check-up uses, crash reports, the session log (`SESSION_LOG.md`) |

