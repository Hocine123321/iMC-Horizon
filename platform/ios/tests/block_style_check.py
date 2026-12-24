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
# The accent is the picked colour pair, as in the glass look: no fixed redstone red (owner, 2026-12-19).
check("Palette.redstone" not in prefs and "blockStyle ? Palette" not in prefs, "AccentLook still pins the Block style to redstone red")
check("Palette.dynamic(hex: colour1)" in prefs and "Palette.deep(hex: colour2)" in prefs, "AccentLook lost the picked colours")
check("Palette.onRedstone" not in look, "a prominent block button still assumes a red fill")
check("Palette.readable(on: brand" in look, "a prominent block button must pick a readable text colour for the accent")
check("static func readable(on" in pal, "Palette.readable(on:scheme:) is missing")
check("replaces the colour theme" not in sett, "the Block style card still says it replaces the colour theme")
# Haptics: a block button clicks when it goes down, like a key, and honours the Haptics switch.
check(re.search(r"static func blockDown\(\) \{\s*guard Prefs\.shared\.haptics else \{ return \}\s*rigid\.impactOccurred", prefs), "Haptics.blockDown must respect the Haptics switch and use a rigid impact")
check("UIImpactFeedbackGenerator(style: .rigid)" in prefs, "Haptics has no rigid generator")
check(re.search(r"\.onChange\(of: configuration\.isPressed\) \{ pressed in\s*if pressed \{ Haptics\.blockDown\(\) \}", look), "BlockButtonStyle does not click on press")
two_param = [f.name for f in SW.glob("*.swift") if re.search(r"\.onChange\(of:[^\n]*\)\s*\{\s*\w+\s*,\s*\w+\s+in", f.read_text())]
check(not two_param, "onChange with two closure parameters needs iOS 17, the app targets 16: " + ", ".join(two_param))
check("A light tap on buttons and tabs." not in sett or "block" in sett.lower().split("a light tap on buttons and tabs.")[1][:120], "the Haptics row does not mention the block buttons")
check("$prefs.blockStyle" in sett, "Settings has no Block style switch")
check("StoneChecker()" in play, "Play hero has no stone texture")

for name in ("Prefs.swift", "Look.swift", "RootView.swift", "Palette.swift", "PlayTab.swift", "SettingsTab.swift"):
    text = re.sub(r'//.*', '', read(name))
    text = re.sub(r'"(?:\\.|[^"\\])*"', '""', text)
    for o, c in ("{}", "()", "[]"):
        check(text.count(o) == text.count(c), f"{name}: unbalanced {o}{c} ({text.count(o)} vs {text.count(c)})")

# The pixel font: file, licence, plist entry and the name AppFont.swift asks for must agree.
fonts = SW.parent / "Fonts"
ttf = fonts / "PixelifySans-Bold.ttf"
check(ttf.is_file() and ttf.read_bytes()[:4] in (b"\x00\x01\x00\x00", b"true"), "PixelifySans-Bold.ttf missing or not a TrueType file")
check((fonts / "PixelifySans-OFL.txt").is_file(), "the font's licence must travel with it")
check("PixelifySans-Bold.ttf" in (SW.parent.parent / "project.yml").read_text() and "UIAppFonts" in (SW.parent.parent / "project.yml").read_text(), "project.yml does not register the font")
check('"PixelifySans-Bold"' in read("AppFont.swift"), "AppFont.swift must use the font's PostScript name")
check("fontChoice = .pixelify" in read("Prefs.swift"), "Block style must pick Pixelify Sans")

if fails:
    print("\n".join("FAIL: " + f for f in fails)); sys.exit(1)
print("block style checks passed")
