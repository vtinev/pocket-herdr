# 16b: tests for `gallery.status` and `gallery.install`

Release plan: `docs/superpowers/plans/2026-12-14-previews-gallery.md` §B3, fourth checkbox. Plan 16a wrote the code; this plan adds the tests that prove it. The rules they cover are in `16a-gallery-install-code.md` (section "Rules").

**Scope:** `pocketd/crates/pocketd/tests/mods.rs` only. Do not touch anything else (never `src/`). Do not commit.

## Prerequisites

Plan 16a. Proof (prints `ok`):

```sh
grep -q '"gallery.install" => crate::gallery::install' pocketd/crates/pocketd/src/serve.rs && echo ok
```

## Steps

- [x] 1. Add the tests. At the END of `pocketd/crates/pocketd/tests/mods.rs`, append exactly:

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


Copy the block exactly: every function and test, in this order, nothing added (no new `use` lines: the file already imports `fs`, `Path`, `PermissionsExt`, `json` and `Value`, and has `phone`, `pocketd`, `mods_dir`, `make_mod`, `manifest` and `find`). Style: the existing `bundled_plan_quotas_is_written_once`. About `gallery_changes_wait_for_each_other`: it holds the lock itself and expects `busy`; it does NOT release and retry, because a child process another test forks at that moment may hold a copy of the lock handle.

Check that it compiles: `(cd pocketd && cargo test -p pocketd --test mods --no-run)`.

- [x] 2. Run the tests; all 26 in `mods` must pass:

```sh
(cd pocketd && cargo test -p pocketd --test mods)
```

Expected: `test result: ok. 26 passed`. The code is already right (plan 16a); if a test fails, compare the test with the block above character by character. Never change `src/`, never weaken a test. `gallery_install_that_fails_leaves_nothing_half_written` makes `mods-work` read-only; it fails if the tests run as root (do not run them as root). If a test still fails, stop and say which and why.

- [x] 3. Format and lint:

```sh
(cd pocketd && cargo fmt && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
```

Never add `#[allow(...)]`.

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
(cd pocketd && cargo test -p pocketd --test mods gallery_ 2>&1 | grep -q 'test result: ok. 11 passed')
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
echo 'plan 16b ok'
```
