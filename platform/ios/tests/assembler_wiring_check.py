#!/usr/bin/env python3
"""The on-phone assemble entry (plan Task 6), checked as text: Rust, Objective-C and Swift only meet on CI.

  python3 tests/assembler_wiring_check.py
"""
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
APP = HERE.parent / "App"
BRIDGE = HERE.parents[2] / "horizon" / "platform" / "ios-bridge"
fails = 0


def check(label, cond):
    global fails
    if not cond:
        fails += 1
    print(("ok   " if cond else "FAIL ") + label)


def read(path):
    return path.read_text() if path.exists() else ""


lib = read(BRIDGE / "src" / "lib.rs")
cargo = read(BRIDGE / "Cargo.toml")
header = read(APP / "Assembler.h")
impl = read(APP / "Assembler.m")
bridging = read(APP / "HorizonApp-Bridging-Header.h")
swift = read(APP / "Swift" / "TablesPack.swift")


def rust_params(name):
    m = re.search(r'pub unsafe extern "C" fn ' + name + r"\((.*?)\) -> bool", lib, re.S)
    return len([p for p in m.group(1).split(",") if p.strip()]) if m else None


def c_params(name):
    m = re.search(r"extern bool " + name + r"\((.*?)\);", impl, re.S)
    return len([p for p in m.group(1).split(",") if p.strip()]) if m else None


check("the bridge depends on horizon-prepare", 'horizon-prepare = { path = "../../crates/horizon-prepare" }' in cargo)
check("horizon_ios_assemble is defined in the bridge", rust_params("horizon_ios_assemble") is not None)
check("Assembler.m declares it with the same number of arguments", rust_params("horizon_ios_assemble") == c_params("horizon_ios_assemble") and c_params("horizon_ios_assemble") is not None)
check("the cancel entry is defined and used", "pub extern \"C\" fn horizon_ios_assemble_cancel()" in lib and "horizon_ios_assemble_cancel()" in impl)
check("no panic crosses the boundary", "catch_unwind" in lib)
check("the error text is copied with room checked", "write_c_string(&reason, error, error_cap)" in lib)
check("HZAssembler is declared with assemble and cancel", "@interface HZAssembler" in header and "+ (void)assembleWithRoot:" in header and "+ (void)cancel;" in header)
check("HZAssembler is implemented", "@implementation HZAssembler" in impl)
check("the work runs off the main thread and completes on it", "dispatch_get_global_queue" in impl and "dispatch_async(dispatch_get_main_queue()" in impl)
check("only one assemble runs at a time", "sRunning" in impl)
check("Swift can see HZAssembler", '#import "Assembler.h"' in bridging)
check("PhoneAssembler calls HZAssembler", "HZAssembler.assemble" in swift and "HZAssembler.cancel" in swift)
check("a Swift stop reaches the Rust cancel", "withTaskCancellationHandler" in swift)
sys.exit(1 if fails else 0)
