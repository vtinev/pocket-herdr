# 21. Mods from git, part 2 of 4: fetch into a private stage, check it, never run it

**Scope:** `pocketd/crates/pocketd/src/mod_source.rs`, `pocketd/crates/pocketd/src/mods.rs`,
`pocketd/crates/pocketd/Cargo.toml`, `pocketd/Cargo.lock` (cargo updates it by itself).
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §B4, bullet "Fetch, never run" (and the
fetch half of "Two steps from the phone").

**Prerequisites:** plan 20 done. Proof (must print `ok`):

```sh
grep -q 'pub fn clone_args(source: &Source, dest: &Path) -> Vec<OsString>' pocketd/crates/pocketd/src/mod_source.rs && ! grep -q 'pub async fn fetch' pocketd/crates/pocketd/src/mod_source.rs && echo ok
```

The tests run `git` on the machine (only against repositories they create in a temporary folder,
through `file://`; never the network).

## Behaviour (rules)

1. `pub async fn fetch(home: &Path, source: &Source) -> Result<Value, RpcError>`:
   FIRST creates `stage_root(home)` = `<home>/.config/pocket-herdr/mods-work/git-fetch` and sets
   mode `0700` on it and on `mods-work` (pocketd's private work folder, which the gallery plans
   15–17 also use for their own files; `git-fetch` is ours alone, so neither touches the other's
   files). It is beside the mods folder, so publishing later is one rename on the same file
   system. THEN
   clones into `<stage_root>/<id>` where `<id>` is a fresh 16-hex stage id.
2. git always runs through `fn git() -> Command` (tokio), which sets `GIT_TERMINAL_PROMPT=0`,
   `GIT_CONFIG_NOSYSTEM=1`, `GIT_CONFIG_GLOBAL=/dev/null`, removes `GIT_ASKPASS`, `SSH_ASKPASS`,
   `GIT_DIR`, `GIT_WORK_TREE`, `GIT_CONFIG_PARAMETERS`, `GIT_CONFIG_COUNT` from the child's
   environment, stdin null, `kill_on_drop(true)`. The clone gets `clone_args` (plan 20) and a
   60 s limit (`CLONE_TIMEOUT`).
   Why the removals: each, set in pocketd's own environment, would make git run a program or
   read another repository.
3. Errors, each `MODS_ERROR` with `data.kind`:
   - git cannot start because it is not there → `no_git`, message exactly
     `git is not installed on this machine`;
   - the clone fails or takes over 60 s → `clone` (message has git's first 300 characters of
     stderr, or `git took longer than 60s`);
   - `.gitmodules` exists → `submodule`;
   - any symlink anywhere → `symlink` (message names its path);
   - more than `MAX_FILES` = 200 regular files → `too_big`; more than `MAX_BYTES` = 5 MiB in all
     → `too_big`. 200 files exactly is fine;
   - `mod.json` missing or refused by `mods::read_manifest`, or its `name` fails
     `valid_source_name` → `bad_mod`;
   - a folder `mods/<name>` already exists and has no `.pocket-origin.json` with the same URL →
     `name_taken`; it has one but its files no longer match the recorded digest → `changed`.
4. After the clone, in this order: read the commit with `git -C <stage> rev-parse HEAD` (40 or 64
   hex digits, else `clone` error); THEN delete `<stage>/.git`; THEN the checks of rule 3; THEN
   write `<stage>/.pocket-origin.json` = `{"url": <source.url()>, "commit": <commit>, "digest":
   <digest>}`.
5. On ANY error after the stage folder was created, the stage folder is deleted before `fetch`
   returns. On success nothing is written under `mods/`: the stage is the only result.
6. Success value: `{"stage", "name", "title", "version", "commit", "argv": [...], "files":
   [{"path", "size"}]}` (files sorted by path, `.pocket-origin.json` not listed), plus
   `"replaces": {"commit": <installed commit>, "changed": [paths]}` when `mods/<name>` was
   installed earlier from the same URL and is unchanged. `changed` lists paths changed, added or
   removed, sorted.
7. `pub fn file_hashes(dir) -> Result<Files, RpcError>` maps each regular file's relative path
   (except the top-level `.pocket-origin.json`) to `x` or `-` (any executable bit) followed by the
   sha256 hex of its bytes, and does the symlink / count / size refusals of rule 3.
   `pub fn digest(dir)` is the sha256 hex over, for each entry in path order:
   `path`, a zero byte, the value, `\n`.
8. `mods::read_manifest` becomes `pub(crate)` (it is used here; nothing else changes in
   `mods.rs`). Plans 15 and 16 make the same two changes (`sha2`, `pub(crate)`); whichever runs
   second finds them done.

Every rule has a test in step 2: `a_fetch_stages_and_publishes_nothing` (1, 4, 5, 6),
`a_hook_in_the_repository_never_runs` (2: a hook in the source repository and a hostile
`GIT_TEMPLATE_DIR` leave no marker file), `too_many_files_are_refused` / `two_hundred_files_are_fine` /
`more_than_5_mib_is_refused` / `a_symlink_is_refused` / `a_submodule_is_refused` /
`a_bad_mod_json_is_refused` / `a_name_already_taken_is_refused` (3, 5). Each refusal test also
asserts the staging folder is empty and `mods/` was not created.
The `replaces` field is tested in plan 22 (it needs `install`).

## Steps

- [ ] 1. **Dependency.** In `pocketd/crates/pocketd/Cargo.toml`, under `[dependencies]`, add the
  line `sha2 = "0.11"` directly below `serde_json = "1"` (the `agents` crate already uses this
  version, so it is in `Cargo.lock` and the cache; no network). If the line `sha2 = "0.11"` is
  already there (plan 15 adds the same line), change nothing: a second one breaks the build. In
  `pocketd/crates/pocketd/src/mods.rs` change

```rust
fn read_manifest(dir: &Path) -> Result<Manifest, String> {
```

  to

```rust
pub(crate) fn read_manifest(dir: &Path) -> Result<Manifest, String> {
```

  If it already reads `pub(crate) fn read_manifest` (plan 16 makes the same change), change
  nothing.
  Check: `(cd pocketd && cargo build -p pocketd 2>&1 | grep -E '^error' ; echo built)` prints only `built`.

- [ ] 2. **Add the failing tests.** In `mod_source.rs`, inside `mod tests`, directly below the
  line `    use super::*;` add the line:

```rust
    use std::os::unix::fs::PermissionsExt;
```

  Then add these helpers and tests at the end of `mod tests`, before its closing `}` (the last
  line of the file), after the test `names_from_git_are_plain`:

```rust
    /// Runs `git` in `dir` for a test's own repository, without the person's config.
    fn run_git(dir: &Path, args: &[&str]) {
        let ok = std::process::Command::new("git")
            .arg("-C")
            .arg(dir)
            .args(args)
            .env("GIT_CONFIG_GLOBAL", "/dev/null")
            .env("GIT_CONFIG_NOSYSTEM", "1")
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .unwrap()
            .success();
        assert!(ok, "git {args:?}");
    }

    fn manifest(name: &str) -> String {
        json!({"name": name, "title": "Disk", "version": "1.0.0",
            "collect": {"argv": ["python3", "./collect.py"]}, "places": ["page"]})
        .to_string()
    }

    /// A repository at `<tmp>/src` with `files` (path, text) in one commit.
    fn repo(tmp: &Path, files: &[(&str, &str)]) -> PathBuf {
        let src = tmp.join("src");
        std::fs::create_dir_all(&src).unwrap();
        run_git(&src, &["init", "-q"]);
        run_git(&src, &["config", "user.email", "t@example.com"]);
        run_git(&src, &["config", "user.name", "t"]);
        for (path, text) in files {
            let p = src.join(path);
            std::fs::create_dir_all(p.parent().unwrap()).unwrap();
            std::fs::write(p, text).unwrap();
        }
        commit(&src);
        src
    }

    fn commit(src: &Path) {
        run_git(src, &["add", "-A"]);
        run_git(src, &["commit", "-qm", "c"]);
    }

    fn head(src: &Path) -> String {
        let out = std::process::Command::new("git")
            .arg("-C")
            .arg(src)
            .args(["rev-parse", "HEAD"])
            .output()
            .unwrap();
        String::from_utf8(out.stdout).unwrap().trim().to_string()
    }

    /// How many stages are left in the staging folder.
    fn stages(home: &Path) -> usize {
        std::fs::read_dir(stage_root(home))
            .map(|r| r.count())
            .unwrap_or(0)
    }

    async fn refused(home: &Path, src: &Path, want: &str) {
        let e = fetch(home, &Source::Local(src.to_path_buf()))
            .await
            .expect_err("must be refused");
        assert_eq!(kind(&e), want, "{}", e.message);
        assert_eq!(stages(home), 0, "the stage is removed after a failure");
        assert!(!mods_dir(home).exists(), "nothing is published");
    }

    #[tokio::test]
    async fn a_fetch_stages_and_publishes_nothing() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(
            tmp.path(),
            &[
                ("mod.json", &manifest("disk")),
                ("collect.py", "print('{}')\n"),
            ],
        );
        let v = fetch(&home, &Source::Local(src.clone())).await.unwrap();
        assert_eq!(v["name"], "disk");
        assert_eq!(v["title"], "Disk");
        assert_eq!(v["version"], "1.0.0");
        assert_eq!(v["commit"], head(&src));
        assert_eq!(v["argv"], json!(["python3", "./collect.py"]));
        assert_eq!(
            v["files"],
            json!([{"path": "collect.py", "size": 12},
                {"path": "mod.json", "size": manifest("disk").len()}])
        );
        assert!(v.get("replaces").is_none());
        let stage = stage_root(&home).join(v["stage"].as_str().unwrap());
        assert!(!stage.join(".git").exists(), ".git is deleted");
        let origin = read_origin(&stage).unwrap();
        assert_eq!(origin["url"], format!("file://{}", src.display()));
        assert_eq!(origin["commit"], head(&src));
        assert_eq!(origin["digest"], digest(&stage).unwrap());
        assert!(
            !mods_dir(&home).join("disk").exists(),
            "nothing is published"
        );
        for dir in [
            stage_root(&home),
            home.join(".config/pocket-herdr/mods-work"),
        ] {
            let mode = std::fs::metadata(&dir).unwrap().permissions().mode();
            assert_eq!(mode & 0o777, 0o700, "{} is private", dir.display());
        }
    }

    #[tokio::test]
    async fn a_hook_in_the_repository_never_runs() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let marker = tmp.path().join("marker");
        let hook = format!("#!/bin/sh\ntouch '{}'\n", marker.display());
        let src = repo(
            tmp.path(),
            &[
                ("mod.json", &manifest("disk")),
                ("hooks/post-checkout", &hook),
            ],
        );
        // In the source repository's own hooks folder too.
        let own = src.join(".git/hooks/post-checkout");
        std::fs::write(&own, &hook).unwrap();
        std::fs::set_permissions(&own, std::fs::Permissions::from_mode(0o755)).unwrap();
        fetch(&home, &Source::Local(src.clone())).await.unwrap();
        // A template folder with that hook, as a hostile environment would set: the
        // hardened clone still runs nothing.
        let tpl = tmp.path().join("tpl/hooks");
        std::fs::create_dir_all(&tpl).unwrap();
        std::fs::write(tpl.join("post-checkout"), &hook).unwrap();
        std::fs::set_permissions(
            tpl.join("post-checkout"),
            std::fs::Permissions::from_mode(0o755),
        )
        .unwrap();
        let out = git()
            .args(clone_args(&Source::Local(src), &tmp.path().join("again")))
            .env("GIT_TEMPLATE_DIR", tmp.path().join("tpl"))
            .output()
            .await
            .unwrap();
        assert!(out.status.success());
        assert!(!marker.exists(), "no hook ran");
    }

    #[tokio::test]
    async fn too_many_files_are_refused() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let m = manifest("disk");
        let names: Vec<String> = (0..MAX_FILES).map(|i| format!("f/{i}")).collect();
        let mut files: Vec<(&str, &str)> = vec![("mod.json", &m)];
        files.extend(names.iter().map(|n| (n.as_str(), "x")));
        refused(&home, &repo(tmp.path(), &files), "too_big").await;
    }

    #[tokio::test]
    async fn two_hundred_files_are_fine() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let m = manifest("disk");
        let names: Vec<String> = (0..MAX_FILES - 1).map(|i| format!("f/{i}")).collect();
        let mut files: Vec<(&str, &str)> = vec![("mod.json", &m)];
        files.extend(names.iter().map(|n| (n.as_str(), "x")));
        let v = fetch(&home, &Source::Local(repo(tmp.path(), &files)))
            .await
            .unwrap();
        assert_eq!(v["files"].as_array().unwrap().len(), MAX_FILES);
    }

    #[tokio::test]
    async fn more_than_5_mib_is_refused() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let big = "x".repeat(MAX_BYTES as usize);
        let src = repo(
            tmp.path(),
            &[("mod.json", &manifest("disk")), ("big", &big)],
        );
        refused(&home, &src, "too_big").await;
    }

    #[tokio::test]
    async fn a_symlink_is_refused() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(tmp.path(), &[("mod.json", &manifest("disk"))]);
        std::os::unix::fs::symlink("/etc/passwd", src.join("collect.py")).unwrap();
        commit(&src);
        refused(&home, &src, "symlink").await;
    }

    #[tokio::test]
    async fn a_submodule_is_refused() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(
            tmp.path(),
            &[
                ("mod.json", &manifest("disk")),
                (
                    ".gitmodules",
                    "[submodule \"sub\"]\n\tpath = sub\n\turl = https://example.com/x\n",
                ),
            ],
        );
        let id = head(&src);
        run_git(
            &src,
            &[
                "update-index",
                "--add",
                "--cacheinfo",
                &format!("160000,{id},sub"),
            ],
        );
        run_git(&src, &["commit", "-qm", "sub"]);
        refused(&home, &src, "submodule").await;
    }

    #[tokio::test]
    async fn a_bad_mod_json_is_refused() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(tmp.path(), &[("mod.json", &manifest("../evil"))]);
        refused(&home, &src, "bad_mod").await;
        let tmp = tempfile::tempdir().unwrap();
        let src = repo(tmp.path(), &[("README.md", "no mod here")]);
        refused(&home, &src, "bad_mod").await;
    }

    #[tokio::test]
    async fn a_name_already_taken_is_refused() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let mine = mods_dir(&home).join("disk");
        std::fs::create_dir_all(&mine).unwrap();
        std::fs::write(mine.join("mod.json"), manifest("disk")).unwrap();
        let src = repo(tmp.path(), &[("mod.json", &manifest("disk"))]);
        let e = fetch(&home, &Source::Local(src)).await.unwrap_err();
        assert_eq!(kind(&e), "name_taken", "{}", e.message);
        assert_eq!(stages(&home), 0);
        assert_eq!(
            std::fs::read_to_string(mine.join("mod.json")).unwrap(),
            manifest("disk"),
            "the person's own mod is untouched"
        );
    }
```

  Check (must FAIL to compile, e.g. ``cannot find function `fetch` ``):

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd mod_source 2>&1 | grep -q 'cannot find' && echo "fails as expected")
```

- [ ] 3. **Imports and constants.** At the top of `mod_source.rs` replace these five lines:

```rust
use crate::mods::MODS_ERROR;
use crate::wire_io::RpcError;
use serde_json::json;
use std::ffi::OsString;
use std::path::Path;
```

  with exactly:

```rust
use crate::mods::{mods_dir, MODS_ERROR};
use crate::wire_io::RpcError;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::ffi::OsString;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::{Duration, SystemTime};
use tokio::process::Command;

/// The most files a fetched mod may hold, and their total size.
pub const MAX_FILES: usize = 200;
pub const MAX_BYTES: u64 = 5 * 1024 * 1024;
/// How long `git clone` may take.
pub const CLONE_TIMEOUT: Duration = Duration::from_secs(60);
/// A stage older than this is left over from a fetch nobody installed.
pub const STALE_STAGE: Duration = Duration::from_secs(60 * 60);
/// Written in the mod folder: where it came from.
pub const ORIGIN_FILE: &str = ".pocket-origin.json";

/// A mod folder's files: relative path to `x` or `-` (executable bit) and the sha256 hex.
pub type Files = BTreeMap<String, String>;

```

- [ ] 4. **The fetch.** Insert this block above the two lines

```rust
#[cfg(test)]
mod tests {
```

  (the `#[cfg(test)]` at the start of a line, right above `mod tests {`; NOT the indented
  `#[cfg(test)]` lines inside `enum Source`, `fn url` or `fn clone_args`), with one empty line
  before `#[cfg(test)]`:

```rust
/// `git` with the environment every call here uses: no prompts, no system or global
/// config, no askpass program, nothing pointing git at another repository.
fn git() -> Command {
    let mut cmd = Command::new("git");
    cmd.env("GIT_TERMINAL_PROMPT", "0")
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .env("GIT_CONFIG_GLOBAL", "/dev/null");
    // Why: each of these, set in pocketd's own environment, would run a program or
    // redirect git.
    for v in [
        "GIT_ASKPASS",
        "SSH_ASKPASS",
        "GIT_DIR",
        "GIT_WORK_TREE",
        "GIT_CONFIG_PARAMETERS",
        "GIT_CONFIG_COUNT",
    ] {
        cmd.env_remove(v);
    }
    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);
    cmd
}

/// The private folder stages are cloned into: in pocketd's work folder `mods-work` (which
/// the gallery uses too), beside the mods folder, so publishing is one rename.
pub fn stage_root(home: &Path) -> PathBuf {
    home.join(".config/pocket-herdr/mods-work/git-fetch")
}

fn new_stage_id() -> String {
    use std::sync::atomic::{AtomicU64, Ordering};
    static COUNT: AtomicU64 = AtomicU64::new(0);
    let nanos = SystemTime::now()
        .duration_since(SystemTime::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let seed = format!(
        "{}-{}-{}",
        std::process::id(),
        nanos,
        COUNT.fetch_add(1, Ordering::Relaxed)
    );
    hex(&Sha256::digest(seed.as_bytes()))[..16].to_string()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// Every regular file under `dir` (but the top-level origin file), by path relative to
/// `dir`, with `x` or `-` for its executable bit followed by the sha256 of its bytes.
/// Refuses a symlink or anything that is not a file or folder, more than [`MAX_FILES`]
/// files and more than [`MAX_BYTES`] in all.
pub fn file_hashes(dir: &Path) -> Result<Files, RpcError> {
    let mut out = Files::new();
    let mut total = 0u64;
    walk(dir, "", &mut out, &mut total)?;
    Ok(out)
}

fn walk(dir: &Path, rel: &str, out: &mut Files, total: &mut u64) -> Result<(), RpcError> {
    use std::os::unix::fs::PermissionsExt;
    let io = |e: std::io::Error| error("io", format!("cannot read the files: {e}"));
    let mut entries: Vec<_> = std::fs::read_dir(dir)
        .map_err(io)?
        .collect::<Result<_, _>>()
        .map_err(io)?;
    entries.sort_by_key(|e| e.file_name());
    for entry in entries {
        let name = entry.file_name().to_string_lossy().into_owned();
        let path = if rel.is_empty() {
            name.clone()
        } else {
            format!("{rel}/{name}")
        };
        if path == ORIGIN_FILE {
            continue;
        }
        let meta = std::fs::symlink_metadata(entry.path()).map_err(io)?;
        let kind = meta.file_type();
        if kind.is_symlink() {
            return Err(error(
                "symlink",
                format!("the repository holds a symlink: {path}"),
            ));
        }
        if kind.is_dir() {
            walk(&entry.path(), &path, out, total)?;
            continue;
        }
        if !kind.is_file() {
            return Err(error(
                "bad_mod",
                format!("the repository holds something that is not a file: {path}"),
            ));
        }
        *total += meta.len();
        if out.len() >= MAX_FILES {
            return Err(error(
                "too_big",
                format!("more than {MAX_FILES} files; a mod should be small"),
            ));
        }
        if *total > MAX_BYTES {
            return Err(error(
                "too_big",
                "more than 5 MiB of files; a mod should be small",
            ));
        }
        let bytes = std::fs::read(entry.path()).map_err(io)?;
        let x = if meta.permissions().mode() & 0o111 != 0 {
            "x"
        } else {
            "-"
        };
        out.insert(path, format!("{x}{}", hex(&Sha256::digest(&bytes))));
    }
    Ok(())
}

/// One digest for a [`file_hashes`] map: the files' paths, executable bits and bytes.
fn digest_of(files: &Files) -> String {
    let mut h = Sha256::new();
    for (path, value) in files {
        h.update(path.as_bytes());
        h.update([0]);
        h.update(value.as_bytes());
        h.update(b"\n");
    }
    hex(&h.finalize())
}

/// The digest of a mod folder, as `.pocket-origin.json` records it.
pub fn digest(dir: &Path) -> Result<String, RpcError> {
    Ok(digest_of(&file_hashes(dir)?))
}

/// The paths that differ between two [`file_hashes`] maps: changed, added or removed.
fn changed(old: &Files, new: &Files) -> Vec<String> {
    let mut paths: Vec<String> = old
        .keys()
        .chain(new.keys())
        .filter(|p| old.get(*p) != new.get(*p))
        .cloned()
        .collect();
    paths.sort();
    paths.dedup();
    paths
}

/// `.pocket-origin.json` of a mod folder or a stage, when it has one.
pub fn read_origin(dir: &Path) -> Option<Value> {
    let text = std::fs::read_to_string(dir.join(ORIGIN_FILE)).ok()?;
    serde_json::from_str::<Value>(&text)
        .ok()
        .filter(Value::is_object)
}

/// What an existing folder named like the fetched mod means: nothing there, an earlier
/// install from the same URL (its commit and files), or a refusal.
fn existing(home: &Path, name: &str, url: &str) -> Result<Option<(String, Files)>, RpcError> {
    let dir = mods_dir(home).join(name);
    if std::fs::symlink_metadata(&dir).is_err() {
        return Ok(None);
    }
    let taken = || {
        error(
            "name_taken",
            format!("a mod named {name} is already on this machine"),
        )
    };
    let origin = read_origin(&dir).ok_or_else(taken)?;
    if origin["url"] != url {
        return Err(taken());
    }
    match file_hashes(&dir) {
        Ok(files) if origin["digest"] == digest_of(&files).as_str() => Ok(Some((
            origin["commit"].as_str().unwrap_or("").to_string(),
            files,
        ))),
        _ => Err(error(
            "changed",
            format!("{name} was changed on this machine since it was installed; it is left alone"),
        )),
    }
}

/// Clone `source` into a new stage and check it. On success the stage holds the mod's
/// files and its `.pocket-origin.json`, and nothing is published. On any failure the stage
/// is removed.
pub async fn fetch(home: &Path, source: &Source) -> Result<Value, RpcError> {
    let root = stage_root(home);
    std::fs::create_dir_all(&root)
        .map_err(|e| error("io", format!("cannot make the staging folder: {e}")))?;
    {
        use std::os::unix::fs::PermissionsExt;
        // Both private: `mods-work` (it may be new) and the staging folder.
        for dir in [root.parent(), Some(root.as_path())].into_iter().flatten() {
            let _ = std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700));
        }
    }
    let stage = new_stage_id();
    let dest = root.join(&stage);
    let result = clone_and_check(home, source, &stage, &dest).await;
    if result.is_err() {
        let _ = std::fs::remove_dir_all(&dest);
    }
    result
}

async fn clone_and_check(
    home: &Path,
    source: &Source,
    stage: &str,
    dest: &Path,
) -> Result<Value, RpcError> {
    let mut cmd = git();
    cmd.args(clone_args(source, dest));
    let child = cmd.spawn().map_err(|e| {
        if e.kind() == std::io::ErrorKind::NotFound {
            error("no_git", "git is not installed on this machine")
        } else {
            error("clone", format!("cannot start git: {e}"))
        }
    })?;
    let out = match tokio::time::timeout(CLONE_TIMEOUT, child.wait_with_output()).await {
        Err(_) => {
            return Err(error(
                "clone",
                format!("git took longer than {}s", CLONE_TIMEOUT.as_secs()),
            ))
        }
        Ok(Err(e)) => return Err(error("clone", format!("git failed: {e}"))),
        Ok(Ok(out)) => out,
    };
    if !out.status.success() {
        let stderr = String::from_utf8_lossy(&out.stderr);
        let line: String = stderr.trim().chars().take(300).collect();
        return Err(error("clone", format!("git clone failed: {line}")));
    }
    // The commit, read before `.git` goes.
    let head = git()
        .arg("-C")
        .arg(dest)
        .args(["rev-parse", "HEAD"])
        .output()
        .await
        .map_err(|e| error("clone", format!("git failed: {e}")))?;
    let commit = String::from_utf8_lossy(&head.stdout).trim().to_string();
    if !head.status.success()
        || !(commit.len() == 40 || commit.len() == 64)
        || !commit.chars().all(|c| c.is_ascii_hexdigit())
    {
        return Err(error("clone", "cannot read the commit git fetched"));
    }
    std::fs::remove_dir_all(dest.join(".git"))
        .map_err(|e| error("io", format!("cannot remove .git: {e}")))?;
    if std::fs::symlink_metadata(dest.join(".gitmodules")).is_ok() {
        return Err(error(
            "submodule",
            "the repository uses submodules; a mod must be one plain folder",
        ));
    }
    let files = file_hashes(dest)?;
    let manifest = crate::mods::read_manifest(dest).map_err(|e| error("bad_mod", e))?;
    let raw: Value = std::fs::read_to_string(dest.join("mod.json"))
        .ok()
        .and_then(|t| serde_json::from_str(&t).ok())
        .unwrap_or(Value::Null);
    let name = raw["name"].as_str().unwrap_or("");
    if !valid_source_name(name) {
        return Err(error(
            "bad_mod",
            "mod.json: name must be 1 to 64 letters, digits, '-', '_' or '.', starting with a letter or digit",
        ));
    }
    let url = source.url();
    let replaces = existing(home, name, &url)?;
    let digest = digest_of(&files);
    let origin = json!({"url": url, "commit": commit, "digest": digest});
    std::fs::write(dest.join(ORIGIN_FILE), origin.to_string())
        .map_err(|e| error("io", format!("cannot write {ORIGIN_FILE}: {e}")))?;
    let mut sizes = Vec::new();
    for path in files.keys() {
        let size = std::fs::metadata(dest.join(path))
            .map(|m| m.len())
            .unwrap_or(0);
        sizes.push(json!({"path": path, "size": size}));
    }
    let mut v = json!({
        "stage": stage,
        "name": name,
        "title": manifest.title,
        "version": manifest.version,
        "commit": commit,
        "argv": manifest.collect.argv,
        "files": sizes,
    });
    if let Some((old_commit, old_files)) = replaces {
        v["replaces"] = json!({"commit": old_commit, "changed": changed(&old_files, &files)});
    }
    Ok(v)
}

```

  Check (must print `test result: ok. 12 passed`):

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd mod_source 2>&1 | grep 'test result')
```

  If a test fails, read its message: do not loosen an assertion, fix the code to the rules.

- [ ] 5. **Format and lint.** `(cd pocketd && cargo fmt)`, then
  `(cd pocketd && cargo clippy -p pocketd --all-targets -- -D warnings -A dead_code)` must print
  no `warning` or `error`. `-A dead_code` only because plan 23 wires these in; never add
  `#[allow(...)]`, never delete a function for being unused.

## Final check

```sh
set -e
cd pocketd
cargo test -p pocketd --bin pocketd mod_source 2>&1 | grep -q 'test result: ok. 12 passed'
cargo fmt --check
cargo clippy -p pocketd --all-targets -- -D warnings -A dead_code
test "$(grep -c '^sha2 = "0.11"$' crates/pocketd/Cargo.toml)" = 1
test "$(grep -c '^pub(crate) fn read_manifest(dir: &Path)' crates/pocketd/src/mods.rs)" = 1
grep -q 'pub async fn fetch(home: &Path, source: &Source) -> Result<Value, RpcError>' crates/pocketd/src/mod_source.rs
grep -q 'pub const ORIGIN_FILE: &str = ".pocket-origin.json";' crates/pocketd/src/mod_source.rs
grep -q '"GIT_CONFIG_GLOBAL", "/dev/null"' crates/pocketd/src/mod_source.rs
! grep -q 'allow(dead_code)' crates/pocketd/src/mod_source.rs
echo "plan 21 ok"
```
