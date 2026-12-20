<div align="center">

# iMC Horizon

**Minecraft: Java Edition, running natively on iPhone.**

A native iOS port of [Horizon](https://playhorizon.dev), the Rust-based Minecraft: Java Edition client,
rendered with wgpu on Metal, wrapped in a SwiftUI launcher built for touch.

[Download the latest IPA](https://github.com/Hocine123321/iMC-Horizon/releases) ·
[Roadmap](docs/IOS_IMPLEMENTATION_ROADMAP.md) ·
[How it works](docs/IOS_DECISIONS_AND_APP_VISION.md)

<img src="docs/media/gameplay/long-gameplay.gif" width="720" alt="45 seconds of gameplay: breaking wood, crafting and walking through the world">

</div>

> **Unofficial.** iMC Horizon is not an official Minecraft product and is not made by, approved by or associated with
> Mojang Studios or Microsoft. It contains no Minecraft code or assets: you need your own copy of Minecraft: Java Edition.

## What it is

Minecraft: Java Edition has never run on iPhone. Existing approaches run the Java game inside a JVM, which on iOS needs
JIT and a debugger attached. iMC Horizon takes a different route, and **playing it needs no JIT and no debugger**: it runs Horizon, a from-scratch Java Edition client
written in Rust, as a native iOS app. No JVM in the game loop, just Rust compiled for `aarch64-apple-ios`, drawing through
Metal, speaking the real Java Edition protocol (Minecraft 26.3, protocol 777).

**Status:** the engine builds, links and runs on a real iPhone (confirmed on device, 2026-11-10). The current work is making
it feel made for iOS. See [Status](#status) for what is and isn't done.

## What it offers

- **Native performance.** The Horizon engine runs as compiled Rust on the phone's CPU, with wgpu on Metal for graphics.
- **A real iOS launcher.** A SwiftUI app with Play, Packs, Controls and Settings tabs, using iOS 26 Liquid Glass where
  available and working back to iOS 16.
- **Touch controls you can edit.** On-screen controls with a full-screen touch editor (snapping, guides, overlap checks)
  and the in-game **iMC Settings** page for touch, cursor and performance options. The launcher's Controls tab edits the same file.
- **Marketplace.** Browse, install, update and remove Horizon content mods (`.hmod`), resource packs and shader packs, and
  Modrinth resource packs (the first tab in Packs, and the default: it is the source Horizon is most compatible with). Native mods are listed and refused on the phone: they need a desktop build.
- **Multiplayer.** Join Java Edition servers, and find LAN worlds hosted on other devices on your network.
- **File manager and Files app support.** Game files live in `Documents/Horizon`, visible in the iOS Files app.
- **Diagnostics and crash reporting.** A built-in check-up (memory, heat, storage, game files, network) and a crash reporter
  that keeps its logs on the phone.
- **Privacy.** Logs stay on the device unless you share them yourself.

## Requirements

- An iPhone with iOS 16 or later. Development and testing so far is on an iPhone 12 (A14).
- Your own copy of Minecraft: Java Edition. The app ships no Minecraft code or assets.

## Install

1. Open [Releases](https://github.com/Hocine123321/iMC-Horizon/releases) and download the newest `iMC-Horizon-v3.N.ipa`.
   The iOS app workflow publishes one when a push to `main` touches its paths and the stack check passes. Versions run v3.0, v3.1, v3.2 and so on, counted up by the workflow (the app's
   version is 3.N.0). Older v1 to v67 tags are from the earlier numbering. The app's **Updates** page shows when a newer one is out, with what's new.
2. Sign and install it with a sideloading tool such as AltStore, SideStore or Sideloadly (the IPA is unsigned).
3. Bring your own prepared Java Edition game files for now (see [`docs/PC_PREPARATION_GUIDE.md`](docs/PC_PREPARATION_GUIDE.md)),
   and put them in the app's folder through the Files app.

## Status

| Area | State |
|---|---|
| Engine on iOS (Rust + wgpu on Metal) | Built |
| SwiftUI launcher (Play, Packs, Controls, Settings), Marketplace, file manager, Diagnostics check-up | Built |
| Touch controls, touch editor (game and launcher), Bedrock-style controls, app lifecycle | Built |
| Play without closing the app | Built, tested, **on by default** (Settings > Game; turn it off if the app fails to launch) |
| Update check (Releases, with what's new), Report a bug (GitHub Issues plus an optional redacted diagnostics zip) | Built |
| Crash reporter | Built |
| Downloading and preparing game files on the phone (no pc) (M8) | **Available** in the launcher: Settings > Download Minecraft (or the Download tile on Play). It downloads the game from Mojang with the account that owns it, fetches the published tables pack (`tables-26.3-o5`, SHA-256 pinned), prepares the game with a Java-free `assemble` (a CI run showed its output equals a Java preparation on real Mojang jars) and checks it, then offers to remove the files it downloaded (Settings > Game > Downloads). You can still import a folder prepared on a computer. |
| Microsoft account sign-in (M9) | Built |
| Performance and iOS polish (M15, M25) | near complete |
| Controllers | Built. A paired Xbox, PlayStation or Switch controller is read with GameController (`ControllerBridge.m`) and played through the engine's pad. Settings are on the Controls tab. |
| Game files check | Built. The prepared folder is checked against its manifest (`GameFilesVerifier.swift`). A start that never reaches "game started" is counted in `start-trouble.txt` and Play suggests verifying. |
| Horizon mods compat | not at the moment |

## Repository layout

| Path | What it is |
|---|---|
| `platform/ios/` | The iOS app: SwiftUI launcher, Objective-C launcher logic, crash reporter, diagnostics, and the XcodeGen project that builds the IPA. |
| `horizon/` | Snapshot of upstream Horizon at `6e51d03` (MIT) plus this port's changes (listed in [`docs/HORIZON_CHANGES.md`](docs/HORIZON_CHANGES.md), with a patch to replay them on a newer upstream). The Rust bridge is `horizon/platform/ios-bridge/`. |
| `fabric-layer/` | A Rust front end that reads Fabric mod jars and reports what they need. It runs no mod code. See [`fabric-layer/README.md`](fabric-layer/README.md) and [`docs/FABRIC_LAYER.md`](docs/FABRIC_LAYER.md). |
| `docs/` | Feasibility report, roadmap, decisions, memory strategy, launcher, Marketplace, sign-in, touch and settings, and on-device evidence. |
| `tools/` | Repo checks: the Horizon diff, the stack-budget check, the public-tree check, the app icon, and `perf_summary.py`. |
| `.github/workflows/` | CI for the port. Upstream's own workflows are kept inert in `horizon/.github/`. |

## Building

Every push to `main` that touches the paths in [`.github/workflows/ios-app.yml`](.github/workflows/ios-app.yml) runs the **iOS app**
workflow on a macOS 26 runner (Xcode 26; **do not** build with the iOS 27 SDK yet): it builds the Rust static library with `cargo build --locked`, generates the Xcode project
with XcodeGen, builds an unsigned `Horizon.app`, checks the startup stack budget, and publishes the IPA under Releases as
*iMC Horizon v3.N* with a "What's new" list of the commits since the last one. The build's channel is the word in [`docs/RELEASE_CHANNEL`](docs/RELEASE_CHANNEL): `alpha` or `beta` publish a prerelease titled *iMC Horizon v3.N (alpha)* / *(beta)* with a warning in its notes, and `stable` publishes a full release (the repository's Latest). A missing or unknown word means `alpha`. Set the file to `stable` only for a tree that has been run on a phone; the launcher offers alpha and beta builds only to someone who turned on Settings > Include beta and alpha builds. To promote a build that is already published, edit its release on GitHub (untick "pre-release", set it as the latest, drop the label from the title). The workflow keeps v3.0 (the only iOS 27 SDK build) and the newest 15 other `v3.N` releases. It is the source of truth for whether the app builds.

On a Mac, the script matches that Rust step (locked release build, device and simulator) and copies each library where `project.yml` looks:

```bash
export IPHONEOS_DEPLOYMENT_TARGET=16.0
platform/ios/scripts/build-rust.sh
cd platform/ios && xcodegen generate && open Horizon.xcodeproj
```

A device-only build, the same flags CI uses for that target:

```bash
export IPHONEOS_DEPLOYMENT_TARGET=16.0
cd horizon && cargo build --locked --release --target aarch64-apple-ios -p horizon-ios-bridge
mkdir -p ../platform/ios/build/rust/device && cp target/aarch64-apple-ios/release/libhorizon_ios_bridge.a ../platform/ios/build/rust/device/
cd ../platform/ios && xcodegen generate && open Horizon.xcodeproj
```

The version stream is 3.x from here on: the workflow reads the highest published `v3.N` tag and publishes `v3.(N+1)`, so nothing is numbered by hand. A local build shows `dev` and `local` in About instead of a release number and commit (`HZ_BUILD_TAG` and `HZ_COMMIT` in `platform/ios/project.yml`).

## Read more

- [`docs/IOS_DECISIONS_AND_APP_VISION.md`](docs/IOS_DECISIONS_AND_APP_VISION.md): the decisions and what is proven.
- [`docs/IOS_IMPLEMENTATION_ROADMAP.md`](docs/IOS_IMPLEMENTATION_ROADMAP.md): every milestone.
- [`docs/LAUNCHER.md`](docs/LAUNCHER.md) and [`docs/IMC_SETTINGS.md`](docs/IMC_SETTINGS.md): the launcher and the settings page.
- [`docs/IOS_CRASH_STACK.md`](docs/IOS_CRASH_STACK.md): the stack overflow that killed the title screen.
- [`docs/CODE_MAP.md`](docs/CODE_MAP.md): where the code lives.
- [`docs/NEXT_STEPS.md`](docs/NEXT_STEPS.md): the working plan.

## Gameplay footage

![Using the inventory and crafting grid to make tools](docs/media/gameplay/inventory-crafting.gif)

![Placing torches to light a cave](docs/media/gameplay/place-torches.gif)

![Mining coal and stone with a pickaxe](docs/media/gameplay/mine-blocks.gif)

## Credits and licence

Built on [Horizon](https://playhorizon.dev) by Ludovic Marie and the Horizon contributors (Note: as of 2026-12-07 horizon github repo is removed).
This port is released under the [MIT licence](LICENSE). `horizon/` keeps its own [MIT licence](horizon/LICENSE) and
[third-party notices](horizon/THIRD_PARTY_NOTICES.md). Horizon's website has since described the upstream project as LGPL;
that is not the licence of the files imported here.

Minecraft is a trademark of Mojang Studios.
