#!/usr/bin/env python3
"""The launcher's factory touch layout and buttons must be the game's own (touch_layout.rs, touch_extras.rs)."""
import pathlib
import re
import sys
import textwrap

ROOT = pathlib.Path(__file__).resolve().parents[3]
INPUT = ROOT / "horizon/crates/horizon-client-input/src"
SWIFT = (ROOT / "platform/ios/App/Swift/ControlsModel.swift").read_text()

layout = (INPUT / "touch_layout.rs").read_text()
rust_layout = layout.split('pub const FACTORY: &str = "\\\n', 1)[1].split('";', 1)[0].strip()
swift_layout = textwrap.dedent(SWIFT.split('static let factoryText = """\n', 1)[1].split('"""', 1)[0]).strip()

extras = (INPUT / "touch_extras.rs").read_text()
rust_extras = re.search(r'pub const FACTORY: &str = "(.*)";', extras).group(1)
swift_extras = re.search(r'static let factoryExtrasText = "(.*)"', SWIFT).group(1)

failed = False
for what, game, launcher in (("layout", rust_layout, swift_layout), ("buttons", rust_extras, swift_extras)):
    if game != launcher:
        print(f"FAIL: the factory {what} differ\n game:\n{game}\n launcher:\n{launcher}")
        failed = True
    else:
        print(f"ok: the factory {what} match")
# The built-in layouts and the menu buttons' places are ported too.
tools = (INPUT / "touch_editor_tools.rs").read_text()
cursor = (INPUT / "touch_cursor.rs").read_text()
rust_names = re.findall(r'"([^"]+)"', re.search(r"pub const BUILT_IN: \[&str; \d+\] = \[(.*?)\];", tools, re.S).group(1))
swift_names = re.findall(r'"([^"]+)"', re.search(r"static let builtIn = \[(.*?)\]", SWIFT).group(1))
rust_menu = [float(re.search(r"pub mod %s \{.*?INSET_Y: f32 = ([0-9.]+);" % m, cursor, re.S).group(1)) for m in ("switch", "shift")]
swift_menu = [float(v) for v in re.findall(r"anchor: \.menu\(([0-9.]+)\)", SWIFT)]
for what, game, launcher in (("built-in layouts", rust_names, swift_names), ("menu button places", rust_menu, swift_menu)):
    if game != launcher:
        print(f"FAIL: the {what} differ: game {game}, launcher {launcher}")
        failed = True
    else:
        print(f"ok: the {what} match")
sys.exit(1 if failed else 0)
