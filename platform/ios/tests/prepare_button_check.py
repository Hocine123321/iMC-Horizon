#!/usr/bin/env python3
"""The Download page remembers what is on the phone (owner, 2026-12-20): after a restart it must not offer "Download" for a
game that was already downloaded, and once the files are downloaded but not prepared it offers a separate Prepare button
(the same steps the download runs by itself: tables pack, assemble, check). No Swift compiler here; CI is the compile check.

  python3 platform/ios/tests/prepare_button_check.py
"""
import os, re
fails = 0
def check(name, ok, extra=""):
    global fails
    print(("ok   " if ok else "FAIL ") + name + ((" : " + str(extra)) if (extra and not ok) else ""))
    if not ok: fails += 1
SW = os.path.join(os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..")), "platform", "ios", "App", "Swift")
def read(n):
    p = os.path.join(SW, n)
    return open(p).read() if os.path.exists(p) else ""
dg, page, free = read("DownloadedGame.swift"), read("DownloadPage.swift"), read("FreeUpSpace.swift")

check("DownloadedGame.swift exists", dg != "")
check("a finished download leaves a marker in the download folder", re.search(r"static func markDone\(gameFolder: String, version: String\)", dg) and "markerName" in dg)
check("the marker goes with the folder when the files are freed", "gameFolder" in dg and "appendingPathComponent(markerName" in dg)
check("a download from before the marker existed is still recognised (both jars and an asset index)", re.search(r'versions/\\\(version\)/\\\(version\)\.jar', dg) and "-server.jar" in dg and "assets/indexes" in dg)
check("the test is a pure function of a folder", re.search(r"static func isDownloaded\(gameFolder: String, version: String\) -> Bool", dg))

check("the centre knows what is on the phone", "@Published var downloaded" in page and "@Published var prepared" in page and "func refreshState()" in page)
check("prepared means the launcher's own files check passes", re.search(r"refreshState\(\).*?checkFiles\(&problem\) == \.ready", page, re.S) is not None)
check("the state is read when the page opens (a restart)", re.search(r"\.onAppear \{[^}]*d\.refreshState\(\)", page) is not None)
check("a finished download is marked before preparing starts", (lambda c: "DownloadedGame.markDone" in c and c.find("DownloadedGame.markDone") < c.find("prepare()"))(page.split("case 4:")[1].split("case 5:")[0]))
check("a Prepare button exists, shown only when downloaded, not prepared and idle", "var canPrepare: Bool" in page and re.search(r"canPrepare:\s*Bool \{[^}]*downloaded && !prepared && !busy", page) is not None and '"Prepare"' in page)
check("the button runs prepareNow, which reuses the same prepare steps", "func prepareNow()" in page and "prepare()" in page.split("func prepareNow()")[-1].split("\n    var busy")[0])
check("preparing files already on the phone does not ask Microsoft again", "func prepareNow()" in page and "recheck" not in page.split("func prepareNow()")[-1].split("\n    var busy")[0])
check("the page says the game is ready instead of offering Download when it is", "The game files are ready" in page and re.search(r"case \.idle:[^\n]*\n?[^\n]*prepared", page) is not None)
check("Download is worded 'Download again' once files are here", '"Download again"' in page and re.search(r"downloaded \|\| .*prepared|prepared \|\| .*downloaded", page) is not None)
check("preparing sets prepared; freeing the files clears downloaded", "prepared = true" in page and "downloaded = false" in page)
check("a failed or stopped preparation keeps the Prepare button", "refreshState()" in page.split("} catch {")[1].split("private func")[0] if "} catch {" in page else False)
print("\n" + ("all passed" if not fails else f"{fails} failed"))
raise SystemExit(1 if fails else 0)
