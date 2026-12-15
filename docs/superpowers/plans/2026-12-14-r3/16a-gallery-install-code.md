# 16a: `gallery.status` and `gallery.install`, the code

Release plan: `docs/superpowers/plans/2026-12-14-previews-gallery.md` §B3, fourth checkbox (status and install; removal is plan 17). Names from `00-contracts.md` (Gallery RPCs; Error code `MODS_ERROR` -32061). Plan 16b adds the tests that prove this code; plan 16 was split in two so each fits one session.

**Scope:** `pocketd/crates/pocketd/src/gallery.rs`, `pocketd/crates/pocketd/src/mods.rs` (three words: `pub(crate)`), `pocketd/crates/pocketd/src/serve.rs` (two lines). Do not touch anything else (not the tests: plan 16b adds them). Do not commit.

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

Copy every code block exactly as written: do not rename, reorder or "improve" anything.

- [x] 1. In `pocketd/crates/pocketd/src/mods.rs`, make three existing functions visible to `gallery.rs`. Change only these three lines:

| Find | Replace with |
|---|---|
| `fn mods_error(kind: &str, message: impl Into<String>) -> RpcError {` | `pub(crate) fn mods_error(kind: &str, message: impl Into<String>) -> RpcError {` |
| `fn read_manifest(dir: &Path) -> Result<Manifest, String> {` | `pub(crate) fn read_manifest(dir: &Path) -> Result<Manifest, String> {` |
| `fn ensure_bundled(home: &Path) {` | `pub(crate) fn ensure_bundled(home: &Path) {` |

`ensure_bundled` itself does not change: Plan Quotas keeps writing itself as today.

Check: `(cd pocketd && cargo build -p pocketd)` still compiles (a warning about an unused `pub(crate)` is fine for now).

- [x] 2. In `pocketd/crates/pocketd/src/gallery.rs`:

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
Check: `(cd pocketd && cargo build -p pocketd)` compiles. Warnings that `status` and `install` are never used are expected until step 3.

- [x] 3. In `pocketd/crates/pocketd/src/serve.rs`, find:

```rust
            "mods.list" => Ok(crate::mods::list(&self.home)),
```

and add right after it:

```rust
            "gallery.status" => Ok(crate::gallery::status(&self.home)),
            "gallery.install" => crate::gallery::install(&self.home, params),
```

(They sit after `let hc = connected(&self.hc)?;`, like `mods.list`, so they need `hello` first; the tests' `phone()` helper sends it.)

- [x] 4. Build and run the existing tests; all 17 in `mods` must still pass:

```sh
(cd pocketd && cargo test -p pocketd --test mods)
(cd pocketd && cargo test -p pocketd --bin pocketd gallery)
```

Expected: `test result: ok. 17 passed` for the first. If something fails, compare your code with the blocks above.

- [x] 5. Format and lint:

```sh
(cd pocketd && cargo fmt && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
```

Never add `#[allow(...)]`. Note `.truncate(false)` on the lock file is required by clippy (`suspicious_open_options`) and is right: truncating the lock file is pointless.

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
grep -q 'fn recover(home: &Path, id: &str)' $G
grep -q 'const SETTINGS: &\[&str\] = &\["config.json"\];' $G
! grep -q 'Command' $G
grep -q '"gallery.status" => Ok(crate::gallery::status(&self.home)),' pocketd/crates/pocketd/src/serve.rs
grep -q '"gallery.install" => crate::gallery::install(&self.home, params),' pocketd/crates/pocketd/src/serve.rs
grep -q 'pub(crate) fn ensure_bundled(home: &Path)' pocketd/crates/pocketd/src/mods.rs
git diff --quiet -- pocketd/crates/pocketd/tests
echo 'plan 16a ok'
```
