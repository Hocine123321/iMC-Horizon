#!/usr/bin/env python3
"""The on-phone preparation flow (plan Task 7), checked as text: nothing here can compile Swift.

  python3 tests/tables_pack_check.py
"""
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SWIFT = HERE.parent / "App" / "Swift"
RUST = HERE.parents[2] / "horizon" / "crates" / "horizon-prepare" / "src" / "lib.rs"
fails = 0


def check(label, cond):
    global fails
    if not cond:
        fails += 1
    print(("ok   " if cond else "FAIL ") + label)


def read(path):
    return path.read_text() if path.exists() else ""


pin = read(SWIFT / "TablesPackPin.swift")
pack = read(SWIFT / "TablesPack.swift")
page = read(SWIFT / "DownloadPage.swift")
features = read(SWIFT / "Features.swift")
rust = read(RUST)

sha = re.search(r'static let sha256 = "([0-9a-f]*)"', pin)
check("pin has a 64 hex SHA-256", bool(sha) and len(sha.group(1)) == 64)
check("pin is unpublished until a real hash is set", "static var published" in pin and 'String(repeating: "0", count: 64)' in pin)
version = re.search(r'static let version = "([^"]+)"', pin)
game = re.search(r'static let minecraft = "([^"]+)"', features)
check("pin version is the game version", bool(version) and bool(game) and version.group(1) == game.group(1))
output = re.search(r"static let outputVersion = (\d+)", pin)
rust_output = re.search(r"pub const OUTPUT_VERSION: u32 = (\d+);", rust)
check("pin output version is the preparer's OUTPUT_VERSION", bool(output) and bool(rust_output) and output.group(1) == rust_output.group(1))
check("pin url is https", 'static let url = URL(string: "https://' in pin)
import hashlib, os
repo = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
file_name = "tables-%s-o%s.zip" % (version.group(1), output.group(1))
blob = os.path.join(repo, "tables", file_name)
check("the pack is served from the repository (raw.githubusercontent.com .../main/tables/<file>), not from a release", ('static let url = URL(string: "https://raw.githubusercontent.com/Hocine123321/iMC-Horizon/main/tables/' + file_name + '")!') in pin)
check("the committed pack matches the pinned SHA-256", os.path.exists(blob) and hashlib.sha256(open(blob, "rb").read()).hexdigest() == re.search(r'static let sha256 = "([0-9a-f]{64})"', pin).group(1))

check("pack is verified with CryptoKit SHA-256", "import CryptoKit" in pack and "SHA256" in pack)
check("a pack that differs is deleted", "removeItem" in pack and "hashMismatch" in pack)
check("pack is refused unless published", "notPublished" in pack)
for label, needle in [
    ("no space", "Not enough space"),
    ("bad hash", "does not match"),
    ("version mismatch", "another version"),
    ("not published", "not been published"),
]:
    check(f"error text exists: {label}", needle in pack)
check("no ownership text exists", "does not own Minecraft" in page)

ask = page.find("recheck")
begin = page.find("self.begin()")
init = page.find("HZDownloader(root")
check("ownership is asked before any download starts", 0 < ask < begin and ask < init)
check("no override skips the account check", "overrideOn" not in page and "developer-download" not in page)
check("the download needs a signed-in account", "guard HZAccountStore.shared().account() != nil" in page)
check("the pack is fetched only after the game download", page.find("TablesPack.fetch") > page.find("case 4:"))
check("assembling comes before verification", 0 < page.find("PhoneAssembler.run") < page.find("FilesVerification.shared.verified"))
check("ready is announced only after the verification finished", page.find("FilesVerification.shared.verified") < page.find('detail = "The game files are ready."') and "report.ok" in page)
check("a stop during assembling is noticed", page.find("PhoneAssembler.run") < page.find("try Task.checkCancellation()", page.find("PhoneAssembler.run")))
check("a cancelled URLSession counts as a stop, not a failure", "URLError" in page and ".cancelled" in page)
check("a failed ownership check is not reported as not owning", "reachable, owns, problem in" in page and "Could not confirm" in page)
check("a stop cancels the preparation", "prepareTask?.cancel()" in page)
check("the pack file is removed when it is no longer needed", "removeItem" in page)

check("a download that cannot be prepared is never reported as finished", "phase = .done; finish(); Haptics.success() }" not in page and "cannotPrepare" in page)
check("the download is not gated by a feature flag", "gameDownload" not in features and "gameDownload" not in page)
sys.exit(1 if fails else 0)
