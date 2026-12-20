//! The tables pack (`horizon-prepare pack-facts`): only what the Java exporters and the data
//! generator compute, packed so a phone with no JVM can assemble a game folder from it.
//!
//! The pack holds no Mojang jar, class or asset (it is computed from them; whether that counts as Mojang's content is a legal
//! question for the owner, not a technical one): client assets (`assets/`, `pack.png`) are never packed, a
//! file that `assemble`'s own Rust stages regenerate from the player's jars (the `derived` folder:
//! the data and sounds copied from the jars and asset store, the worldgen bundle) is left out, and
//! any other file that equals a jar member is an error, so a copy of a jar file cannot slip in
//! under another name. The desktop manifest travels as a template (`TEMPLATE`).

use crate::pyjson::{self, Value};
use crate::{open_zip, sha256_hex, zip_bytes, OUTPUT_VERSION, SCHEMA, STAMP};
use std::collections::HashSet;
use std::fs;
use std::io::Write;
use std::path::Path;

/// The pack's first entry: what it holds and which build it is for.
pub const INDEX: &str = "tables-index.json";

/// The desktop's `horizon-resources.json`, kept in the pack so the assembled folder's manifest
/// has the same keys in the same order, with the Java stages' exporter hashes.
pub const TEMPLATE: &str = "horizon-resources.template.json";

/// A computed file shorter than this is never compared with the jars: a few bytes (`{}`, `[]`)
/// carry nobody's work, and many files in a game folder are that short.
const COMPARE_FROM: usize = 32;

/// What `tables-index.json` records: the Minecraft version, the preparer's `SCHEMA` and
/// `OUTPUT_VERSION` the tables were made with, and every packed file with its SHA-256.
#[derive(Debug, Clone, PartialEq)]
pub struct TablesIndex {
    pub minecraft: String,
    pub schema: i64,
    pub output_version: u32,
    pub files: Vec<(String, String)>,
}

/// A relative path made of plain components: no `..`, not absolute, no backslash, no empty part.
pub(crate) fn safe_relative(name: &str) -> bool {
    !name.is_empty()
        && !name.starts_with('/')
        && !name.contains('\\')
        && name
            .split('/')
            .all(|part| !part.is_empty() && part != "." && part != "..")
}

fn walk(dir: &Path, base: &Path, out: &mut Vec<String>) -> Result<(), String> {
    for entry in fs::read_dir(dir).map_err(|e| format!("{}: {e}", dir.display()))? {
        let path = entry.map_err(|e| e.to_string())?.path();
        if path.is_dir() {
            walk(&path, base, out)?;
        } else {
            let relative = path
                .strip_prefix(base)
                .unwrap()
                .to_string_lossy()
                .replace('\\', "/");
            out.push(relative);
        }
    }
    Ok(())
}

/// The set of every jar member's SHA-256.
fn jar_hashes(jars: &[&Path]) -> Result<HashSet<String>, String> {
    let mut all = HashSet::new();
    for jar in jars {
        let mut archive = open_zip(jar)?;
        for name in crate::zip_names(&archive)? {
            if name.ends_with('/') {
                continue;
            }
            let hash = sha256_hex(&zip_bytes(&mut archive, &name)?);
            all.insert(hash);
        }
    }
    Ok(all)
}

/// Packs the computed files of a prepared folder into `out` (a zip with `tables-index.json`
/// first). `derived` is the folder `assemble`'s Rust stages make from the same jars; `jars` are
/// the pinned client and server jars the folder was prepared from.
pub fn pack_facts(
    resources: &Path,
    derived: &Path,
    jars: &[&Path],
    minecraft: &str,
    out: &Path,
) -> Result<TablesIndex, String> {
    let all = jar_hashes(jars)?;
    let mut names = Vec::new();
    walk(resources, resources, &mut names)?;
    names.sort();
    let mut files = Vec::new();
    let mut data = Vec::new();
    for name in names {
        if name.starts_with("assets/")
            || name.starts_with("sounds/")
            || name == "asset-index.json"
            || name == crate::LOCK
            || name == "pack.png"
            || name == "horizon-resources.json"
            || name == STAMP
        {
            continue;
        }
        if !safe_relative(&name) {
            return Err(format!("{name}: not a plain relative path"));
        }
        let bytes = fs::read(resources.join(&name)).map_err(|e| format!("{name}: {e}"))?;
        let hash = sha256_hex(&bytes);
        let regenerated = fs::read(derived.join(&name)).is_ok_and(|b| sha256_hex(&b) == hash);
        if regenerated {
            continue;
        }
        if bytes.len() >= COMPARE_FROM && all.contains(&hash) {
            return Err(format!(
                "{name} is a copy of a jar member; the tables pack never holds a copy of a Mojang file"
            ));
        }
        files.push((name, hash));
        data.push(bytes);
    }
    let manifest = fs::read(resources.join("horizon-resources.json"))
        .map_err(|e| format!("horizon-resources.json: {e}"))?;
    files.push((TEMPLATE.to_string(), sha256_hex(&manifest)));
    data.push(manifest);
    let index = TablesIndex {
        minecraft: minecraft.to_string(),
        schema: SCHEMA,
        output_version: OUTPUT_VERSION,
        files,
    };
    let mut zip =
        zip::ZipWriter::new(fs::File::create(out).map_err(|e| format!("{}: {e}", out.display()))?);
    let options = zip::write::SimpleFileOptions::default()
        .compression_method(zip::CompressionMethod::Deflated);
    zip.start_file(INDEX, options).map_err(|e| e.to_string())?;
    zip.write_all(index_json(&index).as_bytes())
        .map_err(|e| e.to_string())?;
    for ((name, _), bytes) in index.files.iter().zip(&data) {
        zip.start_file(name.as_str(), options)
            .map_err(|e| e.to_string())?;
        zip.write_all(bytes).map_err(|e| e.to_string())?;
    }
    zip.finish().map_err(|e| e.to_string())?;
    Ok(index)
}

fn index_json(index: &TablesIndex) -> String {
    let files = index
        .files
        .iter()
        .map(|(n, h)| (n.clone(), Value::str(h.clone())))
        .collect();
    let value = Value::Object(vec![
        ("minecraft".into(), Value::str(index.minecraft.clone())),
        ("schema".into(), Value::Int(index.schema.to_string())),
        (
            "output_version".into(),
            Value::Int(index.output_version.to_string()),
        ),
        ("files".into(), Value::Object(files)),
    ]);
    pyjson::dumps(&value, &pyjson::INDENT2) + "\n"
}

/// Reads a pack's index and checks that every file it names is in the pack with the recorded
/// SHA-256, that no other file is, and that every path is plain. Nothing is written.
pub fn read_index(pack: &Path) -> Result<TablesIndex, String> {
    let mut archive = open_zip(pack)?;
    let text =
        String::from_utf8(zip_bytes(&mut archive, INDEX)?).map_err(|e| format!("{INDEX}: {e}"))?;
    let doc = pyjson::loads(&text)?;
    let text_of = |key: &str| {
        doc.get(key)
            .and_then(Value::as_str)
            .map(str::to_string)
            .ok_or(format!("{INDEX}: no {key}"))
    };
    let number = |key: &str| {
        doc.get(key)
            .and_then(Value::as_i64)
            .ok_or(format!("{INDEX}: no {key}"))
    };
    let listed = doc
        .get("files")
        .and_then(Value::as_object)
        .ok_or(format!("{INDEX}: no files"))?;
    let mut files = Vec::new();
    for (name, hash) in listed {
        if !safe_relative(name) {
            return Err(format!("{INDEX}: {name} is not a plain relative path"));
        }
        files.push((
            name.clone(),
            hash.as_str()
                .ok_or(format!("{INDEX}: {name} has no hash"))?
                .to_string(),
        ));
    }
    for (name, hash) in &files {
        let bytes = zip_bytes(&mut archive, name)?;
        if &sha256_hex(&bytes) != hash {
            return Err(format!("{name} does not match the pack's index"));
        }
    }
    if archive.len() != files.len() + 1 {
        return Err("the pack holds files its index does not list".into());
    }
    Ok(TablesIndex {
        minecraft: text_of("minecraft")?,
        schema: number("schema")?,
        output_version: number("output_version")? as u32,
        files,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    fn scratch(name: &str) -> std::path::PathBuf {
        let dir =
            std::env::temp_dir().join(format!("horizon-tables-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn write_zip(path: &Path, entries: &[(&str, &[u8])]) {
        let mut zip = zip::ZipWriter::new(fs::File::create(path).unwrap());
        for (name, data) in entries {
            zip.start_file(*name, zip::write::SimpleFileOptions::default())
                .unwrap();
            zip.write_all(data).unwrap();
        }
        zip.finish().unwrap();
    }

    const LANG: &[u8] = b"{\"menu.singleplayer\":\"Singleplayer\",\"menu.multiplayer\":\"Multiplayer\",\"menu.quit\":\"Quit Game\"}";

    /// A resources folder as a desktop prepare leaves it, the folder `assemble`'s Rust stages make
    /// from the same jars (`derived`), and the jar. Only `facts.json` and the damage type are computed.
    fn prepared(dir: &Path) -> std::path::PathBuf {
        let derived = dir.join("derived");
        for (name, data) in [
            ("assets/minecraft/lang/en_us.json", LANG),
            ("pack.png", b"png"),
            ("data/minecraft/tags/a.json", LANG),
            ("worldgen/structure/minecraft/house.nbt", LANG),
            (
                "sounds/ding.ogg",
                b"ogg-bytes-from-the-asset-store-0123456789",
            ),
        ] {
            let p = derived.join(name);
            fs::create_dir_all(p.parent().unwrap()).unwrap();
            fs::write(p, data).unwrap();
        }
        let jar = dir.join("client.jar");
        write_zip(
            &jar,
            &[
                ("assets/minecraft/lang/en_us.json", LANG),
                ("data/minecraft/tags/a.json", LANG),
            ],
        );
        let res = dir.join("res");
        for (name, data) in [
            ("assets/minecraft/lang/en_us.json", LANG),
            ("pack.png", b"png"),
            ("data/minecraft/tags/a.json", LANG),
            (
                "data/minecraft/damage_type/fall.json",
                b"{\"computed\":true}",
            ),
            ("facts.json", b"hello"),
            ("horizon-resources.json", b"{\"schema\": 7}"),
            ("horizon-prepare.json", b"{}"),
        ] {
            let p = res.join(name);
            fs::create_dir_all(p.parent().unwrap()).unwrap();
            fs::write(p, data).unwrap();
        }
        jar
    }

    #[test]
    fn pack_holds_only_computed_files() {
        let dir = scratch("only");
        let jar = prepared(&dir);
        let index = pack_facts(
            &dir.join("res"),
            &dir.join("derived"),
            &[&jar],
            "26.3",
            &dir.join("pack.zip"),
        )
        .unwrap();
        let names: Vec<&str> = index.files.iter().map(|(n, _)| n.as_str()).collect();
        assert_eq!(
            names,
            [
                "data/minecraft/damage_type/fall.json",
                "facts.json",
                TEMPLATE
            ]
        );
    }

    #[test]
    fn pack_refuses_a_file_equal_to_a_jar_member() {
        let dir = scratch("copy");
        let jar = prepared(&dir);
        fs::write(dir.join("res/sneaky.json"), LANG).unwrap();
        let err = pack_facts(
            &dir.join("res"),
            &dir.join("derived"),
            &[&jar],
            "26.3",
            &dir.join("pack.zip"),
        )
        .unwrap_err();
        assert!(err.contains("sneaky.json"), "{err}");
    }

    #[test]
    fn pack_leaves_out_files_that_are_not_computed() {
        let dir = scratch("notcomputed");
        let jar = prepared(&dir);
        let res = dir.join("res");
        for name in [
            crate::LOCK,
            "asset-index.json",
            "sounds/ding.ogg",
            "assets/x.json",
        ] {
            let p = res.join(name);
            fs::create_dir_all(p.parent().unwrap()).unwrap();
            fs::write(p, b"not the tables, and not for the pack at all").unwrap();
        }
        let out = dir.join("pack.zip");
        let index = pack_facts(&res, &dir.join("derived"), &[&jar], "26.3", &out).unwrap();
        let names: Vec<&str> = index.files.iter().map(|(n, _)| n.as_str()).collect();
        for bad in [
            crate::LOCK,
            "asset-index.json",
            "sounds/ding.ogg",
            "assets/x.json",
        ] {
            assert!(!names.contains(&bad), "{bad} was packed: {names:?}");
        }
    }

    #[test]
    fn pack_refuses_unsafe_paths() {
        let dir = scratch("unsafe");
        let pack = dir.join("pack.zip");
        let index = "{\"minecraft\":\"26.3\",\"schema\":7,\"output_version\":5,\"files\":{\"../evil\":\"00\"}}";
        write_zip(&pack, &[(INDEX, index.as_bytes()), ("../evil", b"x")]);
        let err = read_index(&pack).unwrap_err();
        assert!(err.contains("../evil"), "{err}");
        for bad in ["/abs", "a/../b", "a\\b", "a//b", ""] {
            assert!(!safe_relative(bad), "{bad:?}");
        }
        assert!(safe_relative("data/minecraft/x.json"));
    }

    #[test]
    fn index_records_sha256_schema_and_output_version() {
        let dir = scratch("index");
        let jar = prepared(&dir);
        let pack = dir.join("pack.zip");
        let made = pack_facts(
            &dir.join("res"),
            &dir.join("derived"),
            &[&jar],
            "26.3",
            &pack,
        )
        .unwrap();
        let read = read_index(&pack).unwrap();
        assert_eq!(
            (read.minecraft.as_str(), read.schema, read.output_version),
            ("26.3", 7, 5)
        );
        assert_eq!(read.files, made.files);
        let facts = read.files.iter().find(|(n, _)| n == "facts.json").unwrap();
        assert_eq!(
            facts.1,
            "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
        );
    }

    #[test]
    fn pack_carries_the_manifest_as_a_template() {
        let dir = scratch("template");
        let jar = prepared(&dir);
        let pack = dir.join("pack.zip");
        pack_facts(
            &dir.join("res"),
            &dir.join("derived"),
            &[&jar],
            "26.3",
            &pack,
        )
        .unwrap();
        let mut archive = open_zip(&pack).unwrap();
        assert_eq!(
            zip_bytes(&mut archive, TEMPLATE).unwrap(),
            b"{\"schema\": 7}"
        );
    }

    #[test]
    fn read_index_rejects_a_changed_entry() {
        let dir = scratch("changed");
        let jar = prepared(&dir);
        let pack = dir.join("pack.zip");
        pack_facts(
            &dir.join("res"),
            &dir.join("derived"),
            &[&jar],
            "26.3",
            &pack,
        )
        .unwrap();
        let mut archive = open_zip(&pack).unwrap();
        let index = zip_bytes(&mut archive, INDEX).unwrap();
        let tampered = dir.join("tampered.zip");
        write_zip(
            &tampered,
            &[
                (INDEX, &index),
                ("facts.json", b"HELLO"),
                (
                    "data/minecraft/damage_type/fall.json",
                    b"{\"computed\":true}",
                ),
            ],
        );
        let err = read_index(&tampered).unwrap_err();
        assert!(err.contains("facts.json"), "{err}");
    }
}
