#!/usr/bin/env python3
"""Block style wiring check (no Swift compiler here; CI is the real compile).

Checks that the optional Block style is off by default, saved and reset, reaches the
environment, and that the shared modifiers branch on it. Also balances braces in the
Swift files it touches."""
import pathlib, re, sys

SW = pathlib.Path(__file__).resolve().parent.parent / "App" / "Swift"
read = lambda n: (SW / n).read_text()
fails = []
def check(ok, msg):
    if not ok: fails.append(msg)

prefs, look, root, pal, play, sett = (read(n) for n in
    ("Prefs.swift", "Look.swift", "RootView.swift", "Palette.swift", "PlayTab.swift", "SettingsTab.swift"))

check('blockStyle = LauncherFile.flag("blockStyle", default: false)' in prefs, "Block style must default to off")
check('LauncherFile.set("blockStyle"' in prefs, "Block style is not saved")
check(re.search(r"resetLauncherSettings\(\).*?blockStyle = false", prefs, re.S), "reset does not turn Block style off")
check("blockStyle = Prefs.shared.blockStyle" in prefs and "p.blockStyle != blockStyle" in prefs, "AccentLook does not follow Block style")
check(".environment(\\.blockStyle, look.blockStyle)" in root, "RootView does not publish Block style")
for needle, where in (("modifier(PrimaryActionModifier())", "primaryAction"), ("modifier(SecondaryActionModifier())", "secondaryAction"),
                      ("modifier(CircleShapeModifier())", "circleShape")):
    check(needle in look, f"{where} is not style-aware")
check(len(re.findall(r"if blockStyle", look)) >= 5, "Look.swift should branch on blockStyle in backdrop, surface, buttons and icon tile")
check("$prefs.blockStyle" in sett, "Settings has no Block style switch")
check("StoneChecker()" in play, "Play hero has no stone texture")

for name in ("Prefs.swift", "Look.swift", "RootView.swift", "Palette.swift", "PlayTab.swift", "SettingsTab.swift"):
    text = re.sub(r'//.*', '', read(name))
    text = re.sub(r'"(?:\\.|[^"\\])*"', '""', text)
    for o, c in ("{}", "()", "[]"):
        check(text.count(o) == text.count(c), f"{name}: unbalanced {o}{c} ({text.count(o)} vs {text.count(c)})")

# The pixel font: file, licence, plist entry and the name Font.pixel asks for must agree.
fonts = SW.parent / "Fonts"
ttf = fonts / "PixelifySans-Bold.ttf"
check(ttf.is_file() and ttf.read_bytes()[:4] in (b"\x00\x01\x00\x00", b"true"), "PixelifySans-Bold.ttf missing or not a TrueType file")
check((fonts / "PixelifySans-OFL.txt").is_file(), "the font's licence must travel with it")
check("PixelifySans-Bold.ttf" in (SW.parent.parent / "project.yml").read_text() and "UIAppFonts" in (SW.parent.parent / "project.yml").read_text(), "project.yml does not register the font")
check('.custom("PixelifySans-Bold"' in look, "Font.pixel must use the font's PostScript name")

if fails:
    print("\n".join("FAIL: " + f for f in fails)); sys.exit(1)
print("block style checks passed")
