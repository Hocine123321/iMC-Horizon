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
sys.exit(1 if failed else 0)
