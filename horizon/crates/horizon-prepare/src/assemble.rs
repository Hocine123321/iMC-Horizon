//! `assemble`: a prepared game folder with no Java. The player's own jars supply what Mojang's is
//! (assets, data, sounds, the world generator's bundle: the Rust stages of `prepare`), and the
//! tables pack (`tables`) supplies what only the Java exporters and the data generator compute.
//! The folder is never left looking prepared when a step failed: the manifest and stamp go
//! first, and come back last.

use crate::artifacts::{self, Artifacts, Lock};
use crate::pyjson::Value;
use crate::tables::{self, TablesIndex};
use crate::{
    check, client_files, digest, hold_lock, mkdir, open_zip, pyjson, same_dir, took,
    worldgen_tables, write_json, zip_bytes, Entries, Log, Options, Progress, Run, OUTPUT_VERSION,
    SCHEMA,
};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::Instant;

/// What the user sees when `cancel` stops an assemble.
pub const STOPPED: &str = "Stopped";

fn check_cancel(cancel: Option<&AtomicBool>) -> Result<(), String> {
    match cancel {
        Some(flag) if flag.load(Ordering::SeqCst) => Err(STOPPED.to_string()),
        _ => Ok(()),
    }
}

/// `assemble` for a caller that has paths and no `Options` (the iOS bridge): `root` holds
/// research-lock.json and is where the working files go, `game_dir` is the launcher-layout folder
/// the downloader filled (with the server jar at `versions/<v>/<v>-server.jar`), `output` is where
/// the game folder goes. `free_bytes` 0 means unknown.
#[allow(clippy::too_many_arguments)]
pub fn assemble_at(
    root: &Path,
    tables: &Path,
    game_dir: &Path,
    output: &Path,
    free_bytes: u64,
    cancel: Option<&'static AtomicBool>,
    log: Log,
    progress: Progress,
) -> Result<PathBuf, String> {
    let root = std::path::absolute(root).map_err(|e| format!("{}: {e}", root.display()))?;
    let version = Lock::read(&root)?.version;
    let server = game_dir
        .join("versions")
        .join(&version)
        .join(format!("{version}-server.jar"));
    assemble(
        &AssembleOptions {
            prepare: Options {
                root,
                import: true,
                minecraft_dir: Some(game_dir.to_path_buf()),
                server_jar: Some(server),
                java_home: None,
                inputs: Default::default(),
                output: Some(output.to_path_buf()),
            },
            tables: tables.to_path_buf(),
            free_bytes: (free_bytes > 0).then_some(free_bytes),
            cancel,
        },
        log,
        progress,
    )
}

/// What `assemble` needs beyond the preparation's own `Options`.
pub struct AssembleOptions {
    pub prepare: Options,
    /// The tables pack (`tables::pack_facts`), downloaded and checked against its pin by the caller.
    pub tables: PathBuf,
    /// Free bytes where the folder goes, when the caller can tell (iOS has no `statvfs` here).
    pub free_bytes: Option<u64>,
    /// Set by another thread to stop: checked between steps (the folder is then left unprepared, as
    /// after any failure).
    pub cancel: Option<&'static AtomicBool>,
}

/// Spare room on top of the files themselves: the asset store's sounds, the worldgen bundle.
const MARGIN: u64 = 1 << 30;

const MANIFEST: &str = "horizon-resources.json";

/// Refuses a pack made for another Minecraft version, `SCHEMA` or `OUTPUT_VERSION`.
fn check_pack(index: &TablesIndex, minecraft: &str) -> Result<(), String> {
    if index.minecraft != minecraft {
        return Err(format!(
            "The tables pack is for Minecraft {}, not {minecraft}",
            index.minecraft
        ));
    }
    if index.schema != SCHEMA || index.output_version != OUTPUT_VERSION {
        return Err(format!(
            "The tables pack is for another build of the preparer (schema {}, output {}; this one is schema {SCHEMA}, output {OUTPUT_VERSION})",
            index.schema, index.output_version
        ));
    }
    Ok(())
}

/// The desktop manifest the pack carries (its `TEMPLATE` entry); `read_index` has verified it.
fn read_template(pack: &Path) -> Result<Value, String> {
    let mut archive = open_zip(pack)?;
    let text = String::from_utf8(zip_bytes(&mut archive, tables::TEMPLATE)?)
        .map_err(|e| format!("{}: {e}", tables::TEMPLATE))?;
    pyjson::loads(&text)
}

/// Verifies the pack, then writes every file except the manifest template into `resources`.
/// Returns the template.
fn place_tables(pack: &Path, resources: &Path) -> Result<Value, String> {
    let index = tables::read_index(pack)?;
    let mut archive = open_zip(pack)?;
    let mut template = None;
    for (name, _) in &index.files {
        let bytes = zip_bytes(&mut archive, name)?;
        if name == tables::TEMPLATE {
            let text = String::from_utf8(bytes).map_err(|e| format!("{name}: {e}"))?;
            template = Some(pyjson::loads(&text)?);
            continue;
        }
        let target = resources.join(name);
        if let Some(parent) = target.parent() {
            mkdir(parent)?;
        }
        fs::write(&target, bytes).map_err(|e| format!("{}: {e}", target.display()))?;
    }
    template.ok_or_else(|| format!("the pack has no {}", tables::TEMPLATE))
}

fn remove_if_present(path: &Path) -> Result<(), String> {
    match fs::remove_file(path) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => {
            Err(format!("{}: {e}", path.display()))
        }
        _ => Ok(()),
    }
}

/// Runs `body` on a folder that must not look prepared unless `body` succeeds: the manifest and
/// stamp go first. On failure a folder this call `created` is removed; another is left, with no
/// manifest.
fn guarded<T>(
    resources: &Path,
    created: bool,
    body: impl FnOnce() -> Result<T, String>,
) -> Result<T, String> {
    remove_if_present(&resources.join(MANIFEST))?;
    check::remove_stamp(resources)?;
    let result = body();
    if result.is_err() {
        // A manifest half written (the disk filled, the app was killed) must not stay.
        let _ = remove_if_present(&resources.join(MANIFEST));
        let _ = remove_if_present(&resources.join(format!("{MANIFEST}.tmp")));
        let _ = check::remove_stamp(resources);
        if created {
            let _ = fs::remove_dir_all(resources);
        }
    }
    result
}

/// Refuses a pack whose manifest template is for another build or was made from other game files.
fn check_template(
    template: &Value,
    minecraft: &str,
    client_sha256: &str,
    server_sha256: &str,
) -> Result<(), String> {
    let text = |key: &str| template.get(key).and_then(Value::as_str);
    if template.get("schema").and_then(Value::as_i64) != Some(SCHEMA) {
        return Err(format!(
            "The tables pack's manifest is for another layout (schema); this build writes schema {SCHEMA}"
        ));
    }
    if text("minecraft") != Some(minecraft) {
        return Err(format!(
            "The tables pack's manifest is for Minecraft {}, not {minecraft}",
            text("minecraft").unwrap_or("?")
        ));
    }
    for (key, found) in [
        ("client_sha256", client_sha256),
        ("server_sha256", server_sha256),
    ] {
        if text(key) != Some(found) {
            return Err(format!(
                "The tables pack was made from other game files ({key} differs); the game files here are not the ones it was made for"
            ));
        }
    }
    Ok(())
}

/// A full disk reads as the room needed, not as `os error 28`.
fn explain(error: String, needed: u64) -> String {
    if error.contains("No space left") || error.contains("os error 28") {
        return format!(
            "Not enough space to prepare the game files: about {} needed ({error})",
            gigabytes(needed)
        );
    }
    error
}

fn gigabytes(bytes: u64) -> String {
    format!("{:.1} GB", bytes as f64 / (1u64 << 30) as f64)
}

fn check_space(needed: u64, free: Option<u64>) -> Result<(), String> {
    match free {
        Some(free) if free < needed => Err(format!(
            "Not enough space to prepare the game files: {} needed, {} free",
            gigabytes(needed),
            gigabytes(free)
        )),
        _ => Ok(()),
    }
}

fn unpacked(path: &Path) -> Result<u64, String> {
    let mut archive = open_zip(path)?;
    let mut total = 0;
    for i in 0..archive.len() {
        total += archive
            .by_index(i)
            .map_err(|e| format!("{}: {e}", path.display()))?
            .size();
    }
    Ok(total)
}

/// The pack's files and the client jar, unpacked, plus `MARGIN`.
fn needed_bytes(pack: &Path, client_jar: &Path) -> Result<u64, String> {
    Ok(unpacked(pack)? + unpacked(client_jar)? + MARGIN)
}

/// Imports (when asked) and checks the pinned jars, as `prepare` does.
fn find_jars(options: &Options, root: &Path, lock: &Lock, log: Log) -> Result<Artifacts, String> {
    let reused = if options.import {
        artifacts::reuse_verified(root, log)?
    } else {
        None
    };
    match reused {
        Some((found, _)) => Ok(found),
        None => {
            if options.import {
                artifacts::import(
                    root,
                    lock,
                    options.minecraft_dir.as_deref(),
                    &options.inputs,
                    options.server_jar.as_deref(),
                    log,
                )?;
            }
            artifacts::verify(lock)
        }
    }
}

/// The Rust stages, which need no Java: the client's files and, with `tables`, the world
/// generator's tables from what is in `resources`. Their lines and stages come back to `log` and
/// `progress` (one stage per step).
#[allow(clippy::too_many_arguments)]
fn rust_stages(
    options: &Options,
    root: &Path,
    resources: &Path,
    found: &Artifacts,
    lock: &Lock,
    tables: bool,
    cancel: Option<&AtomicBool>,
    log: Log,
    progress: Progress,
) -> Result<Entries, String> {
    let (send, lines) = std::sync::mpsc::channel::<Option<String>>();
    let minecraft = options.minecraft_dir.as_deref();
    let steps = if tables { 2.0 } else { 1.0 };
    std::thread::scope(|scope| {
        let work = scope.spawn(move || {
            let staged = send.clone();
            let say = move |line: &str| {
                let _ = send.send(Some(line.to_string()));
            };
            let stage = move || {
                let _ = staged.send(None);
            };
            let run = Run {
                root: root.to_path_buf(),
                local: root.join(".local"),
                resources: resources.to_path_buf(),
                jdk: crate::java::Jdk {
                    javac: PathBuf::new(),
                    java: PathBuf::new(),
                },
                java_major: lock.java_major,
                server: found.jars["server"].clone(),
                client: found.jars["client"].clone(),
                server_classpath: String::new(),
                client_classpath: String::new(),
                server_from_client: found.server_from_client,
                bundles: Mutex::new(None),
                workers: [Mutex::new(None), Mutex::new(None), Mutex::new(None)],
                previous: Value::Object(Vec::new()),
                origin: Value::Object(Vec::new()),
                log: &say,
                stage: &stage,
                inputs: options.inputs.clone(),
            };
            check_cancel(cancel)?;
            run.stage();
            let entries = client_files(&run, minecraft, true)?;
            if tables {
                check_cancel(cancel)?;
                run.stage();
                worldgen_tables(&run)?;
            }
            Ok(entries)
        });
        let mut opened = 0.0;
        for message in lines {
            match message {
                Some(line) => log(&line),
                None => {
                    progress(opened / steps);
                    opened += 1.0;
                }
            }
        }
        work.join()
            .unwrap_or_else(|_| Err("The preparation stopped unexpectedly".into()))
    })
}

/// What `prepare` would copy from the jars with no Java, into `out` (cleaned first): the files
/// `pack-facts` leaves out of the pack because `assemble` makes them again.
/// Returns the client and server game jars it found and checked, for the packer to compare with.
pub fn derive(options: &Options, out: &Path, log: Log) -> Result<(PathBuf, PathBuf), String> {
    let root = std::path::absolute(&options.root)
        .map_err(|e| format!("{}: {e}", options.root.display()))?;
    let lock = Lock::read(&root)?;
    let _local_lock = hold_lock(&root.join(".local"), log)?;
    let found = find_jars(options, &root, &lock, log)?;
    if out.exists() {
        fs::remove_dir_all(out).map_err(|e| format!("{}: {e}", out.display()))?;
    }
    mkdir(out)?;
    rust_stages(
        options,
        &root,
        out,
        &found,
        &lock,
        false,
        None,
        log,
        &|_| {},
    )?;
    Ok((found.jars["client"].clone(), found.jars["server"].clone()))
}

/// Prepares the game folder from the player's jars and the tables pack, with no Java; returns
/// its folder.
pub fn assemble(
    options: &AssembleOptions,
    log: Log,
    progress: Progress,
) -> Result<PathBuf, String> {
    let started = Instant::now();
    let prepare = &options.prepare;
    let root = std::path::absolute(&prepare.root)
        .map_err(|e| format!("{}: {e}", prepare.root.display()))?;
    let lock = Lock::read(&root)?;
    let index = tables::read_index(&options.tables)?;
    check_pack(&index, &lock.version)?;
    let _local_lock = hold_lock(&root.join(".local"), log)?;
    let found = find_jars(prepare, &root, &lock, log)?;
    let resources = match &prepare.output {
        Some(output) => {
            std::path::absolute(output).map_err(|e| format!("{}: {e}", output.display()))?
        }
        None => crate::resources_dir(&root, &lock.version, None),
    };
    let client = &found.jars["client"];
    let server = &found.jars["server"];
    // Everything that can refuse comes before the folder is touched: a refusal must not cost the
    // player a working folder.
    check_template(
        &read_template(&options.tables)?,
        &lock.version,
        &digest(client, "sha256")?,
        &digest(server, "sha256")?,
    )?;
    let needed = needed_bytes(&options.tables, client)?;
    check_space(needed, options.free_bytes)?;
    let created = !resources.exists();
    let _resources_lock = if same_dir(&resources, &root.join(".local"))? {
        None
    } else {
        Some(hold_lock(&resources, log)?)
    };
    log(&format!("Checked the game files{}", took(started)));
    let result = guarded(&resources, created, || {
        let mut manifest = place_tables(&options.tables, &resources)?;
        let entries = rust_stages(
            prepare,
            &root,
            &resources,
            &found,
            &lock,
            true,
            options.cancel,
            log,
            progress,
        )?;
        check_cancel(options.cancel)?;
        for (key, value) in entries {
            manifest.insert(key, value);
        }
        // Whole or not at all: a half-written manifest would read as a prepared folder.
        let temporary = resources.join(format!("{MANIFEST}.tmp"));
        write_json(&temporary, &manifest)?;
        fs::rename(&temporary, resources.join(MANIFEST))
            .map_err(|e| format!("{}: {e}", resources.join(MANIFEST).display()))?;
        check::write_stamp(&resources)
    })
    .map_err(|e| explain(e, needed));
    result?;
    progress(1.0);
    log(&format!(
        "Prepared Horizon native-client resources: {}{}",
        resources.display(),
        took(started)
    ));
    Ok(resources)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::pyjson;
    use std::io::Write;

    fn scratch(name: &str) -> PathBuf {
        let dir =
            std::env::temp_dir().join(format!("horizon-assemble-{name}-{}", std::process::id()));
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

    /// A pack of one computed file and a manifest, made by `pack_facts` itself.
    fn pack(dir: &Path) -> PathBuf {
        let res = dir.join("res");
        fs::create_dir_all(&res).unwrap();
        fs::write(res.join("facts.json"), b"[1,2,3]").unwrap();
        fs::write(
            res.join("horizon-resources.json"),
            b"{\"schema\": 7, \"client_sha256\": \"c\"}",
        )
        .unwrap();
        let jar = dir.join("client.jar");
        write_zip(&jar, &[("a.txt", b"unrelated")]);
        let derived = dir.join("derived");
        fs::create_dir_all(&derived).unwrap();
        let out = dir.join("pack.zip");
        tables::pack_facts(&res, &derived, &[jar.as_path()], "26.3", &out).unwrap();
        out
    }

    fn index() -> TablesIndex {
        TablesIndex {
            minecraft: "26.3".into(),
            schema: crate::SCHEMA,
            output_version: crate::OUTPUT_VERSION,
            files: Vec::new(),
        }
    }

    #[test]
    fn assemble_refuses_a_pack_for_another_version() {
        check_pack(&index(), "26.3").unwrap();
        let error = check_pack(&index(), "26.4").unwrap_err();
        assert!(error.contains("26.3") && error.contains("26.4"), "{error}");
    }

    #[test]
    fn assemble_refuses_a_stale_output_version() {
        let mut old = index();
        old.output_version -= 1;
        assert!(check_pack(&old, "26.3").is_err());
        let mut schema = index();
        schema.schema += 1;
        assert!(check_pack(&schema, "26.3").is_err());
    }

    #[test]
    fn assemble_places_the_tables_and_returns_the_manifest_template() {
        let dir = scratch("place");
        let pack = pack(&dir);
        let resources = dir.join("out");
        let template = place_tables(&pack, &resources).unwrap();
        assert_eq!(fs::read(resources.join("facts.json")).unwrap(), b"[1,2,3]");
        assert!(!resources.join(tables::TEMPLATE).exists());
        assert_eq!(template.get("client_sha256").unwrap().as_str(), Some("c"));
    }

    #[test]
    fn assemble_refuses_a_changed_table_file() {
        let dir = scratch("changed");
        let good = pack(&dir);
        let mut archive = crate::open_zip(&good).unwrap();
        let mut entries = Vec::new();
        for name in crate::zip_names(&archive).unwrap() {
            let mut data = crate::zip_bytes(&mut archive, &name).unwrap();
            if name == "facts.json" {
                data = b"[9,9,9]".to_vec();
            }
            entries.push((name, data));
        }
        let bad = dir.join("bad.zip");
        let borrowed: Vec<(&str, &[u8])> = entries
            .iter()
            .map(|(n, d)| (n.as_str(), d.as_slice()))
            .collect();
        write_zip(&bad, &borrowed);
        let resources = dir.join("out");
        assert!(place_tables(&bad, &resources).is_err());
        assert!(!resources.join("facts.json").exists());
    }

    #[test]
    fn assemble_leaves_no_manifest_when_a_stage_fails() {
        let dir = scratch("stage");
        fs::write(dir.join("horizon-resources.json"), b"{}").unwrap();
        fs::write(dir.join(crate::STAMP), b"{}").unwrap();
        let result: Result<(), String> = guarded(&dir, false, || Err("a stage failed".into()));
        assert_eq!(result.unwrap_err(), "a stage failed");
        assert!(dir.exists());
        assert!(!dir.join("horizon-resources.json").exists());
        assert!(!dir.join(crate::STAMP).exists());
    }

    #[test]
    fn assemble_removes_a_partial_folder_it_created() {
        let dir = scratch("created");
        let target = dir.join("new");
        let result: Result<(), String> = guarded(&target, true, || {
            fs::create_dir_all(&target).unwrap();
            fs::write(target.join("half.json"), b"{").unwrap();
            Err("no space".into())
        });
        assert!(result.is_err());
        assert!(!target.exists());
    }

    #[test]
    fn assemble_removes_a_truncated_manifest_when_the_folder_existed() {
        let dir = scratch("truncated");
        let result: Result<(), String> = guarded(&dir, false, || {
            fs::write(dir.join("horizon-resources.json"), b"{\"sche").unwrap();
            Err("No space left on device (os error 28)".into())
        });
        assert!(result.is_err());
        assert!(dir.exists());
        assert!(!dir.join("horizon-resources.json").exists());
        assert!(!dir.join(crate::STAMP).exists());
    }

    #[test]
    fn assemble_names_the_room_needed_when_the_disk_fills() {
        let said = explain(
            "x/y.json: No space left on device (os error 28)".into(),
            3 << 30,
        );
        assert!(
            said.contains("Not enough space") && said.contains("3.0 GB"),
            "{said}"
        );
        assert_eq!(explain("a stage failed".into(), 3 << 30), "a stage failed");
    }

    #[test]
    fn assemble_refuses_a_pack_made_from_other_game_files() {
        let template = |schema: i64, minecraft: &str, client: &str, server: &str| {
            pyjson::loads(&format!(
                "{{\"schema\": {schema}, \"minecraft\": \"{minecraft}\", \"client_sha256\": \"{client}\", \"server_sha256\": \"{server}\"}}"
            ))
            .unwrap()
        };
        let good = template(crate::SCHEMA, "26.3", "c", "s");
        check_template(&good, "26.3", "c", "s").unwrap();
        let other_client = check_template(&good, "26.3", "x", "s").unwrap_err();
        assert!(other_client.contains("client_sha256"), "{other_client}");
        assert!(check_template(&good, "26.3", "c", "x")
            .unwrap_err()
            .contains("server_sha256"));
        assert!(check_template(&good, "26.4", "c", "s").is_err());
        assert!(check_template(
            &template(crate::SCHEMA + 1, "26.3", "c", "s"),
            "26.3",
            "c",
            "s"
        )
        .is_err());
    }

    #[test]
    fn assemble_stops_when_the_flag_is_set() {
        static STOP: AtomicBool = AtomicBool::new(false);
        check_cancel(None).unwrap();
        check_cancel(Some(&STOP)).unwrap();
        STOP.store(true, Ordering::SeqCst);
        assert_eq!(check_cancel(Some(&STOP)).unwrap_err(), STOPPED);
    }

    #[test]
    fn assemble_entry_reports_a_refusal() {
        // A pack for a Minecraft version the lock does not pin: refused, naming both, before any
        // file is written.
        let dir = scratch("entry");
        let res = dir.join("res");
        fs::create_dir_all(&res).unwrap();
        fs::write(res.join("facts.json"), b"[1]").unwrap();
        fs::write(res.join("horizon-resources.json"), b"{\"schema\": 7}").unwrap();
        let jar = dir.join("client.jar");
        write_zip(&jar, &[("a.txt", b"x")]);
        let derived = dir.join("derived");
        fs::create_dir_all(&derived).unwrap();
        let pack = dir.join("pack.zip");
        tables::pack_facts(&res, &derived, &[jar.as_path()], "26.99", &pack).unwrap();
        let horizon = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        static NEVER: AtomicBool = AtomicBool::new(false);
        let error = assemble_at(
            &horizon,
            &pack,
            &dir.join("game"),
            &dir.join("out"),
            0,
            Some(&NEVER),
            &|_| {},
            &|_| {},
        )
        .unwrap_err();
        assert!(error.contains("26.99") && error.contains("26.3"), "{error}");
        assert!(!dir.join("out").exists());
    }

    #[test]
    fn assemble_keeps_what_a_successful_body_wrote() {
        let dir = scratch("kept");
        let value = guarded(&dir, true, || {
            fs::write(dir.join("ok.json"), b"{}").unwrap();
            Ok(7)
        })
        .unwrap();
        assert_eq!(value, 7);
        assert!(dir.join("ok.json").exists());
    }

    #[test]
    fn assemble_reports_needed_space_before_writing() {
        let error = check_space(5 << 30, Some(1 << 30)).unwrap_err();
        assert!(
            error.contains("5.0 GB") && error.contains("1.0 GB"),
            "{error}"
        );
        check_space(1 << 30, Some(2 << 30)).unwrap();
        check_space(u64::MAX, None).unwrap();
    }

    #[test]
    fn assemble_counts_the_pack_and_the_jar_unpacked() {
        let dir = scratch("needed");
        let pack = pack(&dir);
        let jar = dir.join("big.jar");
        write_zip(&jar, &[("x", &[0u8; 1000])]);
        let needed = needed_bytes(&pack, &jar).unwrap();
        assert!(needed >= MARGIN + 1000 + 7, "{needed}");
        assert!(needed < MARGIN + 1_000_000, "{needed}");
    }
}
