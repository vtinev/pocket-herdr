//! Mods: folders at `~/.config/pocketdevdesk/mods/<name>/` with a `mod.json`. pocketd lists
//! them and runs their `collect` by argv, never through a shell, with a timeout and caps.

use crate::wire_io::{RpcError, INVALID_PARAMS};
use serde::Deserialize;
use serde_json::{json, Value};
use std::path::{Component, Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncReadExt};
use tokio::process::Command;

pub const MODS_ERROR: i64 = -32061;
/// Output past this is a mod gone wrong, not a view.
pub const MAX_OUTPUT: usize = 1024 * 1024;
const MAX_STDERR: usize = 64 * 1024;
const DEFAULT_TIMEOUT_S: u64 = 20;
const MAX_TIMEOUT_S: u64 = 60;

const BUNDLED_NAME: &str = "plan-quotas";
const BUNDLED_MANIFEST: &str = include_str!("../../../mods/plan-quotas/mod.json");
const BUNDLED_COLLECT: &str = include_str!("../../../mods/plan-quotas/collect.py");

#[derive(Debug, Deserialize)]
pub struct Manifest {
    pub title: String,
    #[serde(default)]
    pub icon: Option<String>,
    pub version: String,
    pub collect: Collect,
    #[serde(default)]
    pub places: Vec<String>,
    /// Settings the person sets on the phone; each reaches `collect` as
    /// `POCKETDEVDESK_OPT_<KEY>`.
    #[serde(default)]
    pub options: Vec<ModOption>,
}

#[derive(Debug, Deserialize, serde::Serialize)]
pub struct ModOption {
    pub key: String,
    pub label: String,
    #[serde(rename = "type")]
    pub kind: String,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub choices: Vec<String>,
    #[serde(default)]
    pub default: String,
}

/// The longest option value the phone may send.
const MAX_OPTION: usize = 200;

/// Whether `v` is a value `o` accepts.
fn option_value_ok(o: &ModOption, v: &str) -> bool {
    match o.kind.as_str() {
        "switch" => v == "true" || v == "false",
        "choice" => o.choices.iter().any(|c| c == v),
        _ => v.chars().count() <= MAX_OPTION && !v.chars().any(char::is_control),
    }
}

/// Checks the declared options and fills an empty default: `false` for a switch, the
/// first choice for a choice.
fn check_options(options: &mut [ModOption]) -> Result<(), String> {
    let mut seen = std::collections::HashSet::new();
    for o in options {
        let key_ok = !o.key.is_empty()
            && o.key.len() <= 32
            && o.key
                .bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_');
        if !key_ok || !seen.insert(o.key.clone()) {
            return Err(format!(
                "mod.json: option key {:?}: a-z, 0-9 and _, once each",
                o.key
            ));
        }
        match o.kind.as_str() {
            "switch" | "text" => {}
            "choice" if !o.choices.is_empty() => {}
            "choice" => return Err(format!("mod.json: option {}: choices is empty", o.key)),
            _ => {
                return Err(format!(
                    "mod.json: option {}: type is switch, choice or text",
                    o.key
                ))
            }
        }
        if o.default.is_empty() {
            o.default = match o.kind.as_str() {
                "switch" => "false".into(),
                "choice" => o.choices[0].clone(),
                _ => String::new(),
            };
        }
        if !option_value_ok(o, &o.default) {
            return Err(format!(
                "mod.json: option {}: default is not one of its values",
                o.key
            ));
        }
    }
    Ok(())
}

/// The environment for one run: every declared option, the person's value or its
/// default. A key the mod did not declare, or a value it does not accept, is refused.
pub fn option_env(
    declared: &[ModOption],
    given: &serde_json::Map<String, Value>,
) -> Result<Vec<(String, String)>, RpcError> {
    for (k, v) in given {
        let Some(o) = declared.iter().find(|o| &o.key == k) else {
            return Err(RpcError::new(
                INVALID_PARAMS,
                format!("options: no option {k}"),
            ));
        };
        if !v.as_str().is_some_and(|v| option_value_ok(o, v)) {
            return Err(RpcError::new(
                INVALID_PARAMS,
                format!("options.{k}: not a value it accepts"),
            ));
        }
    }
    Ok(declared
        .iter()
        .map(|o| {
            let v = given
                .get(&o.key)
                .and_then(Value::as_str)
                .unwrap_or(&o.default);
            (
                format!("POCKETDEVDESK_OPT_{}", o.key.to_ascii_uppercase()),
                v.to_string(),
            )
        })
        .collect())
}

#[derive(Debug, Deserialize)]
pub struct Collect {
    pub argv: Vec<String>,
    #[serde(default)]
    pub timeout_s: Option<u64>,
}

pub fn mods_dir(home: &Path) -> PathBuf {
    home.join(".config/pocketdevdesk/mods")
}

/// A mod is a folder name: no path, never `.` or `..`.
pub fn valid_name(name: &str) -> bool {
    !name.is_empty() && !name.contains('/') && name != "." && name != ".."
}

pub(crate) fn mods_error(kind: &str, message: impl Into<String>) -> RpcError {
    RpcError::new(MODS_ERROR, message).with_data(json!({"kind": kind}))
}

pub(crate) fn read_manifest(dir: &Path) -> Result<Manifest, String> {
    let text =
        std::fs::read_to_string(dir.join("mod.json")).map_err(|e| format!("mod.json: {e}"))?;
    let mut m: Manifest = serde_json::from_str(&text).map_err(|e| format!("mod.json: {e}"))?;
    if m.collect.argv.is_empty() || m.collect.argv[0].is_empty() {
        return Err("mod.json: collect.argv is empty".into());
    }
    check_options(&mut m.options)?;
    Ok(m)
}

/// `1.2.3` as numbers; a part that is not a number counts as 0.
fn version_key(v: &str) -> Vec<u64> {
    v.split('.')
        .map(|p| p.trim().parse().unwrap_or(0))
        .collect()
}

fn older(have: &str, bundled: &str) -> bool {
    let (mut a, mut b) = (version_key(have), version_key(bundled));
    let n = a.len().max(b.len());
    a.resize(n, 0);
    b.resize(n, 0);
    a < b
}

const BUNDLED_MARKER: &str = ".pocket-gallery.json";

/// The digest gallery.rs uses, over what is in the folder now (marker and settings aside).
fn folder_digest(dir: &Path) -> Option<String> {
    let mut files = Vec::new();
    for entry in std::fs::read_dir(dir).ok()?.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        if name == BUNDLED_MARKER || name == "config.json" {
            continue;
        }
        if !entry.file_type().ok()?.is_file() {
            return None;
        }
        files.push((name, std::fs::read(entry.path()).ok()?));
    }
    Some(crate::gallery::digest(&files))
}

/// Folder digests of every plan-quotas version pocketd has shipped (mod.json and
/// collect.py only). A folder written before the marker existed is pocketd's own when it
/// still matches one of these. Add the digest of each release that changes the files.
const SHIPPED_DIGESTS: [&str; 4] = [
    "sha256:1f54b12cf3487d0963ac3c3350307ac5978b7f34b4169039d7dd175bc760123a",
    "sha256:c03cb9f94b6f74bf80b9363c7790811093347011bda2bce36067d7a09bef0d6a",
    "sha256:3c03fc252133e5fadd51da3dc41a8a7196203219482a83083f274e73f3f00c34",
    "sha256:b4bc2cc53a10691d8ffb5076261a410dfe33d165c398e43da10af3cb08d03b59",
];

fn bundled_files() -> Vec<(String, Vec<u8>)> {
    vec![
        ("mod.json".to_string(), BUNDLED_MANIFEST.as_bytes().to_vec()),
        (
            "collect.py".to_string(),
            BUNDLED_COLLECT.as_bytes().to_vec(),
        ),
    ]
}

/// Write the bundled mod when its folder is missing, or is still exactly what pocketd
/// wrote (its marker digest, or a shipped digest when it has no marker) and is older or
/// differs from what is bundled now. Edited, newer or linked folders are never touched.
pub(crate) fn ensure_bundled(home: &Path) {
    let dir = mods_dir(home).join(BUNDLED_NAME);
    let bundled: Manifest = match serde_json::from_str(BUNDLED_MANIFEST) {
        Ok(m) => m,
        Err(_) => return,
    };
    let write = match std::fs::symlink_metadata(&dir) {
        Err(_) => true,
        Ok(m) if !m.is_dir() => false,
        Ok(_) => {
            let marked = std::fs::read(dir.join(BUNDLED_MARKER))
                .ok()
                .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
                .and_then(|v| v["digest"].as_str().map(str::to_string));
            let have = std::fs::read_to_string(dir.join("mod.json"))
                .ok()
                .and_then(|t| serde_json::from_str::<Manifest>(&t).ok());
            let now = folder_digest(&dir);
            match (now, have) {
                (Some(now), Some(have)) => {
                    let ours = match &marked {
                        Some(d) => *d == now,
                        None => SHIPPED_DIGESTS.contains(&now.as_str()),
                    };
                    let current = crate::gallery::digest(&bundled_files());
                    ours && (older(&have.version, &bundled.version)
                        || (!older(&bundled.version, &have.version) && now != current)
                        || marked.is_none())
                }
                _ => false,
            }
        }
    };
    if !write {
        return;
    }
    if std::fs::create_dir_all(&dir).is_err() {
        return;
    }
    let collect = dir.join("collect.py");
    if std::fs::write(&collect, BUNDLED_COLLECT).is_ok() {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(&collect, std::fs::Permissions::from_mode(0o755));
        let files = bundled_files();
        let marker = json!({"id": BUNDLED_NAME, "version": bundled.version,
            "digest": crate::gallery::digest(&files)});
        let _ = std::fs::write(dir.join(BUNDLED_MARKER), marker.to_string());
        // mod.json last: a half-written folder is tried again next time.
        let _ = std::fs::write(dir.join("mod.json"), BUNDLED_MANIFEST);
    }
}

/// Every folder under the mods folder, a broken one with its `error`.
pub fn list(home: &Path) -> Value {
    ensure_bundled(home);
    crate::mod_source::clear_stale_stages(home, std::time::SystemTime::now());
    let mut found: Vec<(String, Value)> = Vec::new();
    if let Ok(read) = std::fs::read_dir(mods_dir(home)) {
        for entry in read.flatten() {
            let path = entry.path();
            if !path.is_dir() {
                continue;
            }
            let name = entry.file_name().to_string_lossy().into_owned();
            // Installed from git: its recorded digest, so the phone keeps its switch per
            // digest and a replaced mod starts off.
            let digest = crate::mod_source::read_origin(&path).map(|o| o["digest"].clone());
            let item = match read_manifest(&path) {
                Ok(m) => json!({"name": name, "title": m.title, "icon": m.icon,
                    "version": m.version, "places": m.places, "digest": digest,
                    "options": m.options}),
                Err(e) => json!({"name": name, "title": name, "icon": null,
                    "version": "", "places": [], "error": e}),
            };
            found.push((name, item));
        }
    }
    found.sort_by(|a, b| a.0.cmp(&b.0));
    json!({"mods": found.into_iter().map(|f| f.1).collect::<Vec<_>>()})
}

/// Run a mod by folder name. `arg` (from a button) goes last in argv; `options` are the
/// person's settings, checked against what its mod.json declares.
pub async fn run(
    home: &Path,
    name: &str,
    arg: Option<&str>,
    options: &serde_json::Map<String, Value>,
) -> Result<Value, RpcError> {
    if !valid_name(name) {
        return Err(RpcError::new(INVALID_PARAMS, "name: a mod folder name"));
    }
    let dir = mods_dir(home).join(name);
    if !dir.is_dir() {
        return Err(mods_error("not_found", format!("no mod {name}")));
    }
    let manifest = read_manifest(&dir).map_err(|e| mods_error("bad_json", e))?;
    let env = option_env(&manifest.options, options)?;
    collect(&dir, &manifest.collect, arg, &env).await
}

/// The first 300 characters, for a message that fits a toast.
fn clip(s: &str) -> String {
    s.trim().chars().take(300).collect()
}

async fn read_capped<R: AsyncRead + Unpin>(r: Option<R>, cap: usize, drain: bool) -> Vec<u8> {
    let Some(mut r) = r else { return Vec::new() };
    let mut buf = Vec::new();
    let mut chunk = [0u8; 8192];
    while let Ok(n) = r.read(&mut chunk).await {
        if n == 0 {
            break;
        }
        if buf.len() < cap {
            buf.extend_from_slice(&chunk[..n.min(cap - buf.len())]);
        }
        // Stdout past its cap is already an error: stop reading, the caller kills the mod.
        if buf.len() >= cap && !drain {
            break;
        }
    }
    buf
}

/// Run `collect` once: argv only, in the mod folder, with a timeout, and parse what it prints.
pub async fn collect(
    dir: &Path,
    c: &Collect,
    arg: Option<&str>,
    env: &[(String, String)],
) -> Result<Value, RpcError> {
    let program = &c.argv[0];
    let program: PathBuf = if program.starts_with("./") {
        let p = Path::new(program);
        if p.components().any(|c| matches!(c, Component::ParentDir)) {
            return Err(mods_error(
                "exit",
                "collect.argv[0]: must stay in the mod folder",
            ));
        }
        dir.join(p)
    } else {
        PathBuf::from(program)
    };
    let timeout = Duration::from_secs(
        c.timeout_s
            .unwrap_or(DEFAULT_TIMEOUT_S)
            .clamp(1, MAX_TIMEOUT_S),
    );
    let mut cmd = Command::new(&program);
    cmd.args(&c.argv[1..]);
    if let Some(a) = arg {
        cmd.arg(a);
    }
    // Bytecode next to the script would change the folder's digest.
    cmd.env("PYTHONDONTWRITEBYTECODE", "1");
    cmd.envs(env.iter().map(|(k, v)| (k, v)));
    let mut child = cmd
        .current_dir(dir)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .spawn()
        .map_err(|e| mods_error("exit", format!("cannot start {}: {e}", c.argv[0])))?;
    let (stdout, stderr) = (child.stdout.take(), child.stderr.take());
    let work = async {
        let (out, err) = tokio::join!(
            read_capped(stdout, MAX_OUTPUT + 1, false),
            read_capped(stderr, MAX_STDERR, true)
        );
        if out.len() > MAX_OUTPUT {
            let _ = child.kill().await;
            return (out, err, None);
        }
        let status = child.wait().await.ok();
        (out, err, status)
    };
    let Ok((out, err, status)) = tokio::time::timeout(timeout, work).await else {
        // Dropping `child` kills it (kill_on_drop).
        return Err(mods_error(
            "timeout",
            format!("timed out after {}s", timeout.as_secs()),
        ));
    };
    if out.len() > MAX_OUTPUT {
        return Err(mods_error("bad_json", "output is over 1 MiB"));
    }
    match status {
        Some(s) if s.success() => {}
        s => {
            let stderr = clip(&String::from_utf8_lossy(&err));
            let message = if stderr.is_empty() {
                match s.and_then(|s| s.code()) {
                    Some(code) => format!("exited with status {code}"),
                    None => "ended by a signal".into(),
                }
            } else {
                stderr
            };
            return Err(mods_error("exit", message));
        }
    }
    serde_json::from_slice::<Value>(&out)
        .map_err(|e| mods_error("bad_json", clip(&format!("not JSON: {e}"))))
}

/// `pocketd mod check <dir>`: the manifest reads, collect runs once, it prints a JSON
/// object or array. Prints OK or the problem; the exit code says which.
pub fn check(dir: &Path) -> i32 {
    let manifest = match read_manifest(dir) {
        Ok(m) => m,
        Err(e) => {
            eprintln!("{e}");
            return 1;
        }
    };
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .expect("tokio runtime");
    let dir = std::fs::canonicalize(dir).unwrap_or_else(|_| dir.to_path_buf());
    let env = option_env(&manifest.options, &serde_json::Map::new()).unwrap_or_default();
    match runtime.block_on(collect(&dir, &manifest.collect, None, &env)) {
        Ok(v) if v.is_object() || v.is_array() => {
            println!("OK {} {}", manifest.title, manifest.version);
            0
        }
        Ok(_) => {
            eprintln!("collect printed JSON, but not an object or an array");
            1
        }
        Err(e) => {
            let kind = e
                .data
                .as_ref()
                .and_then(|d| d["kind"].as_str())
                .unwrap_or("error");
            eprintln!("collect failed ({kind}): {}", e.message);
            1
        }
    }
}

/// What `pocketd mod new` writes as `collect.py`: the Disk example with every block.
const STARTER_COLLECT: &str = include_str!("starter/collect.py");

/// `pocketd mod new <name>`: a starter mod that works as written, in a folder that did not
/// exist. Returns the folder. Never touches a folder that exists.
pub fn new_mod(home: &Path, name: &str) -> Result<PathBuf, String> {
    if !valid_name(name) {
        return Err(format!(
            "{name:?} is not a mod name: one folder name, no '/', not '.' or '..'"
        ));
    }
    let root = mods_dir(home);
    std::fs::create_dir_all(&root).map_err(|e| format!("{}: {e}", root.display()))?;
    let dir = root.join(name);
    // create_dir, not create_dir_all: it fails on a folder that exists, which stays untouched.
    std::fs::create_dir(&dir).map_err(|e| match e.kind() {
        std::io::ErrorKind::AlreadyExists => {
            format!("{} already exists; pick another name", dir.display())
        }
        _ => format!("{}: {e}", dir.display()),
    })?;
    let manifest = json!({
        "name": name,
        "title": name,
        "version": "0.1.0",
        "icon": "disk",
        "collect": {"argv": ["python3", "./collect.py"], "timeout_s": 20},
        "places": ["page", "home_strip", "widget"],
    });
    let collect = dir.join("collect.py");
    let write = || -> std::io::Result<()> {
        use std::os::unix::fs::PermissionsExt;
        std::fs::write(&collect, STARTER_COLLECT)?;
        std::fs::set_permissions(&collect, std::fs::Permissions::from_mode(0o755))?;
        let text = serde_json::to_string_pretty(&manifest).map_err(std::io::Error::other)?;
        std::fs::write(dir.join("mod.json"), text + "\n")
    };
    write().map_err(|e| format!("{}: {e}", dir.display()))?;
    Ok(dir)
}

/// The CLI side of [new_mod]: prints the folder and how to try it; the exit code.
pub fn new_cli(name: &str) -> i32 {
    let Some(home) = std::env::var_os("HOME").map(PathBuf::from) else {
        eprintln!("HOME is not set");
        return 1;
    };
    match new_mod(&home, name) {
        Ok(dir) => {
            let exe = std::env::current_exe()
                .map(|p| p.display().to_string())
                .unwrap_or_else(|_| "pocketd".into());
            println!("Made {}", dir.display());
            println!("Try it:");
            println!("  python3 {}/collect.py", dir.display());
            println!("  {exe} mod check {}", dir.display());
            0
        }
        Err(e) => {
            eprintln!("{e}");
            1
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn versions_compare_by_number_not_text() {
        assert!(older("0.9.0", "1.0.0"));
        assert!(older("1.0", "1.0.1"));
        assert!(!older("1.0.0", "1.0.0"));
        assert!(!older("1.10.0", "1.9.0"));
    }

    #[test]
    fn names_are_one_folder_level() {
        assert!(valid_name("plan-quotas"));
        for bad in ["", ".", "..", "a/b", "/x"] {
            assert!(!valid_name(bad), "{bad:?}");
        }
    }

    #[test]
    fn the_current_bundled_files_are_a_shipped_digest() {
        // Fails when the bundled files change without their digest joining the list.
        assert!(SHIPPED_DIGESTS.contains(&crate::gallery::digest(&bundled_files()).as_str()));
    }

    #[test]
    fn a_folder_without_a_marker_is_updated_only_when_it_is_a_shipped_version() {
        let home = tempfile::tempdir().unwrap();
        ensure_bundled(home.path());
        let dir = mods_dir(home.path()).join(BUNDLED_NAME);
        // A pre-marker install of a shipped version gets its marker back.
        std::fs::remove_file(dir.join(BUNDLED_MARKER)).unwrap();
        ensure_bundled(home.path());
        assert!(dir.join(BUNDLED_MARKER).is_file());
        // An edited pre-marker folder is left alone.
        std::fs::remove_file(dir.join(BUNDLED_MARKER)).unwrap();
        std::fs::write(dir.join("collect.py"), "# mine").unwrap();
        ensure_bundled(home.path());
        assert!(!dir.join(BUNDLED_MARKER).exists());
        assert_eq!(
            std::fs::read_to_string(dir.join("collect.py")).unwrap(),
            "# mine"
        );
    }

    #[test]
    fn same_version_with_changed_files_is_rewritten_when_untouched() {
        let home = tempfile::tempdir().unwrap();
        ensure_bundled(home.path());
        let dir = mods_dir(home.path()).join(BUNDLED_NAME);
        // What an earlier build of this version wrote: marker matches the folder.
        std::fs::write(dir.join("collect.py"), "# older build").unwrap();
        let mut marker: Value =
            serde_json::from_slice(&std::fs::read(dir.join(BUNDLED_MARKER)).unwrap()).unwrap();
        marker["digest"] = json!(folder_digest(&dir).unwrap());
        std::fs::write(dir.join(BUNDLED_MARKER), marker.to_string()).unwrap();
        ensure_bundled(home.path());
        assert_eq!(
            std::fs::read_to_string(dir.join("collect.py")).unwrap(),
            BUNDLED_COLLECT
        );
        // Edited after we wrote it (marker no longer matches): kept.
        std::fs::write(dir.join("collect.py"), "# mine").unwrap();
        ensure_bundled(home.path());
        assert_eq!(
            std::fs::read_to_string(dir.join("collect.py")).unwrap(),
            "# mine"
        );
    }

    #[test]
    fn an_edited_bundled_collect_survives_and_a_linked_folder_is_not_written() {
        let home = tempfile::tempdir().unwrap();
        ensure_bundled(home.path());
        let dir = mods_dir(home.path()).join(BUNDLED_NAME);
        // Pretend an older version was installed, then the owner edited collect.py.
        let old = BUNDLED_MANIFEST.replacen(
            &format!(
                "\"version\": \"{}\"",
                serde_json::from_str::<Manifest>(BUNDLED_MANIFEST)
                    .unwrap()
                    .version
            ),
            "\"version\": \"0.0.1\"",
            1,
        );
        std::fs::write(dir.join("mod.json"), &old).unwrap();
        std::fs::write(dir.join("collect.py"), "# mine").unwrap();
        ensure_bundled(home.path());
        assert_eq!(
            std::fs::read_to_string(dir.join("collect.py")).unwrap(),
            "# mine"
        );

        // An older version that is still exactly what we wrote is replaced.
        std::fs::remove_dir_all(&dir).unwrap();
        ensure_bundled(home.path());
        std::fs::write(dir.join("mod.json"), &old).unwrap();
        let marker: Value =
            serde_json::from_slice(&std::fs::read(dir.join(BUNDLED_MARKER)).unwrap()).unwrap();
        let mut marker = marker;
        marker["digest"] = json!(folder_digest(&dir).unwrap());
        std::fs::write(dir.join(BUNDLED_MARKER), marker.to_string()).unwrap();
        ensure_bundled(home.path());
        assert_eq!(
            std::fs::read_to_string(dir.join("mod.json")).unwrap(),
            BUNDLED_MANIFEST
        );

        let h2 = tempfile::tempdir().unwrap();
        let target = h2.path().join("elsewhere");
        std::fs::create_dir_all(&target).unwrap();
        std::fs::create_dir_all(mods_dir(h2.path())).unwrap();
        std::os::unix::fs::symlink(&target, mods_dir(h2.path()).join(BUNDLED_NAME)).unwrap();
        ensure_bundled(h2.path());
        assert_eq!(std::fs::read_dir(&target).unwrap().count(), 0);
    }
}
