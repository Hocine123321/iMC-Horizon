#!/usr/bin/env python3
"""Downloads the pinned Minecraft version from Mojang into an official-launcher folder layout.

For CI runs that need the player's game files (tables-equivalence.yml): nothing is committed or
hosted. Verifies every file against Mojang's own SHA-1 and the jars against research-lock.json.

  fetch_minecraft_dir.py --lock horizon/research-lock.json --out DIR [--os osx]

Writes DIR/versions/<v>/<v>.json and <v>.jar, DIR/libraries/..., DIR/assets/{indexes,objects}/...
and DIR/server.jar (the pinned server jar, outside the launcher layout).
"""
import argparse
import hashlib
import json
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

MANIFEST = "https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"
OBJECTS = "https://resources.download.minecraft.net/"


def wanted(library, os_name):
    """Whether a version JSON library applies to `os_name` (its rules; osx-arm64 is osx)."""
    rules = library.get("rules")
    if not rules:
        return True
    allowed = False
    for rule in rules:
        if "features" in rule:
            continue
        name = rule.get("os", {}).get("name")
        if name is None or name.split("-")[0] == os_name:
            allowed = rule["action"] == "allow"
    return allowed


def object_path(sha1):
    return f"{sha1[:2]}/{sha1}"


def check_manifest(sha1, lock):
    game = lock["minecraft"]
    if sha1 != game["manifest_sha1"] and sha1 not in game.get("accepted_manifest_sha1", []):
        sys.exit(f"The version JSON Mojang serves ({sha1}) is not one research-lock.json accepts")


def fetch(url, destination, sha1):
    if destination.exists() and hashlib.sha1(destination.read_bytes()).hexdigest() == sha1:
        return
    destination.parent.mkdir(parents=True, exist_ok=True)
    request = urllib.request.Request(url, headers={"User-Agent": "imc-ci/0.1"})
    with urllib.request.urlopen(request, timeout=120) as response:
        data = response.read()
    if hashlib.sha1(data).hexdigest() != sha1:
        sys.exit(f"{url}: checksum differs from Mojang's own ({sha1})")
    destination.write_bytes(data)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    parser.add_argument("--lock", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--os", default="osx")
    args = parser.parse_args()
    lock = json.loads(args.lock.read_text())
    game = lock["minecraft"]
    version = game["version"]
    index = json.load(urllib.request.urlopen(MANIFEST, timeout=120))
    entry = next(v for v in index["versions"] if v["id"] == version)
    check_manifest(entry["sha1"], lock)
    fetch(entry["url"], args.out / "versions" / version / f"{version}.json", entry["sha1"])
    meta = json.loads((args.out / "versions" / version / f"{version}.json").read_text())
    for kind, key, destination in (
        ("client", "client_sha1", args.out / "versions" / version / f"{version}.jar"),
        ("server", "server_sha1", args.out / "server.jar"),
    ):
        download = meta["downloads"][kind]
        if download["sha1"] != game[key]:
            sys.exit(f"{kind} jar: Mojang's SHA-1 {download['sha1']} is not the pinned {game[key]}")
        fetch(download["url"], destination, download["sha1"])
    jobs = []
    for library in meta["libraries"]:
        artifact = library.get("downloads", {}).get("artifact")
        if artifact and wanted(library, args.os):
            jobs.append((artifact["url"], args.out / "libraries" / artifact["path"], artifact["sha1"]))
    asset_index = meta["assetIndex"]
    index_path = args.out / "assets" / "indexes" / f"{asset_index['id']}.json"
    fetch(asset_index["url"], index_path, asset_index["sha1"])
    for obj in json.loads(index_path.read_text())["objects"].values():
        path = object_path(obj["hash"])
        jobs.append((OBJECTS + path, args.out / "assets" / "objects" / path, obj["hash"]))
    with ThreadPoolExecutor(16) as pool:
        list(pool.map(lambda job: fetch(*job), jobs))
    print(f"Fetched {version}: {len(jobs)} libraries and assets into {args.out}")


if __name__ == "__main__":
    main()
