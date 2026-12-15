# 22. Mods from git, part 3 of 4: install a stage, update, leftovers, the digest in the list

**Scope:** `pocketd/crates/pocketd/src/mod_source.rs`, `pocketd/crates/pocketd/src/mods.rs`,
`pocketd/crates/pocketd/tests/mods.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §B4, bullet "Two steps from the phone"
(the install half, "stages left behind are removed on the next list", updating by fetching
again, a locally changed mod refused), and gives `mods.list` the digest the app keeps its
switch by (§B4 last bullet, app side in plan 24).

**Prerequisites:** plans 21a and 21b done. Proof (must print `ok`):

```sh
grep -q 'pub async fn fetch(home: &Path, source: &Source)' pocketd/crates/pocketd/src/mod_source.rs && ! grep -q 'pub fn install(' pocketd/crates/pocketd/src/mod_source.rs && echo ok
```

## Behaviour (rules)

1. `pub fn install(home: &Path, stage: &str, commit: &str) -> Result<Value, RpcError>`:
   - `stage` that fails `valid_stage` (16 lowercase hex) → `no_stage`; no stage folder of that id
     → `no_stage` with message `that fetch is gone; fetch it again`. Nothing from `stage` is ever
     joined to a path before `valid_stage` passed.
   - the stage's `.pocket-origin.json` `commit` differs from `commit` → `changed`, message
     `the repository is not at the commit you saw; fetch it again`;
   - the stage's files no longer match the recorded digest → `changed`;
   - its `mod.json` `name` fails `valid_source_name` → `bad_mod`;
   - `mods/<name>` exists: allowed only when it was installed from the same URL and is unchanged
     (same `existing` check as fetch); else `name_taken` or `changed`.
   - Publishing: when `mods/<name>` is absent, `rename(stage, mods/<name>)` (create `mods/` first).
     When it is an earlier install: FIRST rename it to `<stage_root>/<stage>.old`, THEN rename the
     stage into place; if that second rename fails, rename the old folder back; THEN delete the
     `.old` folder.
   - Returns `{"name", "digest"}`.
   - The stage folder is deleted when `install` returns, whatever happened (installed or refused):
     a stage installs at most once.
2. `pub fn clear_stale_stages(home: &Path, now: SystemTime)` deletes every entry of the staging
   folder whose modification time is more than `STALE_STAGE` (1 hour) before `now`. The time is
   passed in so tests set it; production passes `SystemTime::now()`.
   Why one hour and not "every stage": the phone lists mods every few minutes while the person
   reads the fetched facts; deleting every stage on list would delete the one they are about to
   install.
3. `pub fn discard(home: &Path, stage: &str)` deletes a valid stage (used by `pocketd mod add`
   in plan 23 when the person does not type `y`).
4. `mods::list` FIRST calls `crate::mod_source::clear_stale_stages(home, SystemTime::now())`
   (right after `ensure_bundled(home)`), and each listed mod with a readable manifest gets
   `"digest"`: the `digest` of its `.pocket-origin.json`, or `null` when it has none (copied by
   hand, bundled, gallery). A broken mod's entry is unchanged.

## Steps

- [x] 1. **Add the failing tests.** In `pocketd/crates/pocketd/src/mod_source.rs`, at the end of
  `mod tests` (before its closing `}`, the last line of the file), add:

```rust
    #[tokio::test]
    async fn install_publishes_the_commit_that_was_shown() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(
            tmp.path(),
            &[("mod.json", &manifest("disk")), ("collect.py", "one\n")],
        );
        let v = fetch(&home, &Source::Local(src.clone())).await.unwrap();
        let stage = v["stage"].as_str().unwrap();
        let wrong = "0".repeat(40);
        let e = install(&home, stage, &wrong).unwrap_err();
        assert_eq!(kind(&e), "changed", "{}", e.message);
        assert_eq!(stages(&home), 0, "a refused stage is gone too");
        assert!(!mods_dir(&home).join("disk").exists());

        let v = fetch(&home, &Source::Local(src.clone())).await.unwrap();
        let r = install(
            &home,
            v["stage"].as_str().unwrap(),
            v["commit"].as_str().unwrap(),
        )
        .unwrap();
        let dir = mods_dir(&home).join("disk");
        assert_eq!(r["name"], "disk");
        assert_eq!(r["digest"], digest(&dir).unwrap());
        assert_eq!(
            std::fs::read_to_string(dir.join("collect.py")).unwrap(),
            "one\n"
        );
        assert_eq!(read_origin(&dir).unwrap()["commit"], head(&src));
        assert_eq!(stages(&home), 0);
        let e = install(&home, v["stage"].as_str().unwrap(), &head(&src)).unwrap_err();
        assert_eq!(kind(&e), "no_stage", "a stage installs once");
        let e = install(&home, "../../etc", &head(&src)).unwrap_err();
        assert_eq!(kind(&e), "no_stage");
    }

    #[tokio::test]
    async fn fetching_again_updates_and_says_what_changed() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(
            tmp.path(),
            &[("mod.json", &manifest("disk")), ("collect.py", "one\n")],
        );
        let first = head(&src);
        let v = fetch(&home, &Source::Local(src.clone())).await.unwrap();
        install(&home, v["stage"].as_str().unwrap(), &first).unwrap();
        std::fs::write(src.join("collect.py"), "two\n").unwrap();
        std::fs::write(src.join("extra.txt"), "new\n").unwrap();
        commit(&src);
        let v = fetch(&home, &Source::Local(src.clone())).await.unwrap();
        assert_eq!(
            v["replaces"],
            json!({"commit": first, "changed": ["collect.py", "extra.txt"]})
        );
        install(
            &home,
            v["stage"].as_str().unwrap(),
            v["commit"].as_str().unwrap(),
        )
        .unwrap();
        let dir = mods_dir(&home).join("disk");
        assert_eq!(
            std::fs::read_to_string(dir.join("collect.py")).unwrap(),
            "two\n"
        );
        assert_eq!(read_origin(&dir).unwrap()["commit"], head(&src));
        assert_eq!(stages(&home), 0, "no stage and no backup left");
    }

    #[tokio::test]
    async fn a_mod_changed_on_the_machine_is_not_updated() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(
            tmp.path(),
            &[("mod.json", &manifest("disk")), ("collect.py", "one\n")],
        );
        let v = fetch(&home, &Source::Local(src.clone())).await.unwrap();
        install(&home, v["stage"].as_str().unwrap(), &head(&src)).unwrap();
        let dir = mods_dir(&home).join("disk");
        std::fs::write(dir.join("collect.py"), "my edit\n").unwrap();
        std::fs::write(src.join("collect.py"), "two\n").unwrap();
        commit(&src);
        let e = fetch(&home, &Source::Local(src)).await.unwrap_err();
        assert_eq!(kind(&e), "changed", "{}", e.message);
        assert_eq!(stages(&home), 0);
        assert_eq!(
            std::fs::read_to_string(dir.join("collect.py")).unwrap(),
            "my edit\n"
        );
    }

    #[test]
    fn stale_stages_are_cleared() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path();
        let old = stage_root(home).join("0000000000000001");
        let fresh = stage_root(home).join("0000000000000002");
        std::fs::create_dir_all(&old).unwrap();
        std::fs::create_dir_all(&fresh).unwrap();
        let now = std::fs::metadata(&fresh).unwrap().modified().unwrap();
        std::fs::File::open(&old)
            .unwrap()
            .set_modified(now - STALE_STAGE - Duration::from_secs(1))
            .unwrap();
        clear_stale_stages(home, now);
        assert!(!old.exists());
        assert!(fresh.exists());
    }
```

  At the end of `pocketd/crates/pocketd/tests/mods.rs` add (the file already has the helpers
  `phone`, `mods_dir` and `find` and imports `fs`, `json`, `Value`; if another plan added more
  tests at the end, add this after them):

```rust
#[test]
fn list_gives_a_git_mods_digest_and_clears_old_stages() {
    let dir = tempfile::tempdir().unwrap();
    let mods = mods_dir(dir.path());
    for name in ["fromgit", "byhand"] {
        fs::create_dir_all(mods.join(name)).unwrap();
        fs::write(
            mods.join(name).join("mod.json"),
            json!({"name": name, "title": name, "version": "1.0.0",
                "collect": {"argv": ["true"]}, "places": ["page"]})
            .to_string(),
        )
        .unwrap();
    }
    fs::write(
        mods.join("fromgit/.pocket-origin.json"),
        json!({"url": "https://example.com/a/fromgit", "commit": "c1", "digest": "d1"}).to_string(),
    )
    .unwrap();
    let stages = dir.path().join(".config/pocket-herdr/mods-work/git-fetch");
    let old = stages.join("00000000000000aa");
    fs::create_dir_all(&old).unwrap();
    let two_hours = std::time::Duration::from_secs(2 * 60 * 60);
    let t = fs::metadata(&old).unwrap().modified().unwrap() - two_hours;
    fs::File::open(&old).unwrap().set_modified(t).unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("mods.list", json!({}));
    assert_eq!(find(&r, "fromgit")["digest"], "d1");
    assert!(find(&r, "byhand")["digest"].is_null());
    assert!(!old.exists(), "a stage left over for two hours is removed");
}

```

  Check: the unit tests must FAIL to compile (``cannot find function `install` ``), and
  `list_gives_a_git_mods_digest_and_clears_old_stages` must fail:

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd mod_source 2>&1 | grep -q 'cannot find' && echo "unit fails as expected")
(cd pocketd && cargo test -p pocketd --test mods list_gives_a_git_mods_digest 2>&1 | grep -q 'FAILED' && echo "list fails as expected")
```

- [x] 2. **Install and leftovers.** In `mod_source.rs` insert this block above the two lines
  `#[cfg(test)]` / `mod tests {` at the start of a line (NOT the indented `#[cfg(test)]` lines in
  `enum Source`, `fn url`, `fn clone_args`), directly after the end of `fn clone_and_check`, with
  one empty line before `#[cfg(test)]`:

```rust
/// Publish a stage made by [`fetch`] as `mods/<name>`, only when its commit is still
/// `commit`. An earlier install from the same URL, unchanged since, is replaced; anything
/// else under that name is refused. The stage is gone afterwards, whatever happened.
pub fn install(home: &Path, stage: &str, commit: &str) -> Result<Value, RpcError> {
    if !valid_stage(stage) {
        return Err(error("no_stage", "stage: not a stage pocketd made"));
    }
    let dir = stage_root(home).join(stage);
    if !dir.is_dir() {
        return Err(error("no_stage", "that fetch is gone; fetch it again"));
    }
    let result = publish(home, &dir, commit);
    let _ = std::fs::remove_dir_all(&dir);
    result
}

fn publish(home: &Path, dir: &Path, commit: &str) -> Result<Value, RpcError> {
    let origin = read_origin(dir).ok_or_else(|| error("no_stage", "the stage has no origin"))?;
    if origin["commit"] != commit {
        return Err(error(
            "changed",
            "the repository is not at the commit you saw; fetch it again",
        ));
    }
    let digest = digest(dir)?;
    if origin["digest"] != digest.as_str() {
        return Err(error(
            "changed",
            "the fetched files changed before install; fetch it again",
        ));
    }
    let raw: Value = std::fs::read_to_string(dir.join("mod.json"))
        .ok()
        .and_then(|t| serde_json::from_str(&t).ok())
        .unwrap_or(Value::Null);
    let name = raw["name"].as_str().unwrap_or("").to_string();
    if !valid_source_name(&name) {
        return Err(error("bad_mod", "mod.json: name is not a mod name"));
    }
    let url = origin["url"].as_str().unwrap_or("");
    let mods = mods_dir(home);
    let dest = mods.join(&name);
    let io = |e: std::io::Error| error("io", format!("cannot install: {e}"));
    std::fs::create_dir_all(&mods).map_err(io)?;
    if existing(home, &name, url)?.is_some() {
        // Swap: the old folder aside, the new one in, the old one gone. A failed second
        // rename puts the old folder back.
        let backup = dir.with_extension("old");
        std::fs::rename(&dest, &backup).map_err(io)?;
        if let Err(e) = std::fs::rename(dir, &dest) {
            let _ = std::fs::rename(&backup, &dest);
            return Err(io(e));
        }
        let _ = std::fs::remove_dir_all(&backup);
    } else {
        std::fs::rename(dir, &dest).map_err(io)?;
    }
    Ok(json!({"name": name, "digest": digest}))
}

/// Remove stages older than [`STALE_STAGE`] at `now`: fetches nobody installed.
pub fn clear_stale_stages(home: &Path, now: SystemTime) {
    let Ok(read) = std::fs::read_dir(stage_root(home)) else {
        return;
    };
    for entry in read.flatten() {
        let old = entry
            .metadata()
            .and_then(|m| m.modified())
            .ok()
            .and_then(|t| now.duration_since(t).ok())
            .is_some_and(|age| age > STALE_STAGE);
        if old {
            let _ = std::fs::remove_dir_all(entry.path());
        }
    }
}

/// Remove a stage the person did not install.
pub fn discard(home: &Path, stage: &str) {
    if valid_stage(stage) {
        let _ = std::fs::remove_dir_all(stage_root(home).join(stage));
    }
}

```

  Check (must print `test result: ok. 16 passed`):

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd mod_source 2>&1 | grep 'test result')
```

- [x] 3. **The list.** In `pocketd/crates/pocketd/src/mods.rs`, in `pub fn list`, change

```rust
pub fn list(home: &Path) -> Value {
    ensure_bundled(home);
```

  to

```rust
pub fn list(home: &Path) -> Value {
    ensure_bundled(home);
    crate::mod_source::clear_stale_stages(home, std::time::SystemTime::now());
```

  (If another plan added a line after `ensure_bundled(home);`, put the new line directly after
  `ensure_bundled(home);` all the same.) Then in the same function change

```rust
            let item = match read_manifest(&path) {
                Ok(m) => json!({"name": name, "title": m.title, "icon": m.icon,
                    "version": m.version, "places": m.places}),
```

  to

```rust
            // Installed from git: its recorded digest, so the phone keeps its switch per
            // digest and a replaced mod starts off.
            let digest = crate::mod_source::read_origin(&path).map(|o| o["digest"].clone());
            let item = match read_manifest(&path) {
                Ok(m) => json!({"name": name, "title": m.title, "icon": m.icon,
                    "version": m.version, "places": m.places, "digest": digest}),
```

  Leave the `Err(e) => ...` arm as it is.
  Check: `(cd pocketd && cargo test -p pocketd --test mods 2>&1 | grep 'test result')` shows
  `0 failed`.

- [x] 4. **Format and lint.** `(cd pocketd && cargo fmt)`, then
  `(cd pocketd && cargo clippy -p pocketd --all-targets -- -D warnings -A dead_code)` prints no
  `warning` or `error` (`discard` is used from plan 23 on; never add `#[allow(...)]`).

## Final check

```sh
set -e
cd pocketd
cargo test -p pocketd --bin pocketd mod_source 2>&1 | grep -q 'test result: ok. 16 passed'
cargo test -p pocketd --test mods 2>&1 | grep -q 'test result: ok'
cargo fmt --check
cargo clippy -p pocketd --all-targets -- -D warnings -A dead_code
grep -q 'pub fn install(home: &Path, stage: &str, commit: &str) -> Result<Value, RpcError>' crates/pocketd/src/mod_source.rs
grep -q 'pub fn clear_stale_stages(home: &Path, now: SystemTime)' crates/pocketd/src/mod_source.rs
grep -q 'crate::mod_source::clear_stale_stages(home, std::time::SystemTime::now());' crates/pocketd/src/mods.rs
grep -q '"places": m.places, "digest": digest' crates/pocketd/src/mods.rs
grep -q 'fn list_gives_a_git_mods_digest_and_clears_old_stages' crates/pocketd/tests/mods.rs
! grep -q 'allow(dead_code)' crates/pocketd/src/mod_source.rs
echo "plan 22 ok"
```
