#!/usr/bin/env python3
"""Developer options hold every untested feature (owner, 2026-12-19). A feature that is written but not proven on a phone
ships behind a switch on the Developer options page, off by default, saved, and cleared by "Reset launcher settings". The
compile-time `Features` constants that gated such things are gone: a feature that only a rebuild could turn on was invisible
to testers.

  python3 platform/ios/tests/dev_options_check.py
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
check("the download-on-the-phone switch is saved, off by default", 'devGameDownload = LauncherFile.flag("devGameDownload", default: false)' in prefs and 'LauncherFile.set("devGameDownload"' in prefs)
check("Reset launcher settings turns it off", re.search(r"resetLauncherSettings\(\).*?devGameDownload = false", prefs, re.S) is not None)
check("Developer options has the switch, in its own section", 'SectionLabel("In testing")' in dev and "$prefs.devGameDownload" in dev)
check("the switch says why it is there: the pack is unpublished, no phone run yet", "not been run on a phone" in dev)
check("Settings no longer lists the greyed-out download as a promise outside dev mode", "Features.gameDownloadReason" in sett)
check("the rule is written down for contributors", "Developer options" in read("Features.swift"))
print("\n" + ("all passed" if not fails else f"{fails} failed"))
raise SystemExit(1 if fails else 0)
