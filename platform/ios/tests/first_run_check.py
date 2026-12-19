#!/usr/bin/env python3
"""Issue #21 (the app exits at once on a fresh install: "Horizon: registries.json not found", exit 1). The in-process engine
starts at launch, before the launcher is up, so without usable game files it must not start at all: the launcher opens alone
and Play restarts the app. Also, a manifest with no registries.json is not a usable folder. Source checks: CI compiles the
ObjC, this keeps the rule from being edited out.

  python3 platform/ios/tests/first_run_check.py
"""
import os, re
fails = 0
def check(name, ok, extra=""):
    global fails
    print(("ok   " if ok else "FAIL ") + name + ((" : " + str(extra)) if (extra and not ok) else ""))
    if not ok: fails += 1

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
def read(*p): return open(os.path.join(ROOT, *p)).read()
main = read("platform", "ios", "App", "main.m")
model = read("platform", "ios", "App", "LauncherModel.m")

start = main.index("BOOL inProcess = [[HZLauncherModel shared] inProcessPlay];")
tail = main[start:]
demote = re.search(r"if \(inProcess && \[\[HZLauncherModel shared\] checkFiles:[^\n]*\] != HZFilesReady\) \{[^}]*inProcess = NO;", tail, re.S)
check("in-process play is turned off when the game files are not usable", bool(demote))
check("that happens before the engine is told it is in-process", demote is not None and tail.index("inProcess = NO;") < tail.index("HZSetInProcessPlay(YES)"))
check("without in-process play and without a start flag the launcher opens alone", "if (!inProcess && (!startGame ||" in tail and "HorizonRunLauncher(argc, argv)" in tail)

check("registries.json is required, with the engine's own wording of a missing file", "registries.json" in model and "HZFilesDamaged" in model[model.index("registries.json"):])
check("the registries.json test is outside the cached manifest shortcut", model.index("registries.json") > model.index("if (signature) [HZTheme setSetting:signature for:@\"filesOK\"];"))

print("\n" + ("all passed" if not fails else f"{fails} failed"))
raise SystemExit(1 if fails else 0)
