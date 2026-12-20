#!/usr/bin/env python3
"""Freeing the files downloaded from Mojang (owner, 2026-12-19). After the game is downloaded, assembled AND the prepared
folder passes the check, the app offers to remove the download folder (`<root>/minecraft`: jars, libraries, asset objects,
about 1 GB with the sounds that `assemble` copied). It asks first; with less than 5 GB free it removes them without asking.
A switch in Settings (on by default) turns the whole thing off. No Swift compiler here; CI is the compile check.

  python3 platform/ios/tests/free_up_space_check.py
"""
import os, re
fails = 0
def check(name, ok, extra=""):
    global fails
    print(("ok   " if ok else "FAIL ") + name + ((" : " + str(extra)) if (extra and not ok) else ""))
    if not ok: fails += 1

SW = os.path.join(os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..")), "platform", "ios", "App", "Swift")
def read(n):
    p = os.path.join(SW, n)
    return open(p).read() if os.path.exists(p) else ""
prefs, dl, sett, free = read("Prefs.swift"), read("DownloadPage.swift"), read("SettingsTab.swift"), read("FreeUpSpace.swift")

check("FreeUpSpace.swift exists", free != "")
check("the low-space line is 5 GB", re.search(r"lowSpaceBytes: Int64 = 5_000_000_000", free) is not None)
check("the decision is a pure function of the switch and the free space", re.search(r"static func decide\(enabled: Bool, freeBytes: Int64", free) is not None)
check("switch off keeps the files, whatever the space", re.search(r"guard enabled else \{ return \.keep \}", free) is not None)
check("below the line removes without asking; unknown space (0) asks", re.search(r"freeBytes > 0 && freeBytes < lowSpaceBytes\s*\{\s*return \.removeNow", free) is not None and "return .ask" in free)
check("removal targets exactly <root>/minecraft, never a link", 'appendingPathComponent("minecraft")' in free and "isSymbolicLink" in free)
check("removal never touches the prepared resources, worlds or accounts", "resources" not in re.sub(r"//.*", "", free.split("static func remove")[-1]) if "static func remove" in free else False)
check("removal reports the bytes freed", re.search(r"static func remove\(gameFolder: String\) throws -> Int64", free) is not None)

check("the switch is saved, on by default", 'freeUpAfterInstall = LauncherFile.flag("freeUpAfterInstall", default: true)' in prefs and 'LauncherFile.set("freeUpAfterInstall"' in prefs)
check("Reset launcher settings turns it back on", re.search(r"resetLauncherSettings\(\).*?freeUpAfterInstall = true", prefs, re.S) is not None)
check("Settings has the switch in Downloads", re.search(r'SectionLabel\("Downloads"\).*?\$prefs\.freeUpAfterInstall', sett, re.S) is not None)
check("the switch says what it does and the 5 GB rule", "5 GB" in sett and "Free up space after installing" in sett)

# The flow: only after the verification passed, and the decision is made on the free space then.
i_ok = dl.find("guard let report, report.ok")
i_free = dl.find("FreeUpSpace.decide(")
check("DownloadCenter decides only after the prepared files pass the check", 0 < i_ok < i_free, (i_ok, i_free))
check("the decision uses the switch and the free space at that moment", re.search(r"FreeUpSpace\.decide\(enabled: Prefs\.shared\.freeUpAfterInstall,\s*freeBytes: LauncherState\.freeSpace", dl) is not None)
check("it asks: an offer with the size is published for the page", "@Published var offerFree" in dl and "func freeUpNow()" in dl and "func keepMojangFiles()" in dl)
check("the page asks with an alert, with a keep choice", '.alert("Free up' in dl and "keepMojangFiles()" in dl)
check("a removal failure never fails the install (the game is ready)", re.search(r"do \{ freed = try FreeUpSpace\.remove|try\? FreeUpSpace\.remove|catch \{[^}]*freeNote", dl) is not None)
check("a stop or failure before the check removes nothing", dl.count("FreeUpSpace.remove") <= 2 and "FreeUpSpace.remove" not in dl.split("guard let report, report.ok")[0])
check("after removal the page says so and offers Download again", "mojangFilesRemoved" in dl and '"Download again"' in dl)
print("\n" + ("all passed" if not fails else f"{fails} failed"))
raise SystemExit(1 if fails else 0)
