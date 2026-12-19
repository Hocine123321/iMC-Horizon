---
title: Zero JVM spike (prepare on the phone, Track 2)
summary: Whether HotSpot's Zero interpreter can run horizon-prepare's Java stages within the spec's gate. Not run yet; this note says how to read the result.
---

# Zero JVM spike

Status 2026-12-16: **not run.** The workflow is written (`.github/workflows/zero-jvm-spike.yml`, manual dispatch) but the branch `prepare-on-phone` is not pushed, so no CI run exists. Nothing below is a measurement.

## Why

Zero is OpenJDK's portable bytecode interpreter: no JIT and no generated machine code, so it does not need `MAP_JIT`, which the owner's iPhone 12 refused (`docs/IOS_PREPARE_WITHOUT_JIT.md`, section 1). If it ran the exporters fast enough, mod preparation (which needs Java, because a mod's port is made locally from the player's jars) could work on the phone. The tables pack (Route B) covers vanilla without it.

## What the workflow measures

On a macOS arm64 runner, with upstream `jdk25u` at tag `jdk-25.0.5.0.3-ga` and no iOS patches (so it measures interpreter speed and memory, not iOS risk):

1. Builds Zero (`--with-jvm-variants=zero`, libffi from Homebrew; the headless-only switch is not supported on macOS).
2. Times the whole preparation on it (it compiles the exporters first; `compile-exporters` alone refuses `--prepare`, so it is not a separate step), with a 200 minute cap (`continue-on-error`, so a timeout is a recorded result, not a lost run).

## Gate (from the design)

A few minutes of wall time and under about 1.5 GB of peak memory. A slow or large result on a Mac means not viable on an A14 with 3.6 GB. A pass would still leave the iOS build of Zero (static linking, library validation), which this spike does not test.

## Result

Zero builds (2026-12-19, run 50472269109): `java -version` reports `OpenJDK 64-Bit Zero VM ... interpreted mode`, JDK `25.0.5.0.3-internal`, default max heap 1.75 GB on the runner. It took three CI iterations to build, one over the cap of two (`--enable-headless-only` is refused on macOS; clang's `-Werror` stopped on unused labels in `bytecodeInterpreter.cpp`, so `--disable-warnings-as-errors`). The timed preparation has not completed yet.

| Step | Wall time | Peak memory | Pass |
|---|---|---|---|
| Build Zero | | | |
| exporters + full preparation (one run) | | | |

## Recommendation

None until the table is filled in. The owner decides what follows.

## Run 50499914319 (2026-12-19): fast, but not proven

The whole preparation on Zero finished in about 19 s wall with about 480 MB peak (macOS runner, interpreted mode). The same preparation with Temurin in a fresh copy of the tree, compared file by file, differed in 6 files, so Zero's output is not yet trusted. Which files differ, and whether it is real (an interpreter bug) or an ordering/timestamp difference, is not diagnosed. Next: print a content diff of the differing files in the workflow before drawing any conclusion. Peak memory and time are from the runner, not an A14.
