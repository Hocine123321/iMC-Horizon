#!/usr/bin/env python3
"""Checks the rules of platform/ios/App/Swift/GameFilesFreshness.swift (the launcher's up-front check of how current the prepared
game files are) and that its two constants still equal the preparer's. A Python copy of the logic: it checks the rules, not the
Swift text, which only CI compiles. The constants are read from both sources, so a bump in horizon-prepare without a bump in the
launcher fails here.

  python3 platform/ios/tests/files_freshness_check.py
"""
import os, re
fails = 0
def check(name, ok, extra=""):
    global fails
    print(("ok   " if ok else "FAIL ") + name + ((" : " + str(extra)) if (extra and not ok) else ""))
    if not ok: fails += 1

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
def read(*p): return open(os.path.join(ROOT, *p)).read()
def grab(text, pattern):
    m = re.search(pattern, text)
    return int(m.group(1)) if m else None

# --- the constants agree with the preparer ---------------------------------------------------------------------------------
lib = read("horizon", "crates", "horizon-prepare", "src", "lib.rs")
check_rs = read("horizon", "crates", "horizon-prepare", "src", "check.rs")
swift = read("platform", "ios", "App", "Swift", "GameFilesFreshness.swift")
features = read("platform", "ios", "App", "Swift", "Features.swift")
SCHEMA = grab(swift, r"static let schema = (\d+)")
OUTPUT = grab(swift, r"static let outputVersion = (\d+)")
MINECRAFT = re.search(r'static let minecraft = "([^"]+)"', features).group(1)
check("the launcher's schema equals SCHEMA in horizon-prepare", SCHEMA is not None and SCHEMA == grab(lib, r"pub const SCHEMA: i64 = (\d+);"), (SCHEMA, grab(lib, r"pub const SCHEMA: i64 = (\d+);")))
check("the launcher's output version equals OUTPUT_VERSION in horizon-prepare", OUTPUT is not None and OUTPUT == grab(lib, r"pub const OUTPUT_VERSION: u32 = (\d+);"), (OUTPUT, grab(lib, r"pub const OUTPUT_VERSION: u32 = (\d+);")))
stamp = re.search(r'pub const STAMP: &str = "([^"]+)";', check_rs).group(1)
check("the stamp file name is the preparer's", f'static let stampName = "{stamp}"' in swift, stamp)

# --- the rules (a copy of GameFilesFreshness.assess) -----------------------------------------------------------------------------
def assess(manifest, stamp):
    outdated, notes, kind = [], [], "current"
    if isinstance(manifest.get("schema"), int):
        if manifest["schema"] != SCHEMA: outdated.append("layout")
    else: outdated.append("no layout number")
    if isinstance(manifest.get("minecraft"), str) and manifest["minecraft"] != MINECRAFT: outdated.append("minecraft")
    made = stamp.get("output_version") if isinstance(stamp, dict) and isinstance(stamp.get("output_version"), int) else None
    if made is not None:
        if made < OUTPUT: outdated.append("older output")
        elif made > OUTPUT: kind = "newer"; notes.append("newer")
    else:
        notes.append("no stamp")
        if not outdated: kind = "unknown"
    if outdated: return "outdated", outdated
    return kind, notes

ok = {"schema": SCHEMA, "minecraft": MINECRAFT}
check("a folder made by this preparer is current and says nothing", assess(ok, {"output_version": OUTPUT}) == ("current", []))
check("an older output version is outdated", assess(ok, {"output_version": OUTPUT - 1}) == ("outdated", ["older output"]))
check("an older layout is outdated", assess({**ok, "schema": SCHEMA - 1}, {"output_version": OUTPUT}) == ("outdated", ["layout"]))
check("a manifest without a layout number is outdated", assess({"minecraft": MINECRAFT}, {"output_version": OUTPUT})[0] == "outdated")
check("another Minecraft version is outdated", assess({**ok, "minecraft": "1.0"}, {"output_version": OUTPUT}) == ("outdated", ["minecraft"]))
check("every difference is named, not only the first", assess({"schema": SCHEMA - 1, "minecraft": "1.0"}, {"output_version": OUTPUT - 2})[1] == ["layout", "minecraft", "older output"])
check("no stamp, otherwise matching, is unknown (cannot tell)", assess(ok, None) == ("unknown", ["no stamp"]))
check("a stamp without a number is the same as no stamp", assess(ok, {"x": 1})[0] == "unknown")
check("no stamp on an older layout is outdated, not unknown", assess({**ok, "schema": SCHEMA - 1}, None)[0] == "outdated")
check("a newer output version is noted and not warned about", assess(ok, {"output_version": OUTPUT + 1}) == ("newer", ["newer"]))
check("only outdated and unknown ask for action", {k: k in ("outdated", "unknown") for k in ("current", "outdated", "unknown", "newer")} == {"current": False, "outdated": True, "unknown": True, "newer": False})

# --- the blanket notice is gone ----------------------------------------------------------------------------------------------
play = read("platform", "ios", "App", "Swift", "PlayTab.swift")
check("the blanket re-prepare notice is gone from the Play tab", "reprepareNotice" not in play and "reprepareCard" not in play)
check("Play asks first while a warning stands", "verify.staleWarning != nil" in play and "confirmPlay = true" in play)

# --- the tables pack and the stale files (plan Task 8) ----------------------------------------------------------------------
pin = read("platform", "ios", "App", "Swift", "TablesPackPin.swift")
check("the pinned pack's output version equals the launcher's, so a newer pack than the stamp reads as out of date",
      grab(pin, r"static let outputVersion = (\d+)") == OUTPUT, (grab(pin, r"static let outputVersion = (\d+)"), OUTPUT))
check("a stamp older than the pinned pack is outdated", assess(ok, {"output_version": grab(pin, r"static let outputVersion = (\d+)") - 1})[0] == "outdated")
check("the stale card offers the on-phone route only when it can run", "TablesPackPin.published && PhoneAssembler.available" in play and "open(.download)" in play)

print("\n" + ("all passed" if not fails else f"{fails} failed"))
raise SystemExit(1 if fails else 0)
