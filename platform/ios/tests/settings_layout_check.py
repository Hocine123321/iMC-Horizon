#!/usr/bin/env python3
"""Where each launcher setting lives (owner, 2026-12-19: some sat in the wrong section). A setting belongs on the page of the
thing it changes: update choices on Updates, the game's frame rate on Game, Marketplace rows on Marketplace, the Minecraft head
on Account, the launcher's own look and feel on Look. Source check; CI compiles the Swift.

  python3 platform/ios/tests/settings_layout_check.py
"""
import os, re
fails = 0
def check(name, ok, extra=""):
    global fails
    print(("ok   " if ok else "FAIL ") + name + ((" : " + str(extra)) if (extra and not ok) else ""))
    if not ok: fails += 1

SW = os.path.join(os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..")), "platform", "ios", "App", "Swift")
def read(n): return open(os.path.join(SW, n)).read()
def struct(text, name):
    m = re.search(r"\nstruct " + name + r"\b.*?(?=\nstruct |\n// MARK|\Z)", text, re.S)
    return m.group(0) if m else ""

settings = read("SettingsTab.swift")
pages = {"look": struct(settings, "LookSettingsPage"), "game": struct(settings, "GameSettingsPage"), "market": struct(settings, "MarketplaceSettingsPage"),
         "update": struct(read("UpdateChecker.swift"), "UpdatePage"), "account": struct(read("AccountPage.swift"), "AccountPage")}
for k, v in pages.items(): check(f"found the {k} page", len(v) > 100)

home = {"$prefs.checkUpdates": "update", "$prefs.includeTestBuilds": "update", "$prefs.highRefresh": "game",
        "$prefs.compactLists": "market", "$prefs.showHead": "account", "$prefs.lightweight": "look", "$prefs.haptics": "look",
        "$prefs.reduceMotion": "look", "$prefs.inProcessPlay": "game", "$prefs.keepAwake": "game"}
for binding, page in home.items():
    where = [k for k, v in pages.items() if binding + ")" in v or binding + "\n" in v or binding + " " in v]
    check(f"{binding} is on the {page} page only", where == [page], where)

check("the Game row no longer promises updates", "Start-up, Play, updates." not in settings)
check("every page that holds a toggle has a section label above it", all("SectionLabel(" in v for k, v in pages.items() if "ToggleRow(" in v))
print("\n" + ("all passed" if not fails else f"{fails} failed"))
raise SystemExit(1 if fails else 0)
