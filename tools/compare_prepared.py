#!/usr/bin/env python3
"""Compares two prepared Horizon resource folders file by file (SHA-256).

Used to prove that a folder assembled on a phone equals one prepared on a computer, and that two
desktop prepares of the same inputs agree with each other. Exit 0 when they match, 1 with each
difference printed, 2 on a usage error.

--normalise FILE: lines of `<relative path> <dotted.json.key>`; `#` starts a comment. A listed key is
dropped from that JSON file on both sides before comparing. A listed file must still exist on both
sides: the list can hide a value, never a missing file."""
import argparse, hashlib, json, sys
from pathlib import Path


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def read_normalise(path):
    rules = {}
    if path:
        for line in Path(path).read_text().splitlines():
            line = line.split("#", 1)[0].strip()
            if line:
                name, key = line.split(None, 1)
                rules.setdefault(name, []).append(key.strip())
    return rules


def drop(doc, dotted):
    *head, last = dotted.split(".")
    for part in head:
        if not isinstance(doc, dict) or part not in doc:
            return
        doc = doc[part]
    if isinstance(doc, dict):
        doc.pop(last, None)


def fingerprint(path: Path, keys):
    data = path.read_bytes()
    if keys:
        try:
            doc = json.loads(data)
        except ValueError:
            # A file listed for normalising that is not JSON is compared as bytes.
            return digest(data)
        for key in keys:
            drop(doc, key)
        # Key order and layout stay in the comparison: only the listed values are hidden.
        data = json.dumps(doc).encode()
    return digest(data)


def files(root: Path):
    return {p.relative_to(root).as_posix(): p for p in sorted(root.rglob("*")) if p.is_file()}


def compare(a: Path, b: Path, rules):
    left, right = files(a), files(b)
    problems = []
    for name in sorted(left.keys() - right.keys()):
        problems.append(f"only in {a}: {name}")
    for name in sorted(right.keys() - left.keys()):
        problems.append(f"only in {b}: {name}")
    for name in sorted(left.keys() & right.keys()):
        keys = rules.get(name)
        if fingerprint(left[name], keys) != fingerprint(right[name], keys):
            problems.append(f"differs: {name}")
    return problems


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("a", type=Path)
    parser.add_argument("b", type=Path)
    parser.add_argument("--normalise", type=Path)
    args = parser.parse_args(argv)
    for folder in (args.a, args.b):
        if not folder.is_dir():
            print(f"not a folder: {folder}", file=sys.stderr)
            return 2
    problems = compare(args.a, args.b, read_normalise(args.normalise))
    print("\n".join(problems) if problems else "prepared folders match")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
