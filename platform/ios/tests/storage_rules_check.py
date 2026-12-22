#!/usr/bin/env python3
"""Checks which part of the Storage page a file counts under (StorageKind.of in App/Swift/StoragePage.swift).
A Python copy of the rule: it checks the rule, not the Swift text, which only CI compiles.

  python3 platform/ios/tests/storage_rules_check.py
"""
import sys

HOME = {"saves": "worlds", "resourcepacks": "resourcePacks", "shaderpacks": "shaderPacks", "horizon-mods": "mods",
        "mods": "mods", "screenshots": "screenshots", "logs": "logs", "crash-reports": "logs"}

def of(path):
    parts = [p for p in path.split("/") if p]
    if not parts: return "other"
    first = parts[0]
    if first in ("resources", "resources.importing"): return "gameFiles"
    if first in ("minecraft", "prepare"): return "download"
    if first in ("runs", "bug-reports"): return "logs"
    if first == "marketplace": return "cache"
    if first == "home": return HOME.get(parts[1], "other") if len(parts) > 1 else "other"
    report = first.startswith("session-log") or first.startswith("crash") or first in (
        "diagnostics.txt", "start-trouble.txt", "verify-report.json")
    return "logs" if len(parts) == 1 and report else "other"

fails = 0
for path, want in [
    ("resources/assets/minecraft/sounds/a.ogg", "gameFiles"), ("minecraft/assets/objects/ab/abc", "download"),
    ("home/saves/World/region/r.0.0.mca", "worlds"), ("home/resourcepacks/x.zip", "resourcePacks"),
    ("home/shaderpacks/x.zip", "shaderPacks"), ("home/horizon-mods/a.hmod", "mods"), ("home/screenshots/a.png", "screenshots"),
    ("home/logs/latest.log", "logs"), ("runs/2026/game.log", "logs"), ("session-log.csv", "logs"), ("crash.txt", "logs"),
    ("marketplace/index.json", "cache"), ("home/options.txt", "other"), ("home", "other"), ("launcher.txt", "other"),
    ("home/saves-backup/a", "other"), ("account.txt", "other"),
]:
    got = of(path)
    if got != want: fails += 1
    print(("ok   " if got == want else "FAIL ") + path + " -> " + got)
sys.exit(1 if fails else 0)
