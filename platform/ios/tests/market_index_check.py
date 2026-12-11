#!/usr/bin/env python3
"""Checks the rules of platform/ios/App/MarketIndex.m (the Horizon Marketplace index, M14 step 1). A Python
copy of the logic: it checks the rules, not the Objective-C text, which only CI compiles. Keep both in step.
The rules follow crates/horizon-mods/src/index.rs (schema 1) and are stricter in three places (file host,
image host, no install of a kind the phone cannot use).

  python3 platform/ios/tests/market_index_check.py           offline (small made-up indexes)
  python3 platform/ios/tests/market_index_check.py --live    the signed registry list and GitHub Pages
"""
import base64, copy, hashlib, json, re, sys, urllib.request

FILE_HOST = "https://github.com/horizon-rust/horizon-mods/releases/download/"
IMAGE_HOST = "https://horizon-rust.github.io/horizon-mods/"
MIRROR_BASE = "https://dl.playhorizon.dev/mods"
MIRROR_FILE_HOST = "https://dl.playhorizon.dev/mods/releases/"
MIRROR_IMAGE_HOST = "https://dl.playhorizon.dev/mods/pages/"
PROJECT_PAGE = "https://playhorizon.dev/mods/"
# The signed list is tried first. GitHub Pages is the fallback. The old flat catalogue
# (dl.playhorizon.dev/mods/index.json) answers 404 and is not fetched.
REGISTRY_LIST_URL = "https://dl.playhorizon.dev/dist/registry.json"
PAGES_INDEX_URL = "https://horizon-rust.github.io/horizon-mods/index.json"
LIST_ORIGIN = "https://dl.playhorizon.dev/"
MAX_FILE = 64 << 20
MAX_INDEX = 16 << 20
MAX_LIST = 4 << 20
SCHEMA = 1
EXT = {"mod": "hmod", "native-mod": "hnmod", "modpack": "hpack", "shader": "hshader",
       "resourcepack": "zip", "shaderpack": "zip", "datapack": "zip"}
fails = 0
def check(name, ok, extra=""):
    global fails
    print(("ok   " if ok else "FAIL ") + name + ((" : " + str(extra)) if (extra and not ok) else ""))
    if not ok: fails += 1

def valid_id(s): return re.fullmatch(r"[a-z0-9_]{1,64}", s or "") is not None
def plain_name(s): return bool(s) and len(s) <= 128 and not s.startswith(".") and re.fullmatch(r"[A-Za-z0-9._+-]+", s) is not None
def hex64(s): return isinstance(s, str) and re.fullmatch(r"[0-9a-f]{64}", s) is not None
def nows(s): return re.search(r"\s", s) is None
def release_url(u, host):
    if not isinstance(u, str) or not u.startswith(host) or not nows(u): return False
    parts = u[len(host):].split("/")
    return len(parts) == 2 and all(p and p not in (".", "..") and re.fullmatch(r"[A-Za-z0-9._+%-]+", p) for p in parts)
def registry_file_url(u):
    return release_url(u, FILE_HOST) or release_url(u, MIRROR_FILE_HOST)
def cache_buster(query):
    return re.fullmatch(r"v=[0-9a-f]{8,64}", query or "") is not None
def path_ext(path):
    base = path.rsplit("/", 1)[-1]
    # NSString pathExtension: no dot, or a last component that is only a dotfile, has none.
    if "." not in base or (base.startswith(".") and base.find(".") == base.rfind(".")): return ""
    return base.rsplit(".", 1)[-1].lower()
def image_url(u, host):
    if not isinstance(u, str) or not u.startswith(host) or not nows(u) or len(u) == len(host): return False
    rest = u[len(host):]
    if "\\" in rest or "#" in rest: return False
    path = rest
    if "?" in rest:
        path, query = rest.split("?", 1)
        if "?" in query or not cache_buster(query): return False
    if not path or ".." in path: return False
    return path_ext(path) in ("png", "jpg", "jpeg")
def encode_component(text):
    return "".join(chr(b) if chr(b) in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.@+" else "%%%02X" % b for b in text.encode())
def allowed_base(base):
    if not isinstance(base, str) or not base.startswith(LIST_ORIGIN) or not nows(base): return False
    if any(x in base for x in ("..", "\\", "?", "#", "@")): return False
    return base.count("{tag}") == 1 and base.count("{file}") == 1
def fill_base(base, tag, file):
    return base.replace("{tag}", encode_component(tag)).replace("{file}", encode_component(file))
def registry_pin(data):
    """The index URLs a signed registry list names, or raises Bad. Mirrors pinFromRegistryList."""
    if not data: raise Bad("nothing")
    if len(data) > MAX_LIST: raise Bad("list too big")
    try: env = json.loads(data)
    except Exception: raise Bad("not a list")
    if not isinstance(env, dict): raise Bad("not a list")
    payload, sigs = env.get("payload"), env.get("signatures")
    if not isinstance(payload, str) or not payload or not isinstance(sigs, list) or not (1 <= len(sigs) <= 16): raise Bad("not a list")
    if not all(isinstance(s, str) and s for s in sigs): raise Bad("not a list")
    try: raw = base64.b64decode(payload, validate=True)
    except Exception: raise Bad("not a list")
    if not raw: raise Bad("not a list")
    try: root = json.loads(raw)
    except Exception: raise Bad("not a list")
    if not isinstance(root, dict): raise Bad("not a list")
    fmt = count(root, "format")
    if fmt < 0: raise Bad("not a list")
    if fmt > 2: raise Bad("newer list")
    if fmt != 2: raise Bad("not a list")
    if root.get("role") != "registry": raise Bad("not registry")
    index = root.get("index") if isinstance(root.get("index"), dict) else {}
    sha, size = index.get("sha256"), count(index, "size")
    if not hex64(sha) or size <= 0 or size > MAX_INDEX: raise Bad("pin")
    bases = root.get("bases")
    if not isinstance(bases, list) or not bases: raise Bad("base")
    urls = []
    for b in bases:
        if not allowed_base(b): raise Bad("base")
        urls.append(fill_base(b, "objects", sha))
    return {"urls": urls, "sha256": sha, "size": size}
def matches_pin(data, sha, size):
    return isinstance(data, (bytes, bytearray)) and len(data) == size and hashlib.sha256(data).hexdigest() == sha
def registry_image_url(u):
    return image_url(u, IMAGE_HOST) or image_url(u, MIRROR_IMAGE_HOST)
def mirror_to_schema1(root):
    projects = []
    for m in root.get("mods") or []:
        if not isinstance(m, dict):
            projects.append(m); continue
        pid, ver, fname, sha = m.get("id") or "", m.get("version") or "", m.get("file") or "", m.get("sha256") or ""
        file = {"name": fname, "url": f"{MIRROR_FILE_HOST}{pid}-{ver}/{fname}", "sha256": sha, "size": m.get("size", 0)}
        sig = m.get("signature")
        if isinstance(sig, str) and sig: file["signature"] = sig
        project = {
            "id": pid, "kind": m.get("kind") or "", "name": m.get("name") or "", "license": m.get("license") or "",
            "source": PROJECT_PAGE + pid, "summary": m.get("summary") or "", "description": "",
            "icon": f"{MIRROR_IMAGE_HOST}icons/{pid}.png",
            "authors": m.get("authors") if isinstance(m.get("authors"), list) else [],
            "categories": m.get("categories") if isinstance(m.get("categories"), list) else [],
            "versions": [{"version": ver, "game": m.get("game") or "", "published": m.get("published") or "", "changelog": "",
                          "file": file}],
        }
        key = m.get("key")
        if isinstance(key, str) and key: project["key"] = key
        projects.append(project)
    revoked = [{"id": rid, "reason": "revoked"} for rid in (root.get("skipped_revoked") or []) if isinstance(rid, str) and rid]
    return {"schema": 1, "generated": root.get("generated_at") or "", "projects": projects, "revoked": revoked}
def support(kind):
    return "installable" if kind in ("mod", "resourcepack", "shader") else "needs-desktop" if kind == "native-mod" else "not-yet"
def count(d, k):
    v = d.get(k) if isinstance(d, dict) else None
    if isinstance(v, bool) or not isinstance(v, (int, float)): return -1
    return int(v) if v >= 0 and v == int(v) else -1

class Bad(Exception): pass
def parse(data):
    if not data: raise Bad("nothing")
    if len(data) > MAX_INDEX: raise Bad("too big")
    try: root = json.loads(data)
    except Exception: raise Bad("not json")
    if not isinstance(root, dict): raise Bad("not an index")
    if count(root, "schema") < 0 and isinstance(root.get("mods"), list) and root.get("mirror_base") == MIRROR_BASE:
        root = mirror_to_schema1(root)
    schema = count(root, "schema")
    if schema < 0: raise Bad("not an index")
    if schema > SCHEMA: raise Bad("newer")
    projects = root.get("projects")
    if not isinstance(projects, list): raise Bad("not an index")
    out, ids = [], set()
    for d in projects:
        pid = d.get("id") if isinstance(d, dict) else None
        if not isinstance(pid, str) or not valid_id(pid): raise Bad("id")
        kind, name, lic, src = (d.get(k) for k in ("kind", "name", "license", "source"))
        if not isinstance(kind, str) or not kind: raise Bad(pid + " kind")
        if not (isinstance(name, str) and name.strip() and isinstance(lic, str) and lic.strip()): raise Bad(pid + " name/licence")
        if not (isinstance(src, str) and src.startswith("https://") and len(src) > 8 and nows(src)): raise Bad(pid + " source")
        icon = d.get("icon")
        if isinstance(icon, str):
            if not (icon.startswith("https://") and nows(icon)): raise Bad(pid + " icon")
            icon = icon if registry_image_url(icon) else None
        shots = d.get("screenshots") if isinstance(d.get("screenshots"), list) else []
        if len(shots) > 8: raise Bad(pid + " screenshots")
        ok_shots = []
        for s in shots:
            if not (isinstance(s, str) and s.startswith("https://") and nows(s)): raise Bad(pid + " shot")
            if registry_image_url(s): ok_shots.append(s)
        key = d.get("key") if isinstance(d.get("key"), str) and d.get("key") else None
        versions = d.get("versions")
        if not isinstance(versions, list) or not versions: raise Bad(pid + " no version")
        sup = support(kind); ext = EXT.get(kind); seen = set(); vout = []
        for vd in versions:
            vs = vd.get("version") if isinstance(vd, dict) else None
            if not isinstance(vs, str) or not vs.strip() or vs in seen: raise Bad(pid + " version")
            seen.add(vs)
            f = vd.get("file") if isinstance(vd.get("file"), dict) else {}
            fname, furl, fsha, fsig, fsize = f.get("name"), f.get("url"), f.get("sha256"), f.get("signature"), count(f, "size")
            if not isinstance(fname, str) or not plain_name(fname) or (ext and not fname.endswith("." + ext) and not (kind == "native-mod" and fname.endswith(".hmod"))): raise Bad(pid + " file name")
            if not (isinstance(furl, str) and furl.startswith("https://") and nows(furl)): raise Bad(pid + " file url")
            if sup == "installable" and not registry_file_url(furl): raise Bad(pid + " file host")
            if not hex64(fsha): raise Bad(pid + " sha")
            if fsize <= 0 or fsize > MAX_FILE: raise Bad(pid + " size")
            if key and not fsig: raise Bad(pid + " unsigned but keyed")
            if not key and fsig: raise Bad(pid + " signed but no key")
            vout.append({"version": vs, "game": vd.get("game", ""), "sha": fsha, "file": f})
        if pid in ids: raise Bad(pid + " twice")
        ids.add(pid)
        out.append({"id": pid, "kind": kind, "support": sup, "versions": vout, "icon": icon, "shots": ok_shots, "key": key})
    rev = []
    for r in (root.get("revoked") if isinstance(root.get("revoked"), list) else []):
        rid = r.get("id") if isinstance(r, dict) else None
        if not isinstance(rid, str) or not rid: continue
        sha = r.get("sha256") if isinstance(r.get("sha256"), str) else None
        if sha is not None and not hex64(sha): raise Bad("revoked sha")
        rev.append({"id": rid, "sha": sha, "reason": r.get("reason", "")})
    return {"projects": out, "revoked": rev}

def revocation(ix, pid, sha):
    for r in ix["revoked"]:
        if r["id"] != pid: continue
        if r["sha"] is None: return r
        if sha and r["sha"].lower() == sha.lower(): return r
    return None
def installable_version(ix, p, game):
    for v in p["versions"]:
        if v["game"] == game and not revocation(ix, p["id"], v["sha"]): return v
    return None

H = "a" * 64
def proj(**kw):
    p = {"id": "coords_hud", "kind": "mod", "name": "Coords", "summary": "s", "license": "MIT",
         "source": "https://github.com/x/y", "versions": [{"version": "0.1.0", "game": "26.3", "api": "0.1",
         "file": {"name": "coords_hud-0.1.0.hmod", "url": FILE_HOST + "coords_hud-0.1.0/coords_hud-0.1.0.hmod", "size": 438, "sha256": H}}]}
    p.update(kw); return p
def idx(*projects, **kw):
    d = {"schema": 1, "generated": "2026-11-10T00:00:00Z", "projects": list(projects), "revoked": []}; d.update(kw)
    return json.dumps(d).encode()
def refused(data):
    try: parse(data); return False
    except Bad: return True

def offline():
    ix = parse(idx(proj()))
    check("a plain valid index parses", len(ix["projects"]) == 1 and ix["projects"][0]["support"] == "installable")
    check("schema 2 is refused (update the app)", refused(idx(proj(), schema=2)))
    check("schema 0 and 1 are read", not refused(idx(proj(), schema=0)) and not refused(idx(proj(), schema=1)))
    check("a schema that is a string / bool / fraction is refused", all(refused(idx(proj(), schema=s)) for s in ("1", True, 1.5, -1)))
    check("empty data is refused", refused(b""))
    check("not JSON is refused", refused(b"<html>no</html>"))
    check("JSON that is a list is refused", refused(b"[]"))
    check("no projects key is refused", refused(b'{"schema":1}'))
    check("an index over 16 MiB is refused", refused(b'{"schema":1,"projects":[],"pad":"' + b"x" * (MAX_INDEX + 1) + b'"}'))
    check("unknown fields are ignored", not refused(idx(proj(extra_thing=[1, 2], future=True))))
    check("unknown kind is kept and marked not-yet", parse(idx(proj(kind="world")))["projects"][0]["support"] == "not-yet" if not refused(idx(proj(kind="world"))) else False)

    for bad in ("Coords", "a-b", "", "x" * 65, "a b", "ünï"):
        check("project id refused: %r" % bad[:12], refused(idx(proj(id=bad))))
    check("duplicate project id refused", refused(idx(proj(), proj())))
    check("empty name refused", refused(idx(proj(name="  "))))
    check("empty licence refused", refused(idx(proj(license=""))))
    check("source must be https", refused(idx(proj(source="http://github.com/x/y"))) and refused(idx(proj(source="https://"))))
    check("no versions refused", refused(idx(proj(versions=[]))))
    v = proj()["versions"][0]
    check("repeated version refused", refused(idx(proj(versions=[v, v]))))

    def with_file(**kw):
        p = proj(); p["versions"][0]["file"].update(kw); return idx(p)
    for bad in ("../x.hmod", "a/b.hmod", ".hidden.hmod", "x y.hmod", "x\\y.hmod", "", "a" * 129 + ".hmod"):
        check("file name refused: %r" % bad[:14], refused(with_file(name=bad)))
    check("wrong extension for the kind refused", refused(with_file(name="coords.zip")))
    check("file url must be https", refused(with_file(url="http://github.com/horizon-rust/horizon-mods/releases/download/a/b.hmod")))
    check("an installable kind off the registry host is refused", refused(with_file(url="https://evil.example/coords_hud-0.1.0.hmod")))
    check("the mirror release host is accepted", not refused(with_file(url=MIRROR_FILE_HOST + "additional_lights-3.1.4/additional_lights.hmod", name="additional_lights.hmod")))
    check("a mirror look-alike host is refused", refused(with_file(url="https://dl.playhorizon.dev.evil/mods/releases/a/b.hmod")))
    check("look-alike host refused", refused(with_file(url="https://github.com/horizon-rust/horizon-mods-evil/releases/download/a/b.hmod")))
    check("old ludovic111 host is refused (phone is stricter)", refused(with_file(url="https://github.com/ludovic111/horizon-mods/releases/download/a/b.hmod")))
    check("url with extra path parts refused", refused(with_file(url=FILE_HOST + "a/b/c.hmod")))
    check("url with .. refused", refused(with_file(url=FILE_HOST + "../b.hmod")))
    check("url with a space refused", refused(with_file(url=FILE_HOST + "a/b c.hmod")))
    check("url with a query string refused", refused(with_file(url=FILE_HOST + "a/b.hmod?x=1")))
    for bad in ("A" * 64, "a" * 63, "a" * 65, "g" * 64, ""):
        check("sha256 refused: %r" % bad[:10], refused(with_file(sha256=bad)))
    for bad in (0, -5, MAX_FILE + 1, "438", True, 1.5):
        check("size refused: %r" % (bad,), refused(with_file(size=bad)))
    check("size at the cap is accepted", not refused(with_file(size=MAX_FILE)))
    check("a key without a signature is refused", refused(idx(proj(key="RWQ"))))
    check("a signature without a key is refused", refused(with_file(signature="untrusted comment: x")))
    p = proj(key="RWQ"); p["versions"][0]["file"]["signature"] = "sig"
    check("a key with a signature is accepted", not refused(idx(p)) and parse(idx(p))["projects"][0]["key"] == "RWQ")

    # native mods are listed but never installable; their host is not checked (not installed)
    nm = proj(id="big_native", kind="native-mod"); nm["versions"][0]["file"].update(name="big.hnmod", url="https://example.org/big.hnmod")
    check("a native mod is listed as needs-desktop", parse(idx(nm))["projects"][0]["support"] == "needs-desktop")
    check("a native mod may be a .hmod since the registry's cutover to source packages", not refused(idx(dict(nm, versions=[dict(nm["versions"][0], file=dict(nm["versions"][0]["file"], name="big.hmod"))]))))
    check("a native mod is still not a .zip", refused(idx(dict(nm, versions=[dict(nm["versions"][0], file=dict(nm["versions"][0]["file"], name="big.zip"))]))))
    check("modpack, shaderpack, datapack are not-yet", all(support(k) == "not-yet" for k in ("modpack", "shaderpack", "datapack", "world")))
    check("mod, resourcepack, shader are installable", all(support(k) == "installable" for k in ("mod", "resourcepack", "shader")))

    # images: a foreign icon drops the image, not the project; a non-https one fails
    check("a foreign https icon is dropped, project kept", parse(idx(proj(icon="https://cdn.evil.example/i.png")))["projects"][0]["icon"] is None)
    check("a registry icon is kept", parse(idx(proj(icon=IMAGE_HOST + "icons/coords_hud.png")))["projects"][0]["icon"] == IMAGE_HOST + "icons/coords_hud.png")
    check("a mirror icon is kept", parse(idx(proj(icon=MIRROR_IMAGE_HOST + "icons/additional_lights.png")))["projects"][0]["icon"] == MIRROR_IMAGE_HOST + "icons/additional_lights.png")
    bust = IMAGE_HOST + "icons/coords_hud.png?v=13ccc9337032"
    check("a registry icon with a v= cache buster is kept", parse(idx(proj(icon=bust)))["projects"][0]["icon"] == bust)
    mbust = MIRROR_IMAGE_HOST + "icons/additional_lights.png?v=" + ("ab" * 32)
    check("a mirror icon with a 64-digit v= cache buster is kept", parse(idx(proj(icon=mbust)))["projects"][0]["icon"] == mbust)
    for badq in ("?v=ABCDEF12", "?v=abc", "?v=" + "a" * 7, "?v=" + "a" * 65, "?v=abcdef12&x=1", "?x=1", "?v=abcdef12#z"):
        check("icon query refused: %s" % badq, parse(idx(proj(icon=IMAGE_HOST + "icons/coords_hud.png" + badq)))["projects"][0]["icon"] is None)
    mirror = {"mirror_base": MIRROR_BASE, "generated_at": "2026-12-03", "skipped_revoked": ["twilightforest"], "mods": [{
        "id": "additional_lights", "kind": "mod", "name": "Additional Lights", "license": "MIT", "summary": "lamps",
        "version": "3.1.4", "game": "26.3", "file": "additional_lights.hmod",
        "sha256": "9fc4f2f9e2a259d475202749c269673301da13a9d2ff0cec6346947becaacb83", "size": 262863}]}
    mx = parse(json.dumps(mirror).encode())
    check("the mirror catalogue parses as one installable project", len(mx["projects"]) == 1 and mx["projects"][0]["support"] == "installable" and mx["projects"][0]["versions"][0]["file"]["url"].startswith(MIRROR_FILE_HOST))
    check("a skipped_revoked id revokes that project", revocation(parse(json.dumps(dict(mirror, mods=[dict(mirror["mods"][0], id="twilightforest", file="twilightforest.hmod")], skipped_revoked=["twilightforest"])).encode()), "twilightforest", "a" * 64) is not None)
    # The mirror record is flat. key (the project's minisign public key) and signature (the file's
    # minisign text) have to survive conversion, or a signed mod is installed and recorded as Unsigned.
    signed = dict(mirror, mods=[dict(mirror["mods"][0], key="RWQ", signature="untrusted comment: sig")])
    try:
        sx = parse(json.dumps(signed).encode())
        sf = sx["projects"][0]["versions"][0]["file"]
        kept = sx["projects"][0]["key"] == "RWQ" and sf.get("signature") == "untrusted comment: sig"
    except Bad:
        kept = False
    check("a mirror project keeps its key and its signature", kept)
    check("a mirror key without a signature is refused", refused(json.dumps(dict(mirror, mods=[dict(mirror["mods"][0], key="RWQ")])).encode()))
    check("a mirror signature without a key is refused", refused(json.dumps(dict(mirror, mods=[dict(mirror["mods"][0], signature="untrusted comment: sig")])).encode()))
    check("a non-https icon fails the index", refused(idx(proj(icon="http://x/i.png"))))
    check("icon with .. or a query is dropped", parse(idx(proj(icon=IMAGE_HOST + "../i.png")))["projects"][0]["icon"] is None and parse(idx(proj(icon=IMAGE_HOST + "i.png?x=1")))["projects"][0]["icon"] is None)
    check("an icon that is not png/jpg is dropped", parse(idx(proj(icon=IMAGE_HOST + "icons/x.svg")))["projects"][0]["icon"] is None)
    shots = [IMAGE_HOST + "screenshots/a/%d.png" % i for i in range(8)]
    check("8 screenshots fine, 9 refused", not refused(idx(proj(screenshots=shots))) and refused(idx(proj(screenshots=shots + [shots[0]]))))
    check("foreign screenshots dropped, registry ones kept", parse(idx(proj(screenshots=[shots[0], "https://evil.example/s.png"])))["projects"][0]["shots"] == [shots[0]])

    # revocation
    other = "b" * 64
    rv = [{"id": "coords_hud", "sha256": H, "reason": "bad", "date": "2026-11-01"}]
    ix = parse(idx(proj(), revoked=rv))
    check("a revoked hash is found", revocation(ix, "coords_hud", H) is not None)
    check("another hash of the same project is not revoked", revocation(ix, "coords_hud", other) is None)
    check("revoked hash matches case-insensitively", revocation(ix, "coords_hud", H.upper()) is not None)
    check("a revoked version is not installable", installable_version(ix, ix["projects"][0], "26.3") is None)
    ix = parse(idx(proj(), revoked=[{"id": "coords_hud", "reason": "gone"}]))
    check("a revocation without a hash revokes every version", revocation(ix, "coords_hud", other) is not None and installable_version(ix, ix["projects"][0], "26.3") is None)
    check("a revocation of another project does not touch this one", installable_version(parse(idx(proj(), revoked=[{"id": "zzz", "reason": "x"}])), parse(idx(proj()))["projects"][0], "26.3") is not None)
    check("a revoked entry with a bad hash fails the index", refused(idx(proj(), revoked=[{"id": "a", "sha256": "xyz", "reason": ""}])))
    # newest non-revoked version wins, and the game must match
    p = proj(); v2 = copy.deepcopy(p["versions"][0]); v2["version"] = "0.2.0"; v2["file"]["sha256"] = other
    p["versions"] = [v2, p["versions"][0]]
    ix = parse(idx(p, revoked=[{"id": "coords_hud", "sha256": other, "reason": "bad"}]))
    check("newest version revoked: falls back to the older one", installable_version(ix, ix["projects"][0], "26.3")["version"] == "0.1.0")
    check("no version for another game", installable_version(ix, ix["projects"][0], "27.1") is None)
    ix = parse(idx(p))
    check("newest version first is chosen", installable_version(ix, ix["projects"][0], "26.3")["version"] == "0.2.0")

def envelope(obj, sigs=("c2ln",)):
    payload = base64.b64encode(json.dumps(obj).encode()).decode()
    return json.dumps({"payload": payload, "signatures": list(sigs)}).encode()
def sample_list(**kw):
    d = {"bases": ["https://dl.playhorizon.dev/mods/{tag}/{file}"], "format": 2, "role": "registry",
         "index": {"sha256": "ab" * 32, "size": 100}, "epoch": 1, "seq": 1}
    d.update(kw); return d
def pins():
    pin = registry_pin(envelope(sample_list()))
    sha = "ab" * 32
    check("a signed registry list pins objects/<sha256> on dl.playhorizon.dev", pin["urls"] == ["https://dl.playhorizon.dev/mods/objects/" + sha] and pin["sha256"] == sha and pin["size"] == 100)
    two = sample_list(bases=["https://dl.playhorizon.dev/mods/{tag}/{file}", "https://dl.playhorizon.dev/{tag}/{file}"])
    got = registry_pin(envelope(two))["urls"]
    check("every allowed base is filled, in order", got == ["https://dl.playhorizon.dev/mods/objects/" + sha, "https://dl.playhorizon.dev/objects/" + sha])
    check("one base off the mirror host refuses the list", refused_pin(sample_list(bases=["https://dl.playhorizon.dev/mods/{tag}/{file}", "https://evil.example/{tag}/{file}"])))
    for bad in ("https://dl.playhorizon.dev.evil/mods/{tag}/{file}", "http://dl.playhorizon.dev/mods/{tag}/{file}",
                "https://dl.playhorizon.dev/mods/{tag}/{file}?x=1", "https://dl.playhorizon.dev/mods/../{tag}/{file}",
                "https://user@dl.playhorizon.dev/mods/{tag}/{file}", "https://dl.playhorizon.dev/mods/{tag}",
                "https://dl.playhorizon.dev/mods/{tag}/{tag}/{file}"):
        check("registry base refused: %s" % bad.split("/")[2], refused_pin(sample_list(bases=[bad])))
    check("a releases list is not a registry list", refused_pin(sample_list(role="releases")))
    check("registry list format 3 is newer", refused_pin(sample_list(format=3)))
    check("registry list format 1 is refused", refused_pin(sample_list(format=1)))
    check("a pin that is not lowercase hex is refused", refused_pin(sample_list(index={"sha256": "AB" * 32, "size": 100})))
    check("a pin larger than 16 MiB is refused", refused_pin(sample_list(index={"sha256": sha, "size": MAX_INDEX + 1})))
    check("a zero-size pin is refused", refused_pin(sample_list(index={"sha256": sha, "size": 0})))
    check("an unsigned envelope is refused", refused_pin(sample_list(), sigs=[]))
    check("a list over 4 MiB is refused", refused_pin_bytes(b'{"payload":"' + b"x" * (MAX_LIST + 1) + b'"}'))
    body = b'{"schema":1,"projects":[]}'
    check("bytes match a pin only at that size and SHA-256", matches_pin(body, hashlib.sha256(body).hexdigest(), len(body)) and not matches_pin(body, "ab" * 32, len(body)) and not matches_pin(body, hashlib.sha256(body).hexdigest(), len(body) - 1))
def refused_pin(obj, sigs=("c2ln",)):
    try: registry_pin(envelope(obj, sigs)); return False
    except Bad: return True
def refused_pin_bytes(data):
    try: registry_pin(data); return False
    except Bad: return True

def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": "iMC-Horizon-iOS (github.com/Hocine123321/iMC-Horizon)"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.status, r.read()
def live_index(name, raw, image_host):
    ix = parse(raw)
    n = len(ix["projects"])
    check("live %s: parses (%d projects, %.0f KB)" % (name, n, len(raw) / 1000), n > 100)
    by = {}
    for p in ix["projects"]: by[p["support"]] = by.get(p["support"], 0) + 1
    check("live %s: native mods are needs-desktop and installable kinds are installable" % name, by.get("needs-desktop", 0) > 0 and by.get("installable", 0) > 0, by)
    print("     %s support: %s; revoked entries: %d" % (name, by, len(ix["revoked"])))
    inst = [p for p in ix["projects"] if p["support"] == "installable"]
    check("live %s: every installable file is on a registry release host" % name, all(registry_file_url(v["file"]["url"]) and plain_name(v["file"]["name"]) for p in inst for v in p["versions"]))
    ok_v = [p for p in inst if installable_version(ix, p, "26.3")]
    print("     %s installable on 26.3 after revocations: %d of %d" % (name, len(ok_v), len(inst)))
    check("live %s: at least one installable project has a usable 26.3 version" % name, len(ok_v) > 0)
    root = json.loads(raw)
    kept = all(rp.get("icon") == pp["icon"] and pp["icon"] and registry_image_url(pp["icon"]) and pp["icon"].startswith(image_host) for rp, pp in zip(root["projects"], ix["projects"]))
    check("live %s: every icon is kept, including its ?v= cache buster" % name, kept and any("?v=" in p["icon"] for p in ix["projects"]))
def live():
    status, env = fetch(REGISTRY_LIST_URL)
    pin = registry_pin(env)
    check("live: the signed registry list answers 200 and pins one index", status == 200 and len(pin["urls"]) >= 1 and pin["urls"][0] == "https://dl.playhorizon.dev/mods/objects/" + pin["sha256"])
    status, body = fetch(pin["urls"][0])
    check("live: the pinned index matches its size and SHA-256", status == 200 and matches_pin(body, pin["sha256"], pin["size"]))
    live_index("signed", body, MIRROR_IMAGE_HOST)
    status, pages = fetch(PAGES_INDEX_URL)
    check("live: GitHub Pages answers 200", status == 200)
    live_index("pages", pages, IMAGE_HOST)
    t = json.loads(pages)
    t["projects"][0]["versions"][0]["file"]["sha256"] = t["projects"][0]["versions"][0]["file"]["sha256"].upper()
    check("live: an upper-cased hash in the real index is refused", refused(json.dumps(t).encode()))
    listed = json.loads(base64.b64decode(json.loads(env)["payload"]))
    listed["bases"] = ["https://evil.example/mods/{tag}/{file}"]
    moved = json.dumps({"payload": base64.b64encode(json.dumps(listed).encode()).decode(), "signatures": json.loads(env)["signatures"]}).encode()
    check("live: a registry list whose base is another host is refused", refused_pin_bytes(moved))

# --- MarketClient.m: which copy is trusted --------------------------------------------------------
FRESH = 600
def decide(cached_age, force, attempts):
    """cached_age: seconds since the cache was written, or None for no (valid) cache.
    attempts: sources in order, each ('ok', valid_index_bool) or ('error',). The first valid
    index wins. Returns (source, replaced_cache)."""
    if cached_age is not None and not force and 0 <= cached_age < FRESH: return ("cached", False)
    for net in attempts:
        if net[0] == "ok" and net[1]: return ("fresh", True)
    if cached_age is not None: return ("offline", False)
    return ("error", False)

def client():
    one = lambda net: [net]
    check("cache younger than 10 minutes is used without the network", decide(30, False, one(("ok", True))) == ("cached", False))
    check("cache exactly 10 minutes old is refreshed", decide(600, False, one(("ok", True))) == ("fresh", True))
    check("force refresh skips a young cache", decide(30, True, one(("ok", True))) == ("fresh", True))
    check("a cache dated in the future is not trusted as fresh", decide(-5, False, one(("ok", True))) == ("fresh", True))
    check("no cache and a good answer: fresh, cache written", decide(None, False, one(("ok", True))) == ("fresh", True))
    check("no network with a cache: the old copy, flagged offline, cache untouched", decide(9999, False, one(("error",))) == ("offline", False))
    check("a hostile or broken answer never replaces a good cache", decide(9999, False, one(("ok", False))) == ("offline", False))
    check("no network and no cache is an error", decide(None, False, one(("error",))) == ("error", False))
    check("a broken answer and no cache is an error, nothing written", decide(None, False, one(("ok", False))) == ("error", False))
    check("a good signed list is used without needing the fallback", decide(None, False, [("ok", True), ("error",)]) == ("fresh", True))
    check("the signed list failing still uses a good GitHub Pages index", decide(None, False, [("error",), ("ok", True)]) == ("fresh", True))
    check("a signed list that does not parse falls through to the other source", decide(None, False, [("ok", False), ("ok", True)]) == ("fresh", True))
    check("both sources failing with a cache keeps the cache", decide(9999, False, [("error",), ("error",)]) == ("offline", False))
    check("both sources failing with no cache is an error", decide(None, False, [("error",), ("ok", False)]) == ("error", False))

offline()
pins()
client()
if "--live" in sys.argv: live()
print("\n%s" % ("all checks passed" if not fails else "%d FAILED" % fails))
sys.exit(1 if fails else 0)
