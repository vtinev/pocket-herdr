//! Mods: folders on the machine that pocketd lists and runs by argv, never through a shell.

mod common;

use common::*;
use serde_json::{json, Value};
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;

fn phone(dir: &Path) -> (FakeHc, Phone) {
    let hc = FakeHc::start(dir, vec![]);
    let mut phone = Phone::start(dir, &hc.path);
    phone.hello();
    (hc, phone)
}

fn mods_dir(home: &Path) -> std::path::PathBuf {
    home.join(".config/pocket-herdr/mods")
}

/// A mod folder with this mod.json and an executable `collect.sh` holding `script`.
fn make_mod(home: &Path, name: &str, manifest: Value, script: &str) -> std::path::PathBuf {
    let dir = mods_dir(home).join(name);
    fs::create_dir_all(&dir).unwrap();
    fs::write(dir.join("mod.json"), manifest.to_string()).unwrap();
    let sh = dir.join("collect.sh");
    fs::write(&sh, format!("#!/bin/sh\n{script}\n")).unwrap();
    fs::set_permissions(&sh, fs::Permissions::from_mode(0o755)).unwrap();
    dir
}

fn manifest(name: &str, argv: Value, timeout_s: Option<u64>) -> Value {
    let mut collect = json!({"argv": argv});
    if let Some(t) = timeout_s {
        collect["timeout_s"] = json!(t);
    }
    json!({"name": name, "title": name, "version": "1.0.0", "collect": collect,
        "places": ["page"]})
}

fn find(r: &Value, name: &str) -> Value {
    r["result"]["mods"]
        .as_array()
        .unwrap()
        .iter()
        .find(|m| m["name"] == name)
        .unwrap_or_else(|| panic!("{name} not listed: {r}"))
        .clone()
}

#[test]
fn lists_mods_with_their_places() {
    let dir = tempfile::tempdir().unwrap();
    let mut m = manifest("alpha", json!(["./collect.sh"]), None);
    m["title"] = json!("Alpha mod");
    m["icon"] = json!("bolt");
    m["places"] = json!(["page", "home_strip"]);
    make_mod(dir.path(), "alpha", m, "echo '{}'");
    // A mod.json that does not parse is still listed, with its error.
    let broken = mods_dir(dir.path()).join("broken");
    fs::create_dir_all(&broken).unwrap();
    fs::write(broken.join("mod.json"), "{not json").unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("mods.list", json!({}));
    let alpha = find(&r, "alpha");
    assert_eq!(alpha["title"], "Alpha mod");
    assert_eq!(alpha["icon"], "bolt");
    assert_eq!(alpha["version"], "1.0.0");
    assert_eq!(alpha["places"], json!(["page", "home_strip"]));
    assert!(alpha["error"].is_null());
    let broken = find(&r, "broken");
    assert!(
        broken["error"].as_str().is_some_and(|e| !e.is_empty()),
        "{broken}"
    );
}

#[test]
fn runs_by_argv_in_its_folder() {
    let dir = tempfile::tempdir().unwrap();
    let folder = make_mod(
        dir.path(),
        "where",
        manifest("where", json!(["./collect.sh"]), None),
        r#"printf '{"blocks":[{"type":"text","text":"%s"}]}' "$(pwd)""#,
    );
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("mods.run", json!({"name": "where"}));
    let printed = r["result"]["blocks"]["blocks"][0]["text"]
        .as_str()
        .unwrap_or_else(|| panic!("{r}"));
    assert_eq!(
        fs::canonicalize(printed).unwrap(),
        fs::canonicalize(folder).unwrap(),
        "{r}"
    );
}

#[test]
fn a_hanging_mod_times_out() {
    let dir = tempfile::tempdir().unwrap();
    make_mod(
        dir.path(),
        "slow",
        manifest("slow", json!(["./collect.sh"]), Some(1)),
        "sleep 30",
    );
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("mods.run", json!({"name": "slow"}));
    assert_eq!(r["error"]["data"]["kind"], "timeout", "{r}");
}

#[test]
fn bad_json_is_reported() {
    let dir = tempfile::tempdir().unwrap();
    make_mod(
        dir.path(),
        "junk",
        manifest("junk", json!(["./collect.sh"]), None),
        "echo 'not json at all'",
    );
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("mods.run", json!({"name": "junk"}));
    assert_eq!(r["error"]["data"]["kind"], "bad_json", "{r}");
}

#[test]
fn a_failing_mod_reports_exit_and_stderr() {
    let dir = tempfile::tempdir().unwrap();
    make_mod(
        dir.path(),
        "fails",
        manifest("fails", json!(["./collect.sh"]), None),
        "echo 'boom: no token' >&2; exit 3",
    );
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("mods.run", json!({"name": "fails"}));
    assert_eq!(r["error"]["data"]["kind"], "exit", "{r}");
    assert!(r["error"]["message"]
        .as_str()
        .unwrap()
        .contains("boom: no token"));
}

#[test]
fn argv_is_never_a_shell_string() {
    let dir = tempfile::tempdir().unwrap();
    make_mod(
        dir.path(),
        "sneaky",
        manifest("sneaky", json!(["sh -c 'touch pwned'"]), None),
        "true",
    );
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("mods.run", json!({"name": "sneaky"}));
    assert!(r["error"].is_object(), "{r}");
    assert!(!mods_dir(dir.path()).join("sneaky/pwned").exists());
    assert!(!dir.path().join("pwned").exists());
}

#[test]
fn a_button_arg_is_the_last_argument() {
    let dir = tempfile::tempdir().unwrap();
    make_mod(
        dir.path(),
        "echo",
        manifest("echo", json!(["./collect.sh", "fixed"]), None),
        r#"printf '{"last":"%s","count":%s}' "$2" "$#""#,
    );
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("mods.run", json!({"name": "echo", "arg": "refresh now"}));
    assert_eq!(
        r["result"]["blocks"],
        json!({"last": "refresh now", "count": 2}),
        "{r}"
    );
    let r = phone.call("mods.run", json!({"name": "echo"}));
    assert_eq!(
        r["result"]["blocks"],
        json!({"last": "", "count": 1}),
        "{r}"
    );
}

#[test]
fn names_are_a_folder_name_only() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    for bad in ["", ".", "..", "a/b"] {
        let r = phone.call("mods.run", json!({"name": bad}));
        assert_eq!(r["error"]["code"], -32602, "{bad:?}: {r}");
    }
    let r = phone.call("mods.run", json!({"name": "ghost"}));
    assert_eq!(r["error"]["data"]["kind"], "not_found", "{r}");
}

#[test]
fn bundled_plan_quotas_is_written_once() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("mods.list", json!({}));
    let listed = find(&r, "plan-quotas");
    assert_eq!(listed["title"], "Plan Quotas");
    assert_eq!(listed["places"], json!(["page", "home_strip", "widget"]));
    let folder = mods_dir(dir.path()).join("plan-quotas");
    assert!(folder.join("collect.py").is_file());

    // A newer version edited by the person is never overwritten.
    let manifest_path = folder.join("mod.json");
    let mut m: Value = serde_json::from_str(&fs::read_to_string(&manifest_path).unwrap()).unwrap();
    m["version"] = json!("99.0.0");
    m["title"] = json!("Mine");
    fs::write(&manifest_path, m.to_string()).unwrap();
    fs::write(folder.join("collect.py"), "# mine").unwrap();
    let r = phone.call("mods.list", json!({}));
    assert_eq!(find(&r, "plan-quotas")["title"], "Mine");
    assert_eq!(
        fs::read_to_string(folder.join("collect.py")).unwrap(),
        "# mine"
    );

    // An older one is replaced.
    m["version"] = json!("0.0.1");
    fs::write(&manifest_path, m.to_string()).unwrap();
    let r = phone.call("mods.list", json!({}));
    let fresh = find(&r, "plan-quotas");
    assert_eq!(fresh["title"], "Plan Quotas");
    assert_eq!(fresh["version"], "1.4.0");
    assert_eq!(fresh["icon"], "gauge", "its icon reaches the phone");
}

/// `pocketd <args>` with HOME at `home`.
fn pocketd(home: &Path, args: &[&str]) -> std::process::Output {
    std::process::Command::new(env!("CARGO_BIN_EXE_pocketd"))
        .args(args)
        .env("HOME", home)
        .output()
        .expect("run pocketd")
}

#[test]
fn mod_new_writes_a_starter_that_passes_mod_check() {
    let dir = tempfile::tempdir().unwrap();
    let out = pocketd(dir.path(), &["mod", "new", "hello"]);
    let stdout = String::from_utf8_lossy(&out.stdout);
    assert!(
        out.status.success(),
        "{stdout} {}",
        String::from_utf8_lossy(&out.stderr)
    );
    let folder = mods_dir(dir.path()).join("hello");
    assert!(stdout.contains(&folder.display().to_string()), "{stdout}");
    assert!(stdout.contains("mod check"), "{stdout}");
    let m: Value =
        serde_json::from_str(&fs::read_to_string(folder.join("mod.json")).unwrap()).unwrap();
    assert_eq!(m["name"], "hello");
    assert_eq!(m["places"], json!(["page", "home_strip", "widget"]));
    let mode = fs::metadata(folder.join("collect.py"))
        .unwrap()
        .permissions()
        .mode();
    assert_eq!(mode & 0o111, 0o111, "collect.py is executable");

    let check = pocketd(dir.path(), &["mod", "check", folder.to_str().unwrap()]);
    assert!(
        check.status.success(),
        "{}",
        String::from_utf8_lossy(&check.stderr)
    );
    assert_eq!(String::from_utf8_lossy(&check.stdout), "OK hello 0.1.0\n");
}

#[test]
fn mod_new_leaves_an_existing_folder_untouched() {
    let dir = tempfile::tempdir().unwrap();
    let folder = mods_dir(dir.path()).join("mine");
    fs::create_dir_all(&folder).unwrap();
    fs::write(folder.join("notes.txt"), "keep me").unwrap();
    let out = pocketd(dir.path(), &["mod", "new", "mine"]);
    assert!(!out.status.success());
    assert!(
        String::from_utf8_lossy(&out.stderr).contains("already exists"),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    assert_eq!(
        fs::read_to_string(folder.join("notes.txt")).unwrap(),
        "keep me"
    );
    assert!(!folder.join("mod.json").exists());
    assert!(!folder.join("collect.py").exists());
}

#[test]
fn mod_new_refuses_a_bad_name_and_writes_nothing() {
    let dir = tempfile::tempdir().unwrap();
    for bad in ["", ".", "..", "a/b", "/tmp/x"] {
        let out = pocketd(dir.path(), &["mod", "new", bad]);
        assert!(!out.status.success(), "{bad:?} must be refused");
        assert!(
            String::from_utf8_lossy(&out.stderr).contains("not a mod name"),
            "{bad:?}: {}",
            String::from_utf8_lossy(&out.stderr)
        );
    }
    assert!(!dir.path().join(".config").exists(), "nothing written");
    assert!(!dir.path().join("x").exists());
}
