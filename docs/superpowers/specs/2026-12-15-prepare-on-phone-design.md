---
title: Preparing the game files on the phone (design)
status: awaiting owner approval (open questions answered 2026-12-15)
date: 2026-12-15
---

# Preparing the game files on the phone

## Intent and why
A player with an iPhone and a Minecraft account that owns Java Edition should be able to play without a computer: the launcher downloads the game from Mojang (refused if the account does not own it), prepares Horizon's game folder, and starts. Today the download is written but greyed out, and the only working path is a folder prepared on a PC (`PC_PREPARATION_GUIDE.md`). The owner calls this the most important step for the app.

## Facts this rests on (read 2026-12-15)
- Preparation is partly Rust (copying client assets, sounds, data, the manifest) and partly Java: the exporters and the data generator call Mojang's own code to compute block states, collision, entity/mob facts, command registries, item components and the creative inventory (`horizon-prepare/src/lib.rs`, `steps`, 19 stages).
- The owner's iPhone 12 refused `MAP_JIT` twice and `allow-jit` is stripped (`IOS_PREPARE_WITHOUT_JIT.md`). A JVM with its JIT is out; HotSpot's interpreter also needs generated code, so `-Xint` is out.
- `pack-facts` and `assemble` (upstream issue #1750, "roadmap:prepare-without-java", status not re-read: the fetch tool was rate-limited) do not exist in this checkout after the 2026-12 upstream sync.
- Mods: Horizon's mod pipeline makes ports locally from the player's own jars and never publishes them (`horizon/docs/modpacks.md`, Licences). What a mod "prepare" step needs on the phone is not yet established (see Open questions).

## Goals
1. Vanilla, no computer: download from Mojang, assemble Horizon's resources on the phone, play. Result is the same folder a desktop prepare makes (same `horizon-resources.json`, `schema`, output version), checked file by file against a desktop folder.
2. Find out, cheaply and with numbers, whether a Zero JVM (no generated code) could run the exporters on an A14, because it is the only route that could also serve mods and future Minecraft versions without a published pack.

## Non-goals and anti-goals
- No Mojang file is committed to the repo or hosted by us. The hosted pack holds no Mojang jar, asset, sound, text or class and no file identical to a jar member; it is computed from them, and whether that counts as Mojang's content is a legal question for the owner.
- Not building a JVM into the shipping app on the strength of the spike alone; that is a new decision after the numbers.
- Not rewriting the Java exporters in Rust.
- Failure even if it "works": a pack that contains Mojang material; a prepared folder that differs from a desktop one; the app starting a game from a half-assembled folder.

## Approaches considered
- **A. Keep PC-prepared folders** (today). No work, but fails the goal.
- **B. Tables built once in CI, assembled on the phone.** Matches goal 1; vanilla only; needs the owner's decision to host a derived pack; code to write (`pack-facts`, `assemble`).
- **C. Zero JVM on the phone.** The only route that could cover mods; unproven on iOS (static linking, library validation, speed, memory).
- **D. Ahead-of-time compile the exporters; E. rewrite in Rust.** Rejected (cannot distribute Mojang code; unsound).
- **Chosen by the owner: B for vanilla plus a C spike in parallel ("route 3").** Why: B reaches the goal soonest and is the only no-JVM route someone has shown working; C is the only route with a path to mods and costs a bounded spike to learn.

## Design

### Track 1: vanilla, tables pack + assemble
1. **`pack-facts` (CI, desktop, in `horizon-prepare`).** Runs a normal preparation for a Minecraft version, then writes one archive holding only the Java-computed outputs listed in a fixed allow-list (tables and reports: block/collision/entity/mob facts, registries, item components, creative inventory, data-generator reports). It writes an index with each file's SHA-256 and the preparer's `SCHEMA` and `OUTPUT_VERSION`. A packer test refuses any entry outside the allow-list, and a content scan refuses an entry that equals a file inside the Mojang jars (so no jar, asset or sound can slip in).
2. **`assemble` (phone and desktop, Rust).** Inputs: the player's downloaded client jar, libraries, version JSON and asset store, plus the tables pack. It verifies the pack's SHA-256 and that its minecraft version, `SCHEMA` and `OUTPUT_VERSION` match this build, runs the existing Rust stages (asset copy, sounds, data files), places the tables, and writes the manifest last, so a half-finished folder has no manifest and is not startable.
3. **Check.** `horizon-prepare --check`-style comparison: an assembled folder against a desktop-prepared one, file by file. Done when they are identical (or the differences are explained and accepted). This runs in CI on desktop first, before any phone.
4. **Hosting.** The pack is a GitHub release asset with its SHA-256 in the release notes and, pinned, in the app's research lock. The app downloads it over HTTPS and refuses a hash mismatch. One pack per Minecraft version the app supports (today 26.3). Exact host is the owner's call (see Open questions).
5. **Launcher flow.** Download game (existing M8b; account must own the game, else refuse) -> download tables pack -> assemble with progress and cancel -> verify (existing `GameFilesVerifier`) -> Play. The greyed-out download button is enabled only once assemble passes the check. Failure messages say what failed (no ownership, no space, bad hash, version mismatch) and offer retry; the PC import path stays.
6. **Stale-files check.** The pack's `OUTPUT_VERSION` and `SCHEMA` join the existing freshness rules, so an app update that needs newer tables prompts to re-assemble rather than failing at the title screen.

### Track 2: Zero JVM spike (research, throwaway)
- Build OpenJDK's Zero variant (needs libffi) for macOS arm64 on a CI runner from the same patched tree the iOS runtime recipe uses; run one exporter (block facts) and then the full server lane.
- Record wall time, peak memory and whether it completes. Decision gate with the owner after the numbers: pass (fits an A14 in a few minutes and under about 1.5 GB) means a static iOS link investigation; fail means Track 2 stops and mods stay computer-prepared.
- Nothing from the spike ships; keeping any of it is a new request.

## Constraints
- CI is the only Swift/Obj-C compile check; no dependency or `Cargo.lock` changes without approval (a Zero build needs libffi, a CI-only tool, not an app dependency); no Mojang files in the repo; `horizon/` edits small, iOS-gated and documented in `HORIZON_CHANGES.md` (new `assemble`/`pack-facts` code is mostly new files in `horizon-prepare`, which upstream may also take as a PR).
- Memory: assemble must stay well under the phone's headroom (3.6 GB total, game not running); stream and hash, do not hold the jar in memory.
- The tables pack must stay in step with `SCHEMA`/`OUTPUT_VERSION`; a bump means a new pack.

## Left to the builder
- Pack format (zip vs tar), compression, and the exact allow-list (derive from the stage list; confirm with a desktop run).
- Progress and cancel details, resume of an interrupted assemble, free-space check wording.

## Calls made while writing (check these)
- **Upstream first.** Before writing `pack-facts`/`assemble`, read issue #1750 and any branch it links; if upstream has a format or code, adopt it so it can go upstream as a PR. Only design from scratch if there is nothing.
- **Reproducibility first.** Two desktop prepares of the same inputs must match each other before the assembled-vs-desktop diff means anything. Differences that survive (timestamps, ordering, paths) go in a short normalising list, kept in the check tool; `horizon-resources.json` may differ only in fields the preparer already records per run.
- **Interim distribution.** Until publishing is approved: the pack is a local file or a private release asset, imported into the phone through Files; the Download button stays greyed out for everyone else. Track 1 stops at the Rust tools, the desktop check and the launcher flow built dark behind the greyed button.
- **Ownership check already exists** (`AccountClient.m`, `checkGame:owns:`, Java Edition via `/entitlements/mcstore`); the download flow reuses it.
- **Spike source.** The iOS JDK build is `.github/workflows/java25-ios-build.yml` (patched tree fetched in CI); the Zero spike is a copy of that workflow's macOS leg with the Zero variant and libffi. Effort cap: two CI iterations to get it building; if it will not build by then, stop and report. macOS arm64 numbers are a proxy only: they bound the A14's speed from above (an M-series core is faster) and memory from below, so the gate is read as "if it is slow or large on the Mac, it is not viable on the phone"; passing only earns a static-link investigation, never a ship decision.
- **One version.** 26.3 only. `pack-facts` takes the version as a parameter, no matrix yet.

## Decisions by the owner (2026-12-15)
1. **The data generator's reports go in the pack** (registries, commands, item components), with the rest of the computed tables. Publishing the pack (a GitHub release on this repo) is accepted; the pack still holds no jar, asset, sound or class. The packer's allow-list and its refusal of any entry equal to a jar member stay.
2. **Mods: the owner left the route to me.** My call: treat mod preparation as needing Java until shown otherwise. Mods therefore wait for the Track 2 gate. Vanilla ships first. Any part of a mod's preparation that only reads the mod's own data files is done in Rust on the phone, as a later, separate piece. A mod port is never published (licence rules in `modpacks.md`), so no pack can replace the JVM for mods; if Track 2 fails, mods stay computer-prepared and the app says so plainly.

## Open questions
None.

## #1750 findings (2026-12-15)
Not read. The fetch tool was rate-limited twice and this session has no GitHub API access to `arismoko/horizon`. Until the owner or a later session reads it, `pack-facts` and `assemble` are designed from scratch with the names in the plan. If upstream has a format, renaming is mechanical (the pack is read in one place, `tables::read_index`). Checking #1750 before the first release is a gate, recorded in the plan ledger.
