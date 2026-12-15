//! The gallery: mods that ship inside pocketd. Plan Quotas writes itself on every list
//! (`mods::ensure_bundled`); the others are written only when the phone asks, by id. No
//! path, argv or script content ever comes from the phone, and installing runs nothing.

use crate::mods::{self, mods_dir, mods_error};
use crate::wire_io::{RpcError, INVALID_PARAMS};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::fs::{self, DirBuilder, OpenOptions, Permissions};
use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
use std::path::{Path, PathBuf};

pub struct GalleryMod {
    pub id: &'static str,
    /// One line for the phone's gallery.
    pub about: &'static str,
    /// Programs it needs on the machine.
    pub needs: &'static [&'static str],
    /// (file name, content). The first is always `mod.json`.
    pub files: &'static [(&'static str, &'static str)],
}

pub const CATALOGUE: &[GalleryMod] = &[
    GalleryMod {
        id: "plan-quotas",
        about: "Plan limits and usage of the coding agents on the machine.",
        needs: &["python3"],
        files: &[
            (
                "mod.json",
                include_str!("../../../mods/plan-quotas/mod.json"),
            ),
            (
                "collect.py",
                include_str!("../../../mods/plan-quotas/collect.py"),
            ),
        ],
    },
    GalleryMod {
        id: "disk",
        about: "How full the disks are.",
        needs: &["python3"],
        files: &[
            ("mod.json", include_str!("../../../mods/disk/mod.json")),
            ("collect.py", include_str!("../../../mods/disk/collect.py")),
        ],
    },
    GalleryMod {
        id: "git-work",
        about: "Uncommitted and unpushed work in your git repositories.",
        needs: &["python3", "git"],
        files: &[
            ("mod.json", include_str!("../../../mods/git-work/mod.json")),
            (
                "collect.py",
                include_str!("../../../mods/git-work/collect.py"),
            ),
        ],
    },
    GalleryMod {
        id: "system-load",
        about: "Load, memory, temperatures and uptime.",
        needs: &["python3"],
        files: &[
            (
                "mod.json",
                include_str!("../../../mods/system-load/mod.json"),
            ),
            (
                "collect.py",
                include_str!("../../../mods/system-load/collect.py"),
            ),
        ],
    },
];

/// Written by pocketd itself (`mods::ensure_bundled`): never installed or removed here.
const BUNDLED: &str = "plan-quotas";
/// In a folder the gallery wrote: `{"id", "version", "digest"}`.
const MARKER: &str = ".pocket-gallery.json";
/// Files the person may add to a gallery mod: outside the digest, kept on update.
const SETTINGS: &[&str] = &["config.json"];

/// `sha256:<hex>` over the files sorted by name: name, NUL, length in decimal, NUL, bytes.
pub fn digest(files: &[(String, Vec<u8>)]) -> String {
    let mut sorted: Vec<&(String, Vec<u8>)> = files.iter().collect();
    sorted.sort_by(|a, b| a.0.cmp(&b.0));
    let mut h = Sha256::new();
    for (name, bytes) in sorted {
        h.update(name.as_bytes());
        h.update([0u8]);
        h.update(bytes.len().to_string().as_bytes());
        h.update([0u8]);
        h.update(bytes);
    }
    let out = h.finalize();
    format!(
        "sha256:{}",
        out.iter().map(|b| format!("{b:02x}")).collect::<String>()
    )
}

fn catalogue_digest(m: &GalleryMod) -> String {
    let files: Vec<(String, Vec<u8>)> = m
        .files
        .iter()
        .map(|(n, t)| (n.to_string(), t.as_bytes().to_vec()))
        .collect();
    digest(&files)
}

fn manifest(m: &GalleryMod) -> mods::Manifest {
    serde_json::from_str(m.files[0].1).expect("a gallery mod.json parses")
}

/// What `pocketd mod gallery-json` prints: the phone's offline copy of the catalogue.
pub fn catalogue_json() -> Value {
    let list: Vec<Value> = CATALOGUE
        .iter()
        .map(|m| {
            let man = manifest(m);
            json!({"id": m.id, "title": man.title, "version": man.version,
                "icon": man.icon, "places": man.places, "about": m.about,
                "needs": m.needs, "digest": catalogue_digest(m)})
        })
        .collect();
    json!({ "mods": list })
}

#[derive(Debug, Clone, Copy, PartialEq)]
enum State {
    Absent,
    Managed,
    Modified,
    Unmanaged,
}

impl State {
    fn wire(self) -> &'static str {
        match self {
            State::Absent => "absent",
            State::Managed => "managed",
            State::Modified => "modified",
            State::Unmanaged => "unmanaged",
        }
    }
}

/// What is in a gallery mod's folder on this machine.
struct Found {
    state: State,
    /// The folder's mod.json version.
    installed: Option<String>,
    /// Of the folder's files, without the marker and settings files. None when absent
    /// or unmanaged.
    digest: Option<String>,
    /// Settings files present (regular files).
    settings: Vec<String>,
}

fn inspect(home: &Path, m: &GalleryMod) -> Found {
    let dir = mods_dir(home).join(m.id);
    let nothing = |state| Found {
        state,
        installed: None,
        digest: None,
        settings: Vec::new(),
    };
    let Ok(meta) = fs::symlink_metadata(&dir) else {
        return nothing(State::Absent);
    };
    // A symlink or a file where the folder would be: never ours, never followed.
    if !meta.is_dir() {
        return nothing(State::Unmanaged);
    }
    let Ok(read) = fs::read_dir(&dir) else {
        return nothing(State::Unmanaged);
    };
    let (mut files, mut settings) = (Vec::new(), Vec::new());
    let (mut marker, mut odd) = (None::<Value>, false);
    for entry in read.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        // file_type does not follow symlinks: a symlink, folder or socket is "odd".
        if !entry.file_type().map(|t| t.is_file()).unwrap_or(false) {
            odd = true;
            continue;
        }
        if name == MARKER {
            marker = fs::read(entry.path())
                .ok()
                .and_then(|b| serde_json::from_slice(&b).ok());
        } else if SETTINGS.contains(&name.as_str()) {
            settings.push(name);
        } else {
            match fs::read(entry.path()) {
                Ok(bytes) => files.push((name, bytes)),
                Err(_) => odd = true,
            }
        }
    }
    settings.sort();
    let have = digest(&files);
    let want = match &marker {
        Some(v) if v["id"] == m.id => v["digest"].as_str().map(str::to_string),
        // Plan Quotas is written by pocketd without a marker: always ours.
        _ if m.id == BUNDLED => Some(catalogue_digest(m)),
        _ => None,
    };
    let state = match want {
        None => State::Unmanaged,
        Some(w) if !odd && w == have => State::Managed,
        Some(_) => State::Modified,
    };
    Found {
        state,
        installed: mods::read_manifest(&dir).ok().map(|man| man.version),
        digest: (state != State::Unmanaged).then_some(have),
        settings,
    }
}

fn entry(home: &Path, m: &GalleryMod) -> Value {
    let f = inspect(home, m);
    json!({"id": m.id, "version": manifest(m).version, "installed": f.installed,
        "state": f.state.wire(), "digest": f.digest})
}

/// Private to pocketd, beside the mods folder (so a rename between them is atomic).
fn work_dir(home: &Path) -> PathBuf {
    home.join(".config/pocketdevdesk/mods-work")
}

fn io_error(what: &str, e: std::io::Error) -> RpcError {
    mods_error("io", format!("{what}: {e}"))
}

/// One gallery change at a time on this machine, across every pocketd. Held until dropped.
fn lock(home: &Path) -> Result<fs::File, RpcError> {
    let work = work_dir(home);
    DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&work)
        .map_err(|e| io_error("mods-work", e))?;
    let file = OpenOptions::new()
        .create(true)
        .truncate(false)
        .write(true)
        .open(work.join("lock"))
        .map_err(|e| io_error("lock", e))?;
    match file.try_lock() {
        Ok(()) => Ok(file),
        Err(fs::TryLockError::WouldBlock) => Err(mods_error(
            "busy",
            "Another gallery change is running on this machine; try again",
        )),
        Err(fs::TryLockError::Error(e)) => Err(io_error("lock", e)),
    }
}

/// Finish or undo what an interrupted install, update or removal of `id` left behind.
/// Only under the lock.
fn recover(home: &Path, id: &str) {
    let work = work_dir(home);
    let dest = mods_dir(home).join(id);
    let _ = fs::remove_dir_all(work.join(format!("stage-{id}")));
    let backup = work.join(format!("backup-{id}"));
    if fs::symlink_metadata(&backup).is_ok() {
        if fs::symlink_metadata(&dest).is_err() {
            // Stopped between moving the old copy out and the new one in: put it back.
            let _ = fs::rename(&backup, &dest);
        } else {
            // The new copy is in place (it only ever arrives whole): the old one is kept.
            let previous = work.join(format!("previous-{id}"));
            let _ = fs::remove_dir_all(&previous);
            let _ = fs::rename(&backup, &previous);
        }
    }
    let _ = fs::remove_dir_all(work.join(format!("removing-{id}")));
}

/// `gallery.status`: every gallery mod and what this machine holds of it.
pub fn status(home: &Path) -> Value {
    if let Ok(_lock) = lock(home) {
        for m in CATALOGUE {
            recover(home, m.id);
        }
    }
    mods::ensure_bundled(home);
    let list: Vec<Value> = CATALOGUE.iter().map(|m| entry(home, m)).collect();
    json!({ "mods": list })
}

fn find(params: &Value) -> Result<&'static GalleryMod, RpcError> {
    let id = params["id"]
        .as_str()
        .ok_or_else(|| RpcError::new(INVALID_PARAMS, "id: a gallery mod id"))?;
    let m = CATALOGUE
        .iter()
        .find(|m| m.id == id)
        .ok_or_else(|| mods_error("unknown", format!("no gallery mod {id}")))?;
    if m.id == BUNDLED {
        return Err(mods_error(
            "bundled",
            "Plan Quotas comes with pocketd and keeps itself up to date",
        ));
    }
    Ok(m)
}

/// The machine still holds what the phone saw: `expect` is the digest gallery.status gave,
/// None for "nothing there".
fn check_expect(
    home: &Path,
    m: &GalleryMod,
    f: &Found,
    expect: Option<&str>,
) -> Result<(), RpcError> {
    let dir = mods_dir(home).join(m.id);
    match f.state {
        State::Unmanaged => Err(mods_error(
            "unmanaged",
            format!(
                "{} was not made by the gallery; it is left as it is",
                dir.display()
            ),
        )),
        State::Modified => Err(mods_error(
            "modified",
            format!(
                "{} was changed on the machine; it is left as it is",
                dir.display()
            ),
        )),
        _ if f.digest.as_deref() != expect => Err(mods_error(
            "stale",
            format!(
                "{} changed on the machine since you looked; look again",
                m.id
            ),
        )),
        _ => Ok(()),
    }
}

fn write_stage(
    stage: &Path,
    dest: &Path,
    m: &GalleryMod,
    settings: &[String],
) -> std::io::Result<()> {
    DirBuilder::new().mode(0o700).create(stage)?;
    for (name, text) in m.files {
        let path = stage.join(name);
        fs::write(&path, text)?;
        let mode = if name.ends_with(".py") { 0o755 } else { 0o644 };
        fs::set_permissions(&path, Permissions::from_mode(mode))?;
    }
    for name in settings {
        fs::copy(dest.join(name), stage.join(name))?;
    }
    let marker = json!({"id": m.id, "version": manifest(m).version,
        "digest": catalogue_digest(m)});
    fs::write(stage.join(MARKER), marker.to_string())?;
    // Private while written; a mod folder like one made by hand once whole.
    fs::set_permissions(stage, Permissions::from_mode(0o755))
}

/// `gallery.install {id, expect}`: write a gallery mod, or update a managed one.
pub fn install(home: &Path, params: &Value) -> Result<Value, RpcError> {
    let m = find(params)?;
    let expect = match params.get("expect") {
        Some(Value::Null) => None,
        Some(Value::String(s)) => Some(s.as_str()),
        _ => {
            return Err(RpcError::new(
                INVALID_PARAMS,
                "expect: the digest gallery.status gave, or null",
            ))
        }
    };
    let _lock = lock(home)?;
    recover(home, m.id);
    let found = inspect(home, m);
    check_expect(home, m, &found, expect)?;
    if found.digest.as_deref() == Some(catalogue_digest(m).as_str()) {
        return Ok(entry(home, m)); // already this version
    }
    let (work, dest) = (work_dir(home), mods_dir(home).join(m.id));
    let stage = work.join(format!("stage-{}", m.id));
    let staged = write_stage(&stage, &dest, m, &found.settings)
        .map_err(|e| io_error("staging", e))
        .and_then(|()| mods::read_manifest(&stage).map_err(|e| mods_error("bad_manifest", e)));
    if let Err(e) = staged {
        let _ = fs::remove_dir_all(&stage);
        return Err(e);
    }
    let published = if found.state == State::Absent {
        fs::create_dir_all(mods_dir(home)).and_then(|()| fs::rename(&stage, &dest))
    } else {
        // An update: the old copy steps aside whole, the new one arrives whole.
        let backup = work.join(format!("backup-{}", m.id));
        fs::rename(&dest, &backup).and_then(|()| {
            fs::rename(&stage, &dest).inspect_err(|_| {
                let _ = fs::rename(&backup, &dest);
            })
        })
    };
    if let Err(e) = published {
        let _ = fs::remove_dir_all(&stage);
        return Err(io_error("publishing", e));
    }
    recover(home, m.id); // the old copy becomes previous-<id>
    Ok(entry(home, m))
}

/// `gallery.remove {id, expect}`: remove an unmodified gallery mod, all at once.
pub fn remove(home: &Path, params: &Value) -> Result<Value, RpcError> {
    let m = find(params)?;
    let Some(expect) = params["expect"].as_str() else {
        return Err(RpcError::new(
            INVALID_PARAMS,
            "expect: the digest gallery.status gave",
        ));
    };
    let _lock = lock(home)?;
    recover(home, m.id);
    let found = inspect(home, m);
    check_expect(home, m, &found, Some(expect))?;
    let dest = mods_dir(home).join(m.id);
    if !found.settings.is_empty() {
        return Err(mods_error(
            "has_files",
            format!(
                "{} holds {} that you added; remove the folder yourself",
                dest.display(),
                found.settings.join(", ")
            ),
        ));
    }
    let work = work_dir(home);
    let removing = work.join(format!("removing-{}", m.id));
    fs::rename(&dest, &removing).map_err(|e| io_error("removing", e))?;
    let _ = fs::remove_dir_all(&removing);
    let _ = fs::remove_dir_all(work.join(format!("previous-{}", m.id)));
    Ok(entry(home, m))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_gallery_mod_json_parses_and_names_its_folder() {
        for m in CATALOGUE {
            assert_eq!(m.files[0].0, "mod.json", "{}", m.id);
            let v: Value = serde_json::from_str(m.files[0].1).unwrap();
            assert_eq!(v["name"], m.id);
            let _ = manifest(m);
        }
    }

    #[test]
    fn the_digest_ignores_order_but_not_names_or_bytes() {
        let a = vec![
            ("a".to_string(), b"1".to_vec()),
            ("b".to_string(), b"2".to_vec()),
        ];
        let b = vec![
            ("b".to_string(), b"2".to_vec()),
            ("a".to_string(), b"1".to_vec()),
        ];
        assert_eq!(digest(&a), digest(&b));
        let renamed = vec![
            ("a".to_string(), b"1".to_vec()),
            ("c".to_string(), b"2".to_vec()),
        ];
        assert_ne!(digest(&a), digest(&renamed));
        // A length prefix keeps "ab"+"c" apart from "a"+"bc".
        let x = vec![
            ("f".to_string(), b"ab".to_vec()),
            ("g".to_string(), b"c".to_vec()),
        ];
        let y = vec![
            ("f".to_string(), b"a".to_vec()),
            ("g".to_string(), b"bc".to_vec()),
        ];
        assert_ne!(digest(&x), digest(&y));
        assert!(digest(&a).starts_with("sha256:"));
        assert_eq!(digest(&a).len(), 7 + 64);
    }
}
