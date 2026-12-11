# The Horizon Marketplace on iOS (M14)

**Update 2026-12-06.** The screen is SwiftUI (`MarketplaceTab.swift`, `MarketDetailPage.swift`, `MarkdownText.swift`). The UIKit files named in the first draft (`LauncherMarketplace.m`, `MarketCells`) are gone. Descriptions are rendered Markdown with an Expand control, and project icons and registry screenshots are loaded. The owner has used Marketplace on the phone (2026-11-12 to 14); there is still no formal walkthrough.

**Update 2026-12-11.** `MarketClient.m` tries two sources, then the cached copy. First is Horizon's signed registry list, `https://dl.playhorizon.dev/dist/registry.json`: its payload names the SHA-256 and size of the index at `https://dl.playhorizon.dev/mods/objects/<sha256>`, and the app checks both before trusting the bytes. The Ed25519 signature on that list is not checked; a base is followed only on `dl.playhorizon.dev`. If that source fails, the app reads `https://horizon-rust.github.io/horizon-mods/index.json` (schema 1; it was 404 earlier in the month and is serving again). `https://dl.playhorizon.dev/mods/index.json` answers 404 and is not fetched. A cached copy of either schema 1 or the older flat catalogue is still accepted. Files from the signed index are `https://dl.playhorizon.dev/mods/releases/<id>-<version>/<name>`; the Pages index still names `https://github.com/horizon-rust/horizon-mods/releases/download/<tag>/<name>`. Both hosts stay on the allow-list. The rules below are what the code implements.

Status (2026-11-10, after v33): **browse, install, update, remove and opt-in Modrinth resource packs are written.** Install (step 3)
downloads a mod, resource pack or shader, checks it, puts it in the game's folder and records it; the project page has
Install / Update / Remove, and the list has an Installed tab. 23 of the registry's 25 non-native projects pass the
phone's install rules today; the other 2 are signed and are refused (see "Not done"). Removing an installed file the registry later takes down
(step 4) and some honest labels (step 5) are not built, see "Not done".

"Marketplace" here means **Horizon's own registry**, `horizon-rust/horizon-mods`, the source of the desktop
launcher's mod browser. If an app of your own organisation was meant, say so.

## What is built

| File | What it does |
|---|---|
| `MarketIndex.m` | Parses and judges `index.json` (schema 1). No network, no UIKit |
| `MarketClient.m` | Fetches the signed registry list, then GitHub Pages, and keeps the last good copy in `Documents/Horizon/marketplace/horizon-index.json`. When both sources fail, the cached copy is used |
| `LauncherPrefs.{h,m}`, `ModrinthClient.{h,m}` | The Settings choices (what is hidden until turned on) and the Modrinth resource pack client |
| `MarketplaceTab.swift`, `MarketDetailPage.swift`, `MarkdownText.swift` | The screen (Packs tab): rows, chips (Resource packs and Installed always; Modrinth, Mods, Shaders and Everything once turned on in Settings), search, and a project page with Install / Update / Remove, a Markdown description and screenshots |
| `MarketInstaller.m` | The install rules and the disk work, no network or UIKit: what is refused, where each kind goes, SHA-256, atomic replace, the `mod-browser.json` record, `horizon-mods.txt`, remove |
| `MarketFetcher.m` | The download: the registry's release address only, redirects only to github.com or `*.githubusercontent.com` (at most 5), cut off at the listed size, 120 s without data |

**What the screen shows.** Name, kind, a plain label (*Works on iPhone*, *Needs a desktop build*, *Not supported
yet*), the summary, and on the page: authors, licence, categories, the newest version for 26.3 and its size, download
and star counts, whether the author signs their files, the source link, the author's description and changelog
exactly as written (rendered as Markdown, with Expand when the text is long), and the registry's reason when a file was taken down.

## Rules, from `crates/horizon-mods/src/index.rs` (read, not remembered)

The parser follows the desktop's: schema higher than 1 is refused with "update the app"; project ids are
`[a-z0-9_]{1,64}` and unique; a name and licence are required; `source` is https; at least one version; versions are
unique; file names are plain (no folder, no leading dot, `[A-Za-z0-9._+-]`, at most 128) and carry the kind's
extension; `sha256` is 64 lowercase hex; size is 1 byte to 64 MiB; a project with a `key` signs every version and a
project without one signs none; unknown fields and unknown kinds are accepted (an unknown kind is "not supported
yet"). **One broken project fails the whole index**, as on the desktop, and the cached copy is used instead.

**Where the phone is stricter, on purpose:**
1. A file of an installable kind must come from `https://github.com/horizon-rust/horizon-mods/releases/download/<tag>/<name>`
   or `https://dl.playhorizon.dev/mods/releases/<tag>/<name>`.
   The desktop also allows the old `ludovic111/horizon-mods` host, Modrinth and CurseForge, and any GitHub release
   asset of a mod's own repository. The phone refuses those.
2. Icons and screenshots load only from `https://horizon-rust.github.io/horizon-mods/` or
   `https://dl.playhorizon.dev/mods/pages/`, as PNG or JPEG, with no `..` or fragment. The only query allowed is
   the registry's cache buster, `?v=` and 8 to 64 lowercase hex digits (every live icon has one). Any other query
   is dropped with the image; the project stays listed.
3. A kind the phone cannot use is listed but never offered: **native mods** (133 of 158 today) change the game's
   source before it is compiled, so they need a desktop build.

**Which copy is trusted** (`MarketClient.m`): a copy under ten minutes old is used without the network; otherwise the
signed registry list is asked, and the index it names is kept only when its size and SHA-256 match the pin. If that
fails (the list, the pin, the download, or the parse), GitHub Pages is asked. What comes back is parsed and checked
**before** it replaces the cache, so a broken or hostile answer cannot overwrite a good copy. When both sources fail,
the old copy is shown and the screen says so and when it was fetched. The error names the address that actually failed.

## Checked

`python3 platform/ios/tests/market_index_check.py` (126 checks offline, 141 with `--live`, counted 2026-12-11): every rule above with accepted and refused
cases, revocation by hash and for a whole project, falling back to the older version when the newest is revoked,
the signed-list pin, and the cache decision table including a fallback from one source to the other.
`--live` reads both sources. The signed list's index was 312 projects (87 installable, 221 desktop-only) and matched the pin's size and SHA-256. GitHub Pages was 324 projects (91 installable). Every installable file is on a registry release host, every icon is kept including its `?v=` cache buster, an upper-case hash is refused, and a registry list whose base is another host is refused. It is a Python copy of the logic; the Objective-C was only
compiled by CI.

## Install (step 3), written 2026-11-10, never run on a phone

Follows `launcher/src/browser/horizon.rs` (`install_version_guarded`) and the game's own `mod_registry.rs`:
- **Where:** a mod to `<home>/horizon-mods/<id>.hmod`, a resource pack to `<home>/resourcepacks/<name>`, a shader to
  `<home>/shaderpacks/<name>`; `<home>` is `Documents/Horizon/home`, the folder the game is started with (`--home`).
- **How:** downloaded to `<home>/mod-browser/downloads/`, then size, SHA-256, "taken down" and the ZIP signature are checked
  before a rename into place (a replace for an update). A bad file is deleted and nothing is recorded.
- **Record:** `<home>/mod-browser.json`, the file the desktop launcher and the game both read. Entries from other sources
  are written back untouched. A mod is turned on in `horizon-mods.txt` as `mod.<id>:true` (the other lines are kept), as on
  the desktop; the game reads mods at start, so it says to restart.
- **Never over a player's own file**, a folder mod of the same id, or a file another install owns.
- **Remove** deletes the file, the record and the `mod.<id>` line. A record that names a file outside the install folders
  is refused, and a planted symlink is removed as a link.
- **Checked:** `python3 platform/ios/tests/market_install_check.py` (73 checks offline, 81 with `--live`, counted 2026-12-11): every refusal, placing, updating,
  removing, and, with `--live` only, a real mod, resource pack and shader downloaded from the pinned index and installed into a temp
  folder, a one-bit-flipped real download refused, and the live index judged (70 passed the phone's install rules; 17 signed projects were refused).
  It is a Python copy of the logic; the Objective-C was only compiled by CI.

## Modrinth resource packs (2026-11-10, never run on a phone)

Checked by `python3 platform/ios/tests/modrinth_check.py` (48 checks offline, 66 with `--live`, which runs the rules over 14 real top packs).

Added at the owner's request, **resource packs only**, behind Settings > Marketplace > Modrinth resource packs (off by
default). Modrinth's mods are Java mods that the desktop ports with a JVM tool, and its shaders are not Horizon's format,
so neither is offered. Follows `launcher/src/browser/modrinth.rs`, `download.rs`, `browser.rs` (`safe_name`, `pick`).

| Step | Rule |
|---|---|
| Search | `api.modrinth.com/v2/search`, facets `project_type:resourcepack` and `versions:26.3`, 30 per page, most downloaded first (or by relevance when you type). 7,136 packs at the time of writing |
| Version | the newest *listed* version whose `game_versions` contains `26.3`, its primary file; an older one is used if the newest fails a rule |
| File | only `https://cdn.modrinth.com/data/<id>/versions/<id>/<name>`; one plain name (the desktop's rule: spaces, `§`, `[ ]`, `+` are fine; `/ \ : * ? " < > |`, a leading dot, a trailing dot or space are not); ends in `.zip`; at most 64 MB |
| Download | redirects only to `cdn.modrinth.com`, cut off at the listed size |
| Check | size, then **SHA-512** (SHA-1 if that is all it lists), then a ZIP whose every path is plain (no leading `/`, no `..`, no `\`) with `pack.mcmeta` at its root, read from the ZIP's directory without unzipping |
| Place | `resourcepacks/<name>`, never over a player's file; recorded in `mod-browser.json` with `"source":"modrinth"` and `"kind":"resource-pack"` |

Not reviewed by Horizon: the install confirmation says so. A pack only works if the game loads it; nothing here has put a
Modrinth pack in the game's list on a phone.

**A bug fixed on the way.** The first install pass recorded a Horizon resource pack as `"kind":"resourcepack"`. The desktop
reads kinds in kebab-case (`"resource-pack"`), so it would have dropped that entry and not seen the pack. Fixed and tested.

## Not done

- **Signatures.** `MarketInstaller` refuses a project when `key` or `signature` is set, because the minisign check is not written. The schema-1 indexes (the signed list and GitHub Pages) include signed projects; those are listed and refused on install. An unsigned project is recorded with verdict `Unsigned`. `schema1FromMirror` copies `key` and `signature` when a cached copy is still the older flat catalogue, so a signed project from that shape is refused the same way.
- **The deep content check.** The desktop runs `index::inspect` after the hash (a mod's manifest against the index, a
  shader pack's own checks, a resource pack's `pack.mcmeta`). The phone checks the ZIP container only. The game checks
  content when it reads it and shows a red reason on a mod it cannot load, so a bad file cannot run silently, but a file
  that passes the hash and is wrong inside would install and then fail in the game.
- **Automatic update checks**, and removing an installed file the registry later takes down (step 4): a project page offers
  Update when a newer version exists and refuses a new install of a taken-down file, but nothing is removed by itself.
- **Shaders are untested on Metal**, and no installed pack has been seen in the game's list. The labels say so.
- **`api_level`**: the desktop skips a version that needs a newer mod API than the game serves. The phone's engine
  level has not been read, so this is not applied yet; a code mod could be offered that the game then refuses to start.
- **The "restart the game" note** after installing a mod, ratings and reporting.
- **A formal phone walkthrough.** The owner has used the Marketplace. The Python checks above were run against the live indexes on 2026-12-11. The Objective-C was not compiled here (no iOS SDK).
- **Registry terms for third-party apps are unverified.** Check them before a public release (roadmap risk).

## Preview row (2026-12-09)

The project page follows an App Store product page (hero, capsule button, Preview row, Details card; reference screenshots from the owner, Apple Arcade). It has a **Preview** row when the project has images or videos. Registry projects: `screenshots` (same host rule as rule 2) and YouTube/Vimeo links in `details`. Modrinth: the project's `gallery`, accepted only as `https://cdn.modrinth.com/data/<id>/images/<name>` (no query, fragment or `..`; featured first, at most 40). Videos are never embedded or fetched: a link row opens the browser (at most 6).

## Updates, sort and filters (2026-12-10)

- A row says **Update** when the installed version differs from the newest installable one (`VersionOrder.isUpdate`: equal is no update; two plain dotted numbers compare numerically and only a bigger newest counts; anything else, a plain mismatch, counts). Registry packs use the loaded index; Modrinth packs are asked one at a time (`newestVersion`) when the Installed tab opens, at most every ten minutes, and a failed lookup marks nothing. **Update all** runs the same install path as the project page, one pack at a time, after the usual confirmation.
- Modrinth search takes a sort (`relevance`, `downloads`, `follows`, `newest`, `updated`; anything else is the default) and one category facet (`[a-z0-9+-]`, at most 32 characters; anything else is dropped). The registry's tabs sort by downloads or name and filter by the categories present on the tab. The sort is kept as `market.sort` in `launcher.txt`; the category is not kept.
- `marketplace/modrinth-meta.json` keeps each installed Modrinth pack's title, icon (CDN host only), summary, author and licence, filled when a pack is installed or seen in a search, so the Installed tab shows them with no network. The install record itself is shared with the desktop launcher and is not changed.
