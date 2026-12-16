//! Mods from a git repository, for `pocketd mod add <url>` and the phone's `mods.fetch` and
//! `mods.install`. Fetching never runs anything from the repository: git runs by argv with
//! hooks, templates, credential helpers and every transport but https switched off, and
//! the result is checked before anything is published.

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

/// Where a mod is fetched from. Outside tests only an https URL exists.
#[derive(Debug, Clone, PartialEq)]
pub enum Source {
    Https(String),
    /// A repository on this disk, cloned through `file://`. Tests only.
    #[cfg(test)]
    Local(std::path::PathBuf),
}

impl Source {
    /// The text recorded as the mod's origin.
    pub fn url(&self) -> String {
        match self {
            Source::Https(u) => u.clone(),
            #[cfg(test)]
            Source::Local(p) => format!("file://{}", p.display()),
        }
    }
}

fn error(kind: &str, message: impl Into<String>) -> RpcError {
    RpcError::new(MODS_ERROR, message).with_data(json!({"kind": kind}))
}

/// Accept only `https://<host>/<path>` whose host and path hold ASCII letters, digits, `.`,
/// `_`, `~`, `-` (and `/` in the path). Everything else is refused before any program runs.
pub fn parse_url(url: &str) -> Result<Source, RpcError> {
    let bad = |why: &str| error("bad_url", format!("not a URL pocketd accepts: {why}"));
    if url.len() > 512 {
        return Err(bad("longer than 512 characters"));
    }
    let Some(rest) = url.strip_prefix("https://") else {
        return Err(bad("it must start with https://"));
    };
    let Some((host, path)) = rest.split_once('/') else {
        return Err(bad("it needs a path after the host"));
    };
    let plain = |c: char| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '~' | '-');
    if host.is_empty() || !host.chars().all(plain) {
        return Err(bad(
            "the host may hold only letters, digits, '.', '_', '~' and '-'",
        ));
    }
    if host.starts_with('-') || host.starts_with('.') {
        return Err(bad("the host must start with a letter or digit"));
    }
    if path.is_empty() || !path.chars().all(|c| plain(c) || c == '/') {
        return Err(bad(
            "the path may hold only letters, digits, '.', '_', '~', '-' and '/'",
        ));
    }
    for part in path.split('/') {
        if part.starts_with('-') || part == "." || part == ".." {
            return Err(bad("a part of the path starts with '-' or is '.' or '..'"));
        }
    }
    Ok(Source::Https(url.to_string()))
}

/// The argv after `git` for cloning `source` into `dest`.
pub fn clone_args(source: &Source, dest: &Path) -> Vec<OsString> {
    let mut args: Vec<OsString> = Vec::new();
    for c in [
        "protocol.allow=never",
        "protocol.https.allow=always",
        "core.hooksPath=/dev/null",
        "credential.helper=",
    ] {
        args.push("-c".into());
        args.push(c.into());
    }
    #[cfg(test)]
    if matches!(source, Source::Local(_)) {
        args.push("-c".into());
        args.push("protocol.file.allow=always".into());
    }
    for a in [
        "clone",
        "--depth",
        "1",
        "--no-tags",
        "--single-branch",
        "--no-recurse-submodules",
        "--no-checkout",
        "--template=",
        "--",
    ] {
        args.push(a.into());
    }
    args.push(source.url().into());
    args.push(dest.as_os_str().to_owned());
    args
}

/// A stage id is 16 lowercase hex digits.
pub fn valid_stage(id: &str) -> bool {
    id.len() == 16 && id.chars().all(|c| matches!(c, '0'..='9' | 'a'..='f'))
}

/// A mod name from git: 1 to 64 ASCII letters, digits, `-`, `_` or `.`, starting with a
/// letter or digit.
pub fn valid_source_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 64
        && name
            .chars()
            .next()
            .is_some_and(|c| c.is_ascii_alphanumeric())
        && name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
}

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
    home.join(".config/pocketdevdesk/mods-work/git-fetch")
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

/// Refuse a fetched commit with more than [`MAX_FILES`] entries or [`MAX_BYTES`] of blobs,
/// by its tree, before any file is written (the same limits and words as `walk`).
async fn check_tree_size(dest: &Path) -> Result<(), RpcError> {
    let out = git()
        .arg("-C")
        .arg(dest)
        .args(["ls-tree", "-r", "-l", "-z", "HEAD"])
        .output()
        .await
        .map_err(|e| error("clone", format!("git failed: {e}")))?;
    if !out.status.success() {
        return Err(error("clone", "cannot list the files git fetched"));
    }
    let (mut count, mut total) = (0usize, 0u64);
    for entry in out.stdout.split(|b| *b == 0).filter(|e| !e.is_empty()) {
        count += 1;
        if count > MAX_FILES {
            return Err(error(
                "too_big",
                format!("more than {MAX_FILES} files; a mod should be small"),
            ));
        }
        // `<mode> <type> <sha> <size>\t<path>`; a submodule's size is `-`.
        let head = entry.split(|b| *b == b'\t').next().unwrap_or_default();
        let size = String::from_utf8_lossy(head)
            .split_whitespace()
            .nth(3)
            .and_then(|s| s.parse::<u64>().ok())
            .unwrap_or(0);
        total = total.saturating_add(size);
        if total > MAX_BYTES {
            return Err(error(
                "too_big",
                "more than 5 MiB of files; a mod should be small",
            ));
        }
    }
    Ok(())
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
    // Nothing is written to disk until the tree is known to be small.
    check_tree_size(dest).await?;
    let checkout = git()
        .args(["-c", "core.hooksPath=/dev/null", "-c", "core.symlinks=true"])
        .arg("-C")
        .arg(dest)
        .args(["checkout", "--quiet", "HEAD", "--"])
        .output()
        .await
        .map_err(|e| error("clone", format!("git failed: {e}")))?;
    if !checkout.status.success() {
        let line: String = String::from_utf8_lossy(&checkout.stderr)
            .trim()
            .chars()
            .take(300)
            .collect();
        return Err(error("clone", format!("git checkout failed: {line}")));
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
    if matches!(
        std::fs::symlink_metadata(dest.join("mod.json")),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound
    ) {
        return Err(error(
            "bad_mod",
            "This repository has no mod.json at the top, so it is not a mod",
        ));
    }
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

/// The line that says what an install replaces.
fn replaces_line(commit: &str, changed: &[&str]) -> String {
    if changed.is_empty() {
        format!("replaces commit {commit}; no files changed")
    } else {
        format!("replaces commit {commit}; changed: {}", changed.join(", "))
    }
}

/// argv as one line to read: an empty item or one with whitespace is quoted.
pub fn argv_line(argv: &[String]) -> String {
    argv.iter()
        .map(|a| {
            if a.is_empty() || a.chars().any(char::is_whitespace) {
                format!("{a:?}")
            } else {
                a.clone()
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// `pocketd mod add`: fetch, print what was fetched, install only after a typed `y`.
/// Returns the exit code.
pub async fn add(
    home: &Path,
    source: &Source,
    input: &mut impl std::io::BufRead,
    out: &mut impl std::io::Write,
) -> i32 {
    let v = match fetch(home, source).await {
        Ok(v) => v,
        Err(e) => {
            let _ = writeln!(out, "{}", e.message);
            return 1;
        }
    };
    let s = |k: &str| v[k].as_str().unwrap_or("").to_string();
    let argv: Vec<String> = v["argv"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|a| a.as_str().map(str::to_string))
        .collect();
    let _ = writeln!(out, "{} {} ({})", s("title"), s("version"), s("name"));
    let _ = writeln!(out, "from    {}", source.url());
    let _ = writeln!(out, "commit  {}", s("commit"));
    let _ = writeln!(
        out,
        "runs    {}  (only once you switch it on)",
        argv_line(&argv)
    );
    let _ = writeln!(out, "files:");
    for f in v["files"].as_array().into_iter().flatten() {
        let _ = writeln!(
            out,
            "  {} ({} bytes)",
            f["path"].as_str().unwrap_or(""),
            f["size"]
        );
    }
    if let Some(r) = v.get("replaces") {
        let changed: Vec<&str> = r["changed"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
            .collect();
        let _ = writeln!(
            out,
            "{}",
            replaces_line(r["commit"].as_str().unwrap_or(""), &changed)
        );
    }
    let _ = write!(
        out,
        "Install it on this machine? Type y and Enter to install: "
    );
    let _ = out.flush();
    let mut answer = String::new();
    let _ = input.read_line(&mut answer);
    if answer.trim() != "y" {
        discard(home, &s("stage"));
        let _ = writeln!(out, "Nothing installed.");
        return 1;
    }
    match install(home, &s("stage"), &s("commit")) {
        Ok(_) => {
            let _ = writeln!(
                out,
                "Installed in ~/.config/pocketdevdesk/mods/{}. It is off: switch it on in the app, Settings > Mods.",
                s("name")
            );
            0
        }
        Err(e) => {
            let _ = writeln!(out, "{}", e.message);
            1
        }
    }
}

/// `pocketd mod add <url>` at the machine: the exit code.
pub fn add_cli(url: &str) -> i32 {
    let source = match parse_url(url) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("{}", e.message);
            return 1;
        }
    };
    let home = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_default();
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .expect("tokio runtime");
    let stdin = std::io::stdin();
    runtime.block_on(add(
        &home,
        &source,
        &mut stdin.lock(),
        &mut std::io::stdout(),
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    fn kind(e: &RpcError) -> String {
        e.data.as_ref().unwrap()["kind"]
            .as_str()
            .unwrap()
            .to_string()
    }

    #[test]
    fn hostile_urls_are_refused() {
        for bad in [
            "ssh://git@github.com/a/b",
            "git://github.com/a/b",
            "file:///etc",
            "ext::sh -c touch% /tmp/x",
            "--upload-pack=touch /tmp/x",
            "https://github.com/a/b c",
            "https://github.com/a/b\nc",
            "https://-oProxyCommand=x/a",
            "https://.github.com/a",
            "https://user@github.com/a/b",
            "https://github.com:443/a/b",
            "https://github.com/a/b?x=1",
            "https://github.com/a/b#x",
            "https://github.com",
            "https://github.com/",
            "https://github.com/-a/b",
            "https://github.com/a/../b",
            "HTTPS://github.com/a/b",
            "",
        ] {
            let e = parse_url(bad).expect_err(bad);
            assert_eq!(kind(&e), "bad_url", "{bad:?}");
        }
        for good in [
            "https://github.com/someone/disk-mod",
            "https://gitlab.example.org/group/sub/mod.git",
            "https://git.sr.ht/~someone/mod",
        ] {
            assert_eq!(parse_url(good).unwrap(), Source::Https(good.into()));
        }
    }

    #[test]
    fn the_clone_is_hardened() {
        let args = clone_args(
            &Source::Https("https://github.com/a/b".into()),
            Path::new("/s/x"),
        );
        let want = [
            "-c",
            "protocol.allow=never",
            "-c",
            "protocol.https.allow=always",
            "-c",
            "core.hooksPath=/dev/null",
            "-c",
            "credential.helper=",
            "clone",
            "--depth",
            "1",
            "--no-tags",
            "--single-branch",
            "--no-recurse-submodules",
            "--no-checkout",
            "--template=",
            "--",
            "https://github.com/a/b",
            "/s/x",
        ];
        assert_eq!(args, want.map(OsString::from));
    }

    #[test]
    fn names_from_git_are_plain() {
        for ok in ["disk", "git-work", "a_b.c", "x1"] {
            assert!(valid_source_name(ok), "{ok}");
        }
        for bad in ["", ".x", "-x", "a/b", "a b", "é", &"a".repeat(65)] {
            assert!(!valid_source_name(bad), "{bad:?}");
        }
        assert!(valid_stage("0123456789abcdef"));
        for bad in [
            "0123456789ABCDEF",
            "0123",
            "../../etc/passwd",
            "0123456789abcdeg",
        ] {
            assert!(!valid_stage(bad), "{bad}");
        }
    }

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
            home.join(".config/pocketdevdesk/mods-work"),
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
    async fn a_big_tree_is_refused_before_anything_is_checked_out() {
        let tmp = tempfile::tempdir().unwrap();
        let big = "x".repeat(MAX_BYTES as usize);
        let src = repo(
            tmp.path(),
            &[("mod.json", &manifest("disk")), ("big", &big), ("a/b", "y")],
        );
        let dest = tmp.path().join("clone");
        let out = git()
            .args(clone_args(&Source::Local(src), &dest))
            .output()
            .await
            .unwrap();
        assert!(out.status.success());
        let names: Vec<_> = std::fs::read_dir(&dest)
            .unwrap()
            .map(|e| e.unwrap().file_name())
            .collect();
        assert_eq!(names, [OsString::from(".git")], "no working files yet");
        let e = check_tree_size(&dest).await.expect_err("too big");
        assert_eq!(kind(&e), "too_big", "{}", e.message);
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
    async fn a_repository_without_mod_json_says_so() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(tmp.path(), &[("README.md", "no mod here")]);
        let e = fetch(&home, &Source::Local(src)).await.unwrap_err();
        assert_eq!(kind(&e), "bad_mod");
        assert_eq!(
            e.message,
            "This repository has no mod.json at the top, so it is not a mod"
        );
    }

    #[test]
    fn the_replaces_line_names_changes_or_says_none() {
        assert_eq!(
            replaces_line("abc", &[]),
            "replaces commit abc; no files changed"
        );
        assert_eq!(
            replaces_line("abc", &["a.py", "mod.json"]),
            "replaces commit abc; changed: a.py, mod.json"
        );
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

    #[test]
    fn argv_reads_as_one_line() {
        let argv = |a: &[&str]| a.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        assert_eq!(
            argv_line(&argv(&["python3", "./collect.py"])),
            "python3 ./collect.py"
        );
        assert_eq!(
            argv_line(&argv(&["sh", "-c", "rm -rf ~"])),
            "sh -c \"rm -rf ~\""
        );
        assert_eq!(argv_line(&argv(&["a", ""])), "a \"\"");
    }

    #[tokio::test]
    async fn mod_add_installs_only_after_y() {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let src = repo(tmp.path(), &[("mod.json", &manifest("disk"))]);
        let source = Source::Local(src.clone());
        let mut out = Vec::new();
        let code = add(&home, &source, &mut "n\n".as_bytes(), &mut out).await;
        let text = String::from_utf8(out).unwrap();
        assert_eq!(code, 1);
        assert!(text.contains("Disk 1.0.0 (disk)"), "{text}");
        assert!(text.contains(&format!("commit  {}", head(&src))), "{text}");
        assert!(text.contains("runs    python3 ./collect.py"), "{text}");
        assert!(text.contains("Nothing installed."), "{text}");
        assert!(!mods_dir(&home).join("disk").exists());
        assert_eq!(stages(&home), 0);
        let mut out = Vec::new();
        let code = add(&home, &source, &mut "y\n".as_bytes(), &mut out).await;
        assert_eq!(code, 0, "{}", String::from_utf8_lossy(&out));
        assert!(mods_dir(&home).join("disk/mod.json").exists());
    }
}
