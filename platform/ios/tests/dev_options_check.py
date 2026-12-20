#!/usr/bin/env python3
"""Developer options hold every untested feature (owner, 2026-12-19). A feature that is written but not proven on a phone
ships behind a switch on the Developer options page, off by default, saved, and cleared by "Reset launcher settings". The
compile-time `Features` constants that gated such things are gone: a feature that only a rebuild could turn on was invisible
to testers.

  python3 platform/ios/tests/dev_options_check.py

Update 2026-12-20: the download on the phone left Developer options (tables pack published, owner's decision), so the section is
empty until the next untested feature arrives.
"""
import os, re
fails = 0
def check(name, ok, extra=""):
    global fails
    print(("ok   " if ok else "FAIL ") + name + ((" : " + str(extra)) if (extra and not ok) else ""))
    if not ok: fails += 1

SW = os.path.join(os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..")), "platform", "ios", "App", "Swift")
def read(n): return open(os.path.join(SW, n)).read()
prefs, dev, feats, sett = read("Prefs.swift"), read("DeveloperPage.swift"), read("Features.swift"), read("SettingsTab.swift")

check("no feature is switched by a compile-time `static let ... = false`", not re.search(r"static let \w+ = false", feats), re.findall(r"static let \w+ = false", feats))
check("the download on the phone is a normal feature now: no switch, no Features gate", "devGameDownload" not in prefs and "devGameDownload" not in dev and "gameDownload" not in feats and "gameDownload" not in sett)
check("nothing about the download says it is in testing or not available", not re.search(r"not been run on a phone|Not available yet|not available yet|Not available\b", dev + sett + feats + read("PlayTab.swift") + read("DownloadPage.swift")))
check("Developer options keeps its In testing section for the next untested feature", 'SectionLabel("In testing")' in dev and "Nothing is in testing right now" in dev)
check("Settings always links to the download", "link(.download" in sett and "Features." not in sett.split("link(.download")[0].split("GlassGroup {")[-1])
check("the rule is written down for contributors", "Developer options" in feats and "In testing" in feats)
print("\n" + ("all passed" if not fails else f"{fails} failed"))
raise SystemExit(1 if fails else 0)
