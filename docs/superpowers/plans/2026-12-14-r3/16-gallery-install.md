# 16: `gallery.status` and `gallery.install`

Release plan: `docs/superpowers/plans/2026-12-14-previews-gallery.md` §B3, fourth checkbox (status and install; removal is plan 17). Names from `00-contracts.md` (Gallery RPCs; Error code `MODS_ERROR` -32061).

**Scope:** `pocketd/crates/pocketd/src/gallery.rs`, `pocketd/crates/pocketd/src/mods.rs` (three words: `pub(crate)`), `pocketd/crates/pocketd/src/serve.rs` (two lines), `pocketd/crates/pocketd/tests/mods.rs`. Do not touch anything else. Do not commit.

## Prerequisites

Plan 15. Proof (prints `ok`):

```sh
grep -q 'pub fn catalogue_json() -> Value' pocketd/crates/pocketd/src/gallery.rs && echo ok
```

## The RPCs (exact shapes, from 00-contracts.md)

- `gallery.status`, no params → `{"mods": [{"id", "version", "installed", "state", "digest"}]}` in catalogue order. `version`: the catalogue's. `installed`: the `version` in the machine's `mod.json`, or null. `state`: `absent` | `managed` | `modified` | `unmanaged`. `digest`: the digest of the copy on the machine (rule 3), null when `absent` or `unmanaged`.
- `gallery.install {"id", "expect": "<digest>" | null}` → the same entry for that id after the install.
- Errors: a missing or non-string `id`, or `expect` missing or neither a string nor null → `INVALID_PARAMS` (-32602). Everything else → `MODS_ERROR` (-32061) with `data.kind` and a message that says what failed: `unknown`, `bundled`, `busy`, `unmanaged`, `modified`, `stale`, `io`, `bad_manifest`.

Where things live, under `$HOME/.config/pocket-herdr/`: `mods/<id>/` (the mod), `mods-work/` (mode 0700, pocketd's own: `lock`, `stage-<id>`, `backup-<id>`, `previous-<id>`, `removing-<id>`). `mods-work` is beside `mods`, on the same file system, so a rename between them is atomic. It is not inside `mods/`, so `mods.list` never shows it.

## Rules

1. Only a catalogue id is accepted; it is matched against `CATALOGUE` BEFORE it is used in any path, so `../x` is `unknown`. `plan-quotas` is refused with `bundled`: `mods::ensure_bundled` writes it, as today. No path, argv or file content is ever taken from the phone, and installing runs nothing (gallery.rs never uses `Command`).
2. State of `mods/<id>`, read without following symlinks (`symlink_metadata`, `DirEntry::file_type`):
   - nothing there → `absent`;
   - not a real folder (a symlink, a file) → `unmanaged`;
   - a folder: its marker `.pocket-gallery.json` (`{"id", "version", "digest"}`) names this id → it is the gallery's; for `plan-quotas` without a marker, it is the gallery's too (pocketd wrote it). Otherwise → `unmanaged`;
   - the gallery's, every entry a regular file, and the digest of the files equals the marker's (for Plan Quotas without marker: the catalogue's) → `managed`; else (a changed byte, an extra file, a symlink or folder inside) → `modified`.
3. The machine's digest is rule 2 of plan 15 over the folder's regular files EXCEPT the marker and the settings files. Settings files are `config.json` (Git work's roots): the person may add one; it is never part of the digest, a `managed` mod with one stays `managed`, and an update keeps it.
4. Install, in this order:
   1. validate params, find the id (rule 1);
   2. take the lock: `mods-work/lock`, opened without truncating, `File::try_lock()`; already held → `busy` (never wait). Why `try_lock`: pocketd serves on one thread; waiting would freeze the phone's link;
   3. recover (rule 6) for this id;
   4. read the state again UNDER the lock and check `expect`: `unmanaged` → `unmanaged`; `modified` → `modified`; then the machine's digest must equal `expect` (null expects `absent`) → else `stale`;
   5. already the catalogue's digest → return the entry, write nothing;
   6. stage into `mods-work/stage-<id>` (made 0700): the catalogue files (`.py` 0755, others 0644), the settings files copied from the old folder, the marker; check the staged `mod.json` with `mods::read_manifest` (`bad_manifest`); then chmod the stage 0755. Any failure → remove the stage, return `io` (or `bad_manifest`); the old folder is untouched;
   7. publish: absent → create `mods/` if needed, `rename(stage, mods/<id>)`. Managed (an update) → `rename(mods/<id>, mods-work/backup-<id>)`, then `rename(stage, mods/<id>)` (on failure rename the backup back), then recover, which turns the backup into `previous-<id>` (the one recoverable earlier copy).
5. `gallery.status` takes the lock if it can (`try_lock`) and then recovers every id; if the lock is held it only reads. Then it calls `mods::ensure_bundled` (so Plan Quotas is there, as `mods.list` does) and lists.
6. Recover `<id>` (only under the lock): remove `stage-<id>`; if `backup-<id>` exists and `mods/<id>` does not, rename the backup back (an update stopped half way: the old copy returns); if both exist, the new copy arrived whole (it only arrives by one rename), so the backup becomes `previous-<id>` (replacing an older one); remove `removing-<id>` (plan 17's half-done removal).

## Steps

- [ ] 1. Add the tests. At the END of `pocketd/crates/pocketd/tests/mods.rs`, append exactly:

```rust
fn gallery_entry(phone: &mut Phone, id: &str) -> Value {
    let r = phone.call("gallery.status", json!({}));
    r["result"]["mods"]
        .as_array()
        .unwrap_or_else(|| panic!("{r}"))
        .iter()
        .find(|m| m["id"] == id)
        .unwrap_or_else(|| panic!("{id} not in the gallery: {r}"))
        .clone()
}

fn catalogue_digest(home: &Path, id: &str) -> String {
    let out = pocketd(home, &["mod", "gallery-json"]);
    let v: Value = serde_json::from_slice(&out.stdout).unwrap();
    v["mods"]
        .as_array()
        .unwrap()
        .iter()
        .find(|m| m["id"] == id)
        .unwrap()["digest"]
        .as_str()
        .unwrap()
        .to_string()
}

fn work_dir(home: &Path) -> std::path::PathBuf {
    home.join(".config/pocket-herdr/mods-work")
}

#[test]
fn gallery_status_lists_the_four_with_plan_quotas_already_there() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let pq = gallery_entry(&mut phone, "plan-quotas");
    assert_eq!(pq["state"], "managed", "{pq}");
    assert_eq!(pq["installed"], "1.4.0");
    assert_eq!(pq["digest"], catalogue_digest(dir.path(), "plan-quotas"));
    for id in ["disk", "git-work", "system-load"] {
        let e = gallery_entry(&mut phone, id);
        assert_eq!(e["state"], "absent", "{e}");
        assert_eq!(e["version"], "1.0.0");
        assert!(e["installed"].is_null() && e["digest"].is_null(), "{e}");
    }
}

#[test]
fn gallery_install_writes_a_fresh_mod_once() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("gallery.install", json!({"id": "disk", "expect": null}));
    assert_eq!(r["result"]["state"], "managed", "{r}");
    assert_eq!(r["result"]["installed"], "1.0.0");
    let digest = catalogue_digest(dir.path(), "disk");
    assert_eq!(r["result"]["digest"], digest.as_str());
    let folder = mods_dir(dir.path()).join("disk");
    let mode = fs::metadata(folder.join("collect.py"))
        .unwrap()
        .permissions()
        .mode();
    assert_eq!(mode & 0o777, 0o755);
    assert!(folder.join(".pocket-gallery.json").is_file());
    assert_eq!(
        find(&phone.call("mods.list", json!({})), "disk")["title"],
        "Disk"
    );
    // The staging folder is gone.
    let left: Vec<_> = fs::read_dir(work_dir(dir.path()))
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    assert_eq!(left, ["lock"]);

    // "Nothing there" is no longer true.
    let again = phone.call("gallery.install", json!({"id": "disk", "expect": null}));
    assert_eq!(again["error"]["data"]["kind"], "stale", "{again}");
    // The current digest is fine: nothing to do.
    let same = phone.call("gallery.install", json!({"id": "disk", "expect": digest}));
    assert_eq!(same["result"]["state"], "managed", "{same}");
}

#[test]
fn gallery_takes_only_a_known_id_and_an_explicit_expect() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    for id in ["nope", "../disk", "disk/..", ""] {
        let r = phone.call("gallery.install", json!({"id": id, "expect": null}));
        assert_eq!(r["error"]["data"]["kind"], "unknown", "{id:?}: {r}");
    }
    let r = phone.call("gallery.install", json!({"expect": null}));
    assert_eq!(r["error"]["code"], -32602, "{r}");
    let r = phone.call("gallery.install", json!({"id": "disk"}));
    assert_eq!(r["error"]["code"], -32602, "expect must be given: {r}");
    let r = phone.call(
        "gallery.install",
        json!({"id": "plan-quotas", "expect": null}),
    );
    assert_eq!(r["error"]["data"]["kind"], "bundled", "{r}");
    assert!(!mods_dir(dir.path()).join("disk").exists());
}

#[test]
fn gallery_leaves_an_unrelated_folder_and_symlinks_alone() {
    let dir = tempfile::tempdir().unwrap();
    // A folder the person made, under the same name.
    make_mod(
        dir.path(),
        "disk",
        manifest("disk", json!(["./collect.sh"]), None),
        "echo '{}'",
    );
    // A symlink where git-work would be.
    let elsewhere = dir.path().join("elsewhere");
    fs::create_dir_all(&elsewhere).unwrap();
    fs::write(elsewhere.join("keep.txt"), "mine").unwrap();
    fs::create_dir_all(mods_dir(dir.path())).unwrap();
    std::os::unix::fs::symlink(&elsewhere, mods_dir(dir.path()).join("git-work")).unwrap();
    let (_hc, mut phone) = phone(dir.path());

    for id in ["disk", "git-work"] {
        let e = gallery_entry(&mut phone, id);
        assert_eq!(e["state"], "unmanaged", "{e}");
        assert!(e["digest"].is_null(), "{e}");
        let r = phone.call("gallery.install", json!({"id": id, "expect": null}));
        assert_eq!(r["error"]["data"]["kind"], "unmanaged", "{r}");
    }
    assert!(mods_dir(dir.path()).join("disk/collect.sh").is_file());
    assert!(!mods_dir(dir.path()).join("disk/collect.py").exists());
    assert_eq!(
        fs::read_to_string(elsewhere.join("keep.txt")).unwrap(),
        "mine"
    );
    assert_eq!(fs::read_dir(&elsewhere).unwrap().count(), 1);
}

#[test]
fn gallery_refuses_a_changed_script_an_extra_file_or_a_symlink_inside() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let folder = mods_dir(dir.path()).join("disk");
    for change in ["script", "extra", "symlink"] {
        let _ = fs::remove_dir_all(&folder);
        let r = phone.call("gallery.install", json!({"id": "disk", "expect": null}));
        let digest = r["result"]["digest"].as_str().unwrap().to_string();
        match change {
            "script" => {
                let mut s = fs::read_to_string(folder.join("collect.py")).unwrap();
                s.push_str("\n# mine\n");
                fs::write(folder.join("collect.py"), s).unwrap();
            }
            "extra" => fs::write(folder.join("notes.txt"), "mine").unwrap(),
            _ => {
                fs::remove_file(folder.join("collect.py")).unwrap();
                std::os::unix::fs::symlink("/bin/true", folder.join("collect.py")).unwrap();
            }
        }
        let e = gallery_entry(&mut phone, "disk");
        assert_eq!(e["state"], "modified", "{change}: {e}");
        let r = phone.call("gallery.install", json!({"id": "disk", "expect": digest}));
        assert_eq!(r["error"]["data"]["kind"], "modified", "{change}: {r}");
        assert!(folder.join("mod.json").is_file(), "{change}: left as it is");
    }
}

#[test]
fn gallery_update_keeps_the_settings_and_the_previous_copy() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    phone.call("gallery.install", json!({"id": "git-work", "expect": null}));
    let folder = mods_dir(dir.path()).join("git-work");
    fs::write(folder.join("config.json"), r#"{"roots": ["~/code"]}"#).unwrap();
    // Make it an older managed copy: an older mod.json, with a marker that matches it.
    let path = folder.join("mod.json");
    let mut m: Value = serde_json::from_str(&fs::read_to_string(&path).unwrap()).unwrap();
    m["version"] = json!("0.9.0");
    fs::write(&path, m.to_string()).unwrap();
    let old = gallery_entry(&mut phone, "git-work")["digest"].clone();
    let marker = folder.join(".pocket-gallery.json");
    let mut mark: Value = serde_json::from_str(&fs::read_to_string(&marker).unwrap()).unwrap();
    mark["digest"] = old.clone();
    fs::write(&marker, mark.to_string()).unwrap();
    let e = gallery_entry(&mut phone, "git-work");
    assert_eq!(
        (e["state"].as_str(), e["installed"].as_str()),
        (Some("managed"), Some("0.9.0"))
    );

    let r = phone.call(
        "gallery.install",
        json!({"id": "git-work", "expect": "sha256:other"}),
    );
    assert_eq!(r["error"]["data"]["kind"], "stale", "{r}");
    let r = phone.call("gallery.install", json!({"id": "git-work", "expect": old}));
    assert_eq!(r["result"]["installed"], "1.0.0", "{r}");
    assert_eq!(r["result"]["state"], "managed");
    assert_eq!(
        fs::read_to_string(folder.join("config.json")).unwrap(),
        r#"{"roots": ["~/code"]}"#
    );
    let previous = work_dir(dir.path()).join("previous-git-work/mod.json");
    assert!(fs::read_to_string(previous).unwrap().contains("0.9.0"));
    assert!(!work_dir(dir.path()).join("backup-git-work").exists());
}

#[test]
fn gallery_recovers_an_interrupted_update_before_listing() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    phone.call("gallery.install", json!({"id": "disk", "expect": null}));
    let folder = mods_dir(dir.path()).join("disk");
    let work = work_dir(dir.path());

    // Stopped after the old copy stepped aside: it is put back.
    fs::rename(&folder, work.join("backup-disk")).unwrap();
    fs::create_dir_all(work.join("stage-disk")).unwrap();
    let e = gallery_entry(&mut phone, "disk");
    assert_eq!(e["state"], "managed", "{e}");
    assert!(folder.join("collect.py").is_file());
    assert!(!work.join("backup-disk").exists());
    assert!(!work.join("stage-disk").exists());

    // Stopped after the new copy arrived: the old one becomes the previous copy.
    let copy = work.join("backup-disk");
    fs::create_dir_all(&copy).unwrap();
    fs::write(copy.join("mod.json"), "{}").unwrap();
    // And a removal stopped half way is finished.
    fs::create_dir_all(work.join("removing-disk")).unwrap();
    let e = gallery_entry(&mut phone, "disk");
    assert_eq!(e["state"], "managed", "{e}");
    assert!(!copy.exists());
    assert!(work.join("previous-disk/mod.json").is_file());
    assert!(!work.join("removing-disk").exists());
}

#[test]
fn gallery_install_that_fails_leaves_nothing_half_written() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    gallery_entry(&mut phone, "disk"); // makes mods-work and its lock
    let work = work_dir(dir.path());
    fs::set_permissions(&work, fs::Permissions::from_mode(0o500)).unwrap();
    let r = phone.call("gallery.install", json!({"id": "disk", "expect": null}));
    fs::set_permissions(&work, fs::Permissions::from_mode(0o700)).unwrap();
    assert_eq!(r["error"]["data"]["kind"], "io", "{r}");
    assert!(!mods_dir(dir.path()).join("disk").exists());
    assert!(!work.join("stage-disk").exists());
}

#[test]
fn gallery_changes_wait_for_each_other() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    gallery_entry(&mut phone, "disk");
    let held = fs::OpenOptions::new()
        .write(true)
        .open(work_dir(dir.path()).join("lock"))
        .unwrap();
    held.try_lock().unwrap();
    let r = phone.call("gallery.install", json!({"id": "disk", "expect": null}));
    assert_eq!(r["error"]["data"]["kind"], "busy", "{r}");
    assert!(!mods_dir(dir.path()).join("disk").exists());
    // Not released and tried again here: a child another test forks meanwhile may
    // hold a copy of this file handle for a moment.
    drop(held);
}
```

Style: the existing `bundled_plan_quotas_is_written_once` (a `Phone` with a temporary HOME). About `gallery_changes_wait_for_each_other`: it holds the lock itself and expects `busy`; it does NOT release and retry, because a child process another test forks at that moment may hold a copy of the lock handle (this made a retry flaky when it was tried). Run them; they must FAIL (`gallery.status` is an unknown method):

```sh
(cd pocketd && cargo test -p pocketd --test mods gallery_) && echo 'UNEXPECTED PASS' || echo 'fails as expected'
```

- [ ] 2. In `pocketd/crates/pocketd/src/mods.rs`, make three existing functions visible to `gallery.rs`. Change only these three lines:

| Find | Replace with |
|---|---|
| `fn mods_error(kind: &str, message: impl Into<String>) -> RpcError {` | `pub(crate) fn mods_error(kind: &str, message: impl Into<String>) -> RpcError {` |
| `fn read_manifest(dir: &Path) -> Result<Manifest, String> {` | `pub(crate) fn read_manifest(dir: &Path) -> Result<Manifest, String> {` |
| `fn ensure_bundled(home: &Path) {` | `pub(crate) fn ensure_bundled(home: &Path) {` |

`ensure_bundled` itself does not change: Plan Quotas keeps writing itself as today.

- [ ] 3. In `pocketd/crates/pocketd/src/gallery.rs`:

  a. Replace the three `use` lines at the top:

```rust
use crate::mods;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
```

with:

```rust
use crate::mods::{self, mods_dir, mods_error};
use crate::wire_io::{RpcError, INVALID_PARAMS};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::fs::{self, DirBuilder, OpenOptions, Permissions};
use std::os::unix::fs::{DirBuilderExt, PermissionsExt};
use std::path::{Path, PathBuf};
```

  b. Find the line ``/// `sha256:<hex>` over the files sorted by name: name, NUL, length in decimal, NUL, bytes.`` (the doc comment of `pub fn digest`) and insert right BEFORE it:

```rust
/// Written by pocketd itself (`mods::ensure_bundled`): never installed or removed here.
const BUNDLED: &str = "plan-quotas";
/// In a folder the gallery wrote: `{"id", "version", "digest"}`.
const MARKER: &str = ".pocket-gallery.json";
/// Files the person may add to a gallery mod: outside the digest, kept on update.
const SETTINGS: &[&str] = &["config.json"];

```

  c. Find the end of `pub fn catalogue_json` and the test module after it:

```rust
    json!({ "mods": list })
}

#[cfg(test)]
mod tests {
```

and insert between the `}` of `catalogue_json` and `#[cfg(test)]` (one blank line on each side):

```rust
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
    home.join(".config/pocket-herdr/mods-work")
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

```

- [ ] 4. In `pocketd/crates/pocketd/src/serve.rs`, find:

```rust
            "mods.list" => Ok(crate::mods::list(&self.home)),
```

and add right after it:

```rust
            "gallery.status" => Ok(crate::gallery::status(&self.home)),
            "gallery.install" => crate::gallery::install(&self.home, params),
```

(They sit after `let hc = connected(&self.hc)?;`, like `mods.list`, so they need `hello` first; the tests' `phone()` helper sends it.)

- [ ] 5. Run the tests; all 26 in `mods` must pass:

```sh
(cd pocketd && cargo test -p pocketd --test mods)
```

Expected: `test result: ok. 26 passed`. `gallery_install_that_fails_leaves_nothing_half_written` makes `mods-work` read-only; it fails if the tests run as root (do not run them as root). Compare your code with the blocks above; never change the tests.

- [ ] 6. Format and lint:

```sh
(cd pocketd && cargo fmt && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
```

Never add `#[allow(...)]`. Note `.truncate(false)` on the lock file is required by clippy (`suspicious_open_options`) and is right: truncating the lock file is pointless.

## Tests and the rule each covers

| Test (in `pocketd/crates/pocketd/tests/mods.rs`) | Rules |
|---|---|
| `gallery_status_lists_the_four_with_plan_quotas_already_there` (Plan Quotas `managed` 1.4.0 with the catalogue digest, no marker; the others `absent`, null digest) | 2, 5 |
| `gallery_install_writes_a_fresh_mod_once` (0755 script, marker, listed by `mods.list`, `mods-work` holds only `lock`; again with null → `stale`; with the current digest → no change) | 4 |
| `gallery_takes_only_a_known_id_and_an_explicit_expect` (`nope`, `../disk`, `disk/..`, `""` → `unknown`; no id or no `expect` → -32602; Plan Quotas → `bundled`) | 1, 4.1 |
| `gallery_leaves_an_unrelated_folder_and_symlinks_alone` (a hand-made `disk`; `git-work` a symlink to a folder outside: both `unmanaged`, null digest, refused, the outside folder untouched) | 2, 4.4 |
| `gallery_refuses_a_changed_script_an_extra_file_or_a_symlink_inside` (each → `modified`, refused, left as it is) | 2, 4.4 |
| `gallery_update_keeps_the_settings_and_the_previous_copy` (an older managed copy with `config.json`: a wrong digest → `stale`; the right one → 1.0.0, `config.json` kept, `previous-git-work` holds 0.9.0, no backup left) | 3, 4.7, 6 |
| `gallery_recovers_an_interrupted_update_before_listing` (only a backup → restored; backup and new copy → previous; leftover stage and removing folders gone) | 5, 6 |
| `gallery_install_that_fails_leaves_nothing_half_written` (read-only `mods-work` → `io`; no mod, no stage) | 4.6 |
| `gallery_changes_wait_for_each_other` (lock held → `busy`, nothing written) | 4.2 |

All of this was run against a copy of the repository with exactly these blocks: 26 passed (the two removal tests of plan 17 not yet added), clippy clean. The update test gets an "older managed copy" without hashing in the test: it edits `mod.json`, reads the new digest from `gallery.status` (state `modified`), and writes that digest into the marker.

## Final check

```sh
set -e
(cd pocketd && cargo test -p pocketd --test mods)
(cd pocketd && cargo test -p pocketd --bin pocketd gallery)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
G=pocketd/crates/pocketd/src/gallery.rs
grep -q 'pub fn status(home: &Path) -> Value' $G
grep -q 'pub fn install(home: &Path, params: &Value) -> Result<Value, RpcError>' $G
grep -q 'file.try_lock()' $G
! grep -q 'Command' $G
grep -q '"gallery.status" => Ok(crate::gallery::status(&self.home)),' pocketd/crates/pocketd/src/serve.rs
grep -q '"gallery.install" => crate::gallery::install(&self.home, params),' pocketd/crates/pocketd/src/serve.rs
grep -q 'pub(crate) fn ensure_bundled(home: &Path)' pocketd/crates/pocketd/src/mods.rs
echo 'plan 16 ok'
```
