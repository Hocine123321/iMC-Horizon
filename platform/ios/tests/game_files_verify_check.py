#!/usr/bin/env python3
"""Checks the rules of platform/ios/App/Swift/GameFilesVerifier.swift (the launcher's check of the prepared game files) and the
start-trouble bookkeeping of CrashReporter.m. A Python copy of the logic: it checks the rules, not the Swift or Objective-C text,
which only CI compiles.

The owner's rule (2026-12-07): a game file that never got across must be caught. The engine's own test only asks that
horizon-resources.json be valid JSON, so one missing table let the game start and then wait at the title screen. The launcher
verifies the folder against the manifest the preparation wrote, once when the files are first sensed, when a start did not finish
(it stalled, was killed or crashed while loading), and from Diagnostics.

  python3 platform/ios/tests/game_files_verify_check.py
"""
import hashlib, json, os, shutil, tempfile
fails = 0
def check(name, ok, extra=""):
    global fails
    print(("ok   " if ok else "FAIL ") + name + ((" : " + str(extra)) if (extra and not ok) else ""))
    if not ok: fails += 1

NAMED = [("collision_sha256", "cached-collision.nbt"), ("model_states_sha256", "model-states.json"),
         ("facts_sha256", "facts.json"), ("block_tags_sha256", "block-tags.json")]
EXTRAS = ["assets/minecraft/resourcepacks/programmer_art.zip", "assets/minecraft/resourcepacks/high_contrast.zip",
          "assets/minecraft/font/unifont.zip", "assets/pack.mcmeta", "assets/minecraft/sounds.json"]

def plain(n): return bool(n) and "/" not in n and "\\" not in n and not n.startswith(".")

def expected(manifest):
    out = []
    for key, value in manifest.items():
        if key.endswith("_files_sha256") and isinstance(value, dict):
            out += [(f, h.lower()) for f, h in value.items() if plain(f) and isinstance(h, str)]
    out += [(f, manifest[k].lower()) for k, f in NAMED if isinstance(manifest.get(k), str)]
    return sorted(out)

def png(w, h): return b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR" + w.to_bytes(4, "big") + h.to_bytes(4, "big")

def verify(res):
    """(serious, optional) problems as (kind, name)."""
    man = os.path.join(res, "horizon-resources.json")
    if not os.path.exists(man) or os.path.getsize(man) == 0: return [("missing", "horizon-resources.json")], []
    try: manifest = json.load(open(man))
    except Exception: return [("changed", "horizon-resources.json")], []
    serious, optional = [], []
    for f, sha in expected(manifest):
        p = os.path.join(res, f)
        if not os.path.exists(p): serious.append(("missing", f)); continue
        if os.path.getsize(p) == 0: serious.append(("empty", f)); continue
        if hashlib.sha256(open(p, "rb").read()).hexdigest() != sha: serious.append(("changed", f))
    for rel in EXTRAS:
        if not os.path.exists(os.path.join(res, rel)): optional.append(("missing", rel))
    bg = os.path.join(res, "assets/minecraft/textures/gui/title/background")
    sizes, ok = set(), True
    for face in range(6):
        p = os.path.join(bg, f"panorama_{face}.png")
        if not os.path.exists(p): ok = False; break
        head = open(p, "rb").read(24)
        if head[:8] != b"\x89PNG\r\n\x1a\n" or len(head) < 24: ok = False; break
        w, h = int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")
        if w <= 1 or w != h: ok = False; break
        sizes.add(w)
    if not ok or len(sizes) != 1 or not os.path.exists(os.path.join(bg, "panorama_overlay.png")):
        optional.append(("missing", "the title panorama"))
    made = manifest.get("resource_files")
    if isinstance(made, int) and made > 0:
        found = 1 if os.path.exists(os.path.join(res, "pack.png")) else 0
        for folder in ("assets", "data"):
            for _, _, files in os.walk(os.path.join(res, folder)): found += len(files)
        if found + max(50, made // 200) < made: serious.append(("short", f"{made - found} of {made}"))
    return serious, optional

def prepared(root, extras=True, count=200):
    os.makedirs(os.path.join(root, "assets/minecraft/textures/gui/title/background"))
    os.makedirs(os.path.join(root, "data"))
    def write(rel, data):
        os.makedirs(os.path.dirname(os.path.join(root, rel)) or root, exist_ok=True)
        open(os.path.join(root, rel), "wb").write(data)
    tables = {"model-states.json": b'{"a":1}', "facts.json": b'{"b":2}', "block-tags.json": b'{"c":3}',
              "cached-collision.nbt": b"nbt-bytes", "attributes.json": b"{}", "occlusion.nbt": b"occ"}
    for n, d in tables.items(): write(n, d)
    sha = lambda n: hashlib.sha256(tables[n]).hexdigest()
    manifest = {"schema": 7, "minecraft": "26.3", "resource_files": count,
                "model_states_sha256": sha("model-states.json"), "facts_sha256": sha("facts.json"),
                "block_tags_sha256": sha("block-tags.json"), "collision_sha256": sha("cached-collision.nbt"),
                "motion_files_sha256": {"attributes.json": sha("attributes.json")},
                "render_files_sha256": {"occlusion.nbt": sha("occlusion.nbt")}}
    write("horizon-resources.json", json.dumps(manifest).encode())
    for i in range(count): write(f"data/f{i}.json", b"{}")
    if extras:
        for rel in EXTRAS: write(rel, b"x")
        for face in range(6): write(f"assets/minecraft/textures/gui/title/background/panorama_{face}.png", png(4, 4))
        write("assets/minecraft/textures/gui/title/background/panorama_overlay.png", b"o")
    return tables

def fresh(**kw):
    d = tempfile.mkdtemp(); prepared(d, **kw); return d

# --- the manifest's list ----------------------------------------------------------------------------------------------
m = {"schema": 7, "facts_sha256": "AB", "motion_files_sha256": {"a.json": "CD", "../x": "EF", "sub/y": "01"}, "other": {"z": "1"}}
check("the hashes come from the named keys and the *_files_sha256 objects, in lower case",
      expected(m) == [("a.json", "cd"), ("facts.json", "ab")], expected(m))
check("a name that could point out of the folder is not trusted", not plain("../x") and not plain("a/b") and not plain(".hidden") and plain("a.json"))

# --- a complete folder -----------------------------------------------------------------------------------------------
d = fresh()
check("a complete prepared folder passes with nothing to say", verify(d) == ([], []), verify(d))
# --- the case the owner's tester hit: one table did not get across ---------------------------------------------------------
os.remove(os.path.join(d, "block-tags.json"))
s, o = verify(d)
check("one missing table fails the check and is named", s == [("missing", "block-tags.json")], s)
check("the engine's own test (manifest valid, no empty .json) would still have passed",
      json.load(open(os.path.join(d, "horizon-resources.json"))) and all(os.path.getsize(os.path.join(d, n)) > 0 for n in os.listdir(d) if n.endswith(".json")))
open(os.path.join(d, "block-tags.json"), "w").write("")
check("an empty table is its own problem", verify(d)[0] == [("empty", "block-tags.json")], verify(d))
open(os.path.join(d, "block-tags.json"), "w").write('{"c":4}')
check("a table that is not the one prepared (changed or cut short) fails", verify(d)[0] == [("changed", "block-tags.json")], verify(d))
shutil.rmtree(d)

# --- the parts a preparation adds --------------------------------------------------------------------------------------------
d = fresh(extras=False)
s, o = verify(d)
check("the parts a preparation may leave out are noted, and do not fail the check", s == [] and len(o) == len(EXTRAS) + 1, (s, o))
shutil.rmtree(d)
d = fresh()
open(os.path.join(d, "assets/minecraft/textures/gui/title/background/panorama_3.png"), "wb").write(png(1, 1))
check("a placeholder 1x1 panorama face is noted", verify(d)[1] == [("missing", "the title panorama")], verify(d))
open(os.path.join(d, "assets/minecraft/textures/gui/title/background/panorama_3.png"), "wb").write(png(8, 8))
check("faces of different sizes are noted", verify(d)[1] == [("missing", "the title panorama")], verify(d))
shutil.rmtree(d)

# --- how many files ----------------------------------------------------------------------------------------------------------
d = fresh(count=1000)
for i in range(5): os.remove(os.path.join(d, f"data/f{i}.json"))
check("a few files short (a case-folding file system, a one-file gap) are left to the table checks", verify(d)[0] == [], verify(d))
for i in range(5, 400): os.remove(os.path.join(d, f"data/f{i}.json"))
check("a folder that only partly got across is short", [k for k, _ in verify(d)[0]] == ["short"], verify(d))
shutil.rmtree(d)

# --- the manifest itself -----------------------------------------------------------------------------------------------------
d = fresh()
open(os.path.join(d, "horizon-resources.json"), "w").write("not json")
check("a manifest that is not JSON fails", verify(d)[0] == [("changed", "horizon-resources.json")], verify(d))
os.remove(os.path.join(d, "horizon-resources.json"))
check("no manifest fails", verify(d)[0] == [("missing", "horizon-resources.json")], verify(d))
shutil.rmtree(d)

# --- CrashReporter.m: which starts count as not finished --------------------------------------------------------------------------
def loading_step(step): return (step.startswith("set_ui") or step.startswith("finish:")) and step != "finish: game started"
check("only the engine's loading steps are a start in trouble, not the shell's own breadcrumbs",
      loading_step("set_ui: title renderer ready") and loading_step("finish: building the world renderer")
      and not loading_step("main: crash reporter installed") and not loading_step("finish: game started") and not loading_step(""))
def last_breadcrumb(report):
    i = report.rfind("breadcrumb: ")
    return "" if i < 0 else report[i + 12:].split("\n")[0]
check("a report ends on its last breadcrumb line",
      last_breadcrumb("launch\nbreadcrumb: main: x\nbreadcrumb: set_ui: building the title renderer\n=== FATAL SIGNAL") == "set_ui: building the title renderer\n=== FATAL SIGNAL".split("\n")[0])
class Trouble:
    """start-trouble.txt: count, last step, how it ended; a start that reaches 'game started' removes it."""
    def __init__(self): self.count, self.stage, self.how = 0, "", ""
    def note(self, stage, how): self.count, self.stage, self.how = self.count + 1, stage, how
    def crumb(self, step):
        if step == "finish: game started": self.count, self.stage, self.how = 0, "", ""
t = Trouble(); t.note("set_ui: title renderer ready", "stalled"); t.note("set_ui: title renderer ready", "stalled")
check("starts that did not finish are counted in a row", t.count == 2 and t.how == "stalled")
t.crumb("finish: game started")
check("a start that reached 'game started' ends the pattern", t.count == 0)
def stalled(step, seconds_since_first, noted): return loading_step(step) and seconds_since_first >= 20 and not noted
check("sent away while loading after twenty seconds is a stall, sooner is not, and a run counts once",
      stalled("set_ui: title renderer ready", 25, False) and not stalled("set_ui: title renderer ready", 8, False)
      and not stalled("set_ui: title renderer ready", 25, True) and not stalled("finish: game started", 99, False))

print("\nall checks passed" if not fails else f"\n{fails} check(s) FAILED")
raise SystemExit(1 if fails else 0)
