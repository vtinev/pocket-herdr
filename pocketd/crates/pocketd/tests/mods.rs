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
    home.join(".config/pocketdevdesk/mods")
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
fn python_is_told_not_to_write_bytecode_into_the_mod_folder() {
    let dir = tempfile::tempdir().unwrap();
    make_mod(
        dir.path(),
        "env",
        manifest("env", json!(["./collect.sh"]), None),
        r#"printf '{"blocks":[{"type":"text","text":"%s"}]}' "$PYTHONDONTWRITEBYTECODE""#,
    );
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("mods.run", json!({"name": "env"}));
    assert_eq!(r["result"]["blocks"]["blocks"][0]["text"], "1", "{r}");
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

/// Whether `pid` still runs (a zombie waiting for its reaper does not).
fn running(pid: i32) -> bool {
    fs::read_to_string(format!("/proc/{pid}/stat"))
        .ok()
        .and_then(|s| s.rsplit_once(") ").map(|(_, rest)| rest.to_string()))
        .is_some_and(|rest| !rest.starts_with('Z'))
}

#[test]
fn a_timeout_ends_what_the_mod_started_too() {
    let dir = tempfile::tempdir().unwrap();
    let folder = make_mod(
        dir.path(),
        "spawner",
        manifest("spawner", json!(["./collect.sh"]), Some(1)),
        "sleep 300 & echo $! > child.pid; wait",
    );
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("mods.run", json!({"name": "spawner"}));
    assert_eq!(r["error"]["data"]["kind"], "timeout", "{r}");
    let pid: i32 = fs::read_to_string(folder.join("child.pid"))
        .unwrap()
        .trim()
        .parse()
        .unwrap();
    // Polled, not slept: the kill and the reaping take their own time.
    let start = std::time::Instant::now();
    while running(pid) && start.elapsed() < WAIT {
        std::thread::yield_now();
    }
    let left = running(pid);
    if left {
        // The test started it: it may end it, so a failure leaves nothing behind.
        unsafe { libc::kill(pid, libc::SIGKILL) };
    }
    assert!(!left, "the background sleep outlived the mod's timeout");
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
fn options_reach_the_program_in_its_environment_and_only_declared_ones() {
    let dir = tempfile::tempdir().unwrap();
    let mut m = manifest("opts", json!(["./collect.sh"]), None);
    m["options"] = json!([
        {"key": "compact", "label": "Compact", "type": "switch"},
        {"key": "unit", "label": "Unit", "type": "choice", "choices": ["mb", "gb"]},
        {"key": "root", "label": "Folder", "type": "text", "default": "~/src"},
    ]);
    make_mod(
        dir.path(),
        "opts",
        m,
        r#"printf '{"c":"%s","u":"%s","r":"%s"}' "$POCKETDEVDESK_OPT_COMPACT" "$POCKETDEVDESK_OPT_UNIT" "$POCKETDEVDESK_OPT_ROOT""#,
    );
    let (_hc, mut phone) = phone(dir.path());
    // Listed with the defaults filled in, so the phone shows what the program gets.
    let listed = find(&phone.call("mods.list", json!({})), "opts");
    assert_eq!(listed["options"][0]["default"], "false", "{listed}");
    assert_eq!(listed["options"][1]["default"], "mb", "{listed}");
    let r = phone.call("mods.run", json!({"name": "opts"}));
    assert_eq!(
        r["result"]["blocks"],
        json!({"c": "false", "u": "mb", "r": "~/src"}),
        "{r}"
    );
    // A value with shell characters is only ever a value.
    let r = phone.call(
        "mods.run",
        json!({"name": "opts", "options": {"compact": "true", "unit": "gb", "root": "$(touch pwned)"}}),
    );
    assert_eq!(
        r["result"]["blocks"],
        json!({"c": "true", "u": "gb", "r": "$(touch pwned)"}),
        "{r}"
    );
    assert!(!mods_dir(dir.path()).join("opts/pwned").exists());
    for bad in [
        json!({"path": "/tmp"}),
        json!({"unit": "tb"}),
        json!({"compact": "yes"}),
        json!({"root": "a\nb"}),
        json!({"root": 5}),
    ] {
        let r = phone.call("mods.run", json!({"name": "opts", "options": bad}));
        assert_eq!(r["error"]["code"], -32602, "{bad}: {r}");
    }
}

#[test]
fn a_bad_option_declaration_is_listed_as_the_mods_error() {
    let dir = tempfile::tempdir().unwrap();
    for (name, opt) in [
        (
            "upper",
            json!({"key": "Path", "label": "x", "type": "text"}),
        ),
        ("kind", json!({"key": "a", "label": "x", "type": "number"})),
        (
            "nochoice",
            json!({"key": "a", "label": "x", "type": "choice"}),
        ),
        (
            "baddefault",
            json!({"key": "a", "label": "x", "type": "choice", "choices": ["b"], "default": "c"}),
        ),
    ] {
        let mut m = manifest(name, json!(["./collect.sh"]), None);
        m["options"] = json!([opt]);
        make_mod(dir.path(), name, m, "echo '{}'");
    }
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("mods.list", json!({}));
    for name in ["upper", "kind", "nochoice", "baddefault"] {
        let m = find(&r, name);
        assert!(
            m["error"].as_str().is_some_and(|e| e.contains("option")),
            "{m}"
        );
    }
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

    // An older one the person edited is kept too (the unit test covers replacing an
    // untouched one).
    m["version"] = json!("0.0.1");
    fs::write(&manifest_path, m.to_string()).unwrap();
    let r = phone.call("mods.list", json!({}));
    assert_eq!(find(&r, "plan-quotas")["version"], "0.0.1");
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

/// The gallery mods' source folders, `pocketd/mods/<id>`.
fn gallery_src(id: &str) -> std::path::PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../mods")
        .join(id)
}

/// Runs a gallery mod's collect.py with HOME at `home`, and parses what it prints.
fn run_collect(id: &str, home: &Path, env: &[(&str, &str)]) -> Value {
    let out = std::process::Command::new("python3")
        .arg(gallery_src(id).join("collect.py"))
        .env("HOME", home)
        .envs(env.iter().copied())
        .output()
        .expect("python3");
    assert!(
        out.status.success(),
        "{id}: {}",
        String::from_utf8_lossy(&out.stderr)
    );
    serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{id}: {e}"))
}

#[test]
fn the_gallery_mods_pass_mod_check() {
    // Plan Quotas is left out: it looks for every agent installed on this machine.
    let home = tempfile::tempdir().unwrap();
    for id in ["disk", "git-work", "system-load"] {
        let dir = gallery_src(id);
        let out = pocketd(home.path(), &["mod", "check", dir.to_str().unwrap()]);
        assert!(
            out.status.success(),
            "{id}: {}",
            String::from_utf8_lossy(&out.stderr)
        );
        assert!(String::from_utf8_lossy(&out.stdout).starts_with("OK "));
        let m: Value =
            serde_json::from_str(&fs::read_to_string(dir.join("mod.json")).unwrap()).unwrap();
        assert_eq!(m["name"], id);
        assert_eq!(m["places"], json!(["page", "home_strip", "widget"]), "{id}");
    }
}

#[test]
fn disk_prints_a_strip_blocks_and_a_stat_widget() {
    let home = tempfile::tempdir().unwrap();
    let v = run_collect("disk", home.path(), &[]);
    assert!(v["strip"]["text"].as_str().unwrap().starts_with("Disk "));
    assert!(!v["blocks"].as_array().unwrap().is_empty());
    assert_eq!(v["widget"]["type"], "stat");
    let items = v["widget"]["items"].as_array().unwrap();
    assert!((1..=3).contains(&items.len()), "{v}");
    for i in items {
        assert!(i["label"].is_string() && i["value"].is_string(), "{i}");
    }
}

#[test]
fn system_load_prints_meters_or_says_it_has_no_proc() {
    let home = tempfile::tempdir().unwrap();
    let v = run_collect("system-load", home.path(), &[]);
    assert!(v["strip"]["text"].as_str().unwrap().starts_with("Load "));
    assert!(["ok", "warn"].contains(&v["strip"]["tone"].as_str().unwrap()));
    assert_eq!(v["widget"]["type"], "meters");
    let items = v["widget"]["items"].as_array().unwrap();
    assert!((2..=4).contains(&items.len()), "{v}");
    for i in items {
        assert!(i["label"].is_string(), "{i}");
        assert!(i["value"].is_number() && i["max"].is_number(), "{i}");
    }
    let none = run_collect(
        "system-load",
        home.path(),
        &[("POCKET_PROC_ROOT", "/nonexistent-proc")],
    );
    let blocks = none.as_array().expect("a bare list of blocks");
    assert_eq!(blocks.len(), 1);
    assert_eq!(blocks[0]["type"], "text");
    assert!(blocks[0]["text"].as_str().unwrap().contains("/proc"));
}

/// `git <args>` in `dir`, with no config from the machine; panics on failure.
fn git(dir: &Path, args: &[&str]) {
    let out = std::process::Command::new("git")
        .args([
            "-c",
            "user.name=t",
            "-c",
            "user.email=t@t",
            "-c",
            "init.defaultBranch=main",
        ])
        .args(args)
        .current_dir(dir)
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .env("GIT_CONFIG_GLOBAL", "/dev/null")
        .output()
        .expect("git");
    assert!(
        out.status.success(),
        "git {args:?}: {}",
        String::from_utf8_lossy(&out.stderr)
    );
}

#[test]
fn git_work_reports_clean_dirty_and_unpushed_repositories() {
    let home = tempfile::tempdir().unwrap();
    let projects = home.path().join("Projects");
    fs::create_dir_all(&projects).unwrap();
    git(home.path(), &["init", "-q", "--bare", "remote.git"]);
    for name in ["clean", "dirty", "ahead"] {
        git(&projects, &["clone", "-q", "../remote.git", name]);
        let repo = projects.join(name);
        fs::write(repo.join("a.txt"), name).unwrap();
        git(&repo, &["add", "a.txt"]);
        git(&repo, &["commit", "-q", "-m", "one"]);
        git(
            &repo,
            &["push", "-q", "origin", &format!("HEAD:refs/heads/{name}")],
        );
        git(
            &repo,
            &[
                "branch",
                "-q",
                "--set-upstream-to",
                &format!("origin/{name}"),
            ],
        );
    }
    fs::write(projects.join("dirty/a.txt"), "changed").unwrap();
    fs::write(projects.join("dirty/new.txt"), "new").unwrap();
    git(
        &projects.join("ahead"),
        &["commit", "-q", "--allow-empty", "-m", "two"],
    );
    // Not a repository: not listed.
    fs::create_dir_all(projects.join("notes")).unwrap();

    let v = run_collect("git-work", home.path(), &[]);
    assert_eq!(v["strip"]["text"], "2 repos with work not pushed", "{v}");
    assert_eq!(v["strip"]["tone"], "muted");
    let card = |title: &str| {
        v["blocks"]
            .as_array()
            .unwrap()
            .iter()
            .find(|b| b["title"] == title)
            .unwrap_or_else(|| panic!("no card {title}: {v}"))
            .clone()
    };
    assert_eq!(card("dirty")["children"][0]["text"], "main · 2 uncommitted");
    assert_eq!(card("ahead")["children"][0]["text"], "main · 1 not pushed");
    assert_eq!(
        card("Clean")["children"][0]["items"],
        json!(["clean (main)"])
    );
    assert!(v["blocks"].to_string().find("notes").is_none(), "{v}");
    assert_eq!(v["widget"]["type"], "list");
    assert_eq!(
        v["widget"]["items"],
        json!([
            {"text": "ahead: 1 not pushed", "tone": "muted"},
            {"text": "dirty: 2 uncommitted", "tone": "muted"},
        ])
    );
}

#[test]
fn the_phone_copy_of_the_gallery_matches_the_catalogue() {
    let home = tempfile::tempdir().unwrap();
    let out = pocketd(home.path(), &["mod", "gallery-json"]);
    assert!(out.status.success());
    let built: Value = serde_json::from_slice(&out.stdout).unwrap();
    let asset = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../app/assets/gallery.json");
    let shipped: Value = serde_json::from_str(&fs::read_to_string(&asset).unwrap()).unwrap();
    assert_eq!(
        built, shipped,
        "app/assets/gallery.json is out of date: run tool/build-gallery.sh"
    );
    let ids: Vec<&str> = built["mods"]
        .as_array()
        .unwrap()
        .iter()
        .map(|m| m["id"].as_str().unwrap())
        .collect();
    assert_eq!(ids, ["plan-quotas", "disk", "git-work", "system-load"]);
}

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
    home.join(".config/pocketdevdesk/mods-work")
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
        assert_eq!(
            e["version"],
            if id == "git-work" { "1.0.1" } else { "1.0.0" }
        );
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
    assert_eq!(r["result"]["installed"], "1.0.1", "{r}");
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

#[test]
fn gallery_remove_takes_only_what_the_phone_saw() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call(
        "gallery.install",
        json!({"id": "system-load", "expect": null}),
    );
    let digest = r["result"]["digest"].as_str().unwrap().to_string();
    let r = phone.call(
        "gallery.remove",
        json!({"id": "system-load", "expect": "sha256:old"}),
    );
    assert_eq!(r["error"]["data"]["kind"], "stale", "{r}");
    assert!(mods_dir(dir.path()).join("system-load/mod.json").is_file());
    let r = phone.call(
        "gallery.remove",
        json!({"id": "system-load", "expect": digest}),
    );
    assert_eq!(r["result"]["state"], "absent", "{r}");
    assert!(!mods_dir(dir.path()).join("system-load").exists());
    assert!(!work_dir(dir.path()).join("removing-system-load").exists());

    // A settings file the person added is never removed with the mod.
    phone.call("gallery.install", json!({"id": "git-work", "expect": null}));
    let config = mods_dir(dir.path()).join("git-work/config.json");
    fs::write(&config, r#"{"roots": ["~/code"]}"#).unwrap();
    let e = gallery_entry(&mut phone, "git-work");
    assert_eq!(e["state"], "managed", "settings are not a change: {e}");
    let r = phone.call(
        "gallery.remove",
        json!({"id": "git-work", "expect": e["digest"]}),
    );
    assert_eq!(r["error"]["data"]["kind"], "has_files", "{r}");
    assert!(config.is_file());
}

#[test]
fn gallery_remove_refuses_what_it_does_not_own() {
    let dir = tempfile::tempdir().unwrap();
    make_mod(
        dir.path(),
        "disk",
        manifest("disk", json!(["./collect.sh"]), None),
        "echo '{}'",
    );
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("gallery.remove", json!({"id": "disk", "expect": null}));
    assert_eq!(r["error"]["code"], -32602, "expect is a digest: {r}");
    let r = phone.call(
        "gallery.remove",
        json!({"id": "plan-quotas", "expect": "x"}),
    );
    assert_eq!(r["error"]["data"]["kind"], "bundled", "{r}");
    let r = phone.call("gallery.remove", json!({"id": "nope", "expect": "x"}));
    assert_eq!(r["error"]["data"]["kind"], "unknown", "{r}");
    let r = phone.call(
        "gallery.remove",
        json!({"id": "disk", "expect": "sha256:0"}),
    );
    assert_eq!(r["error"]["data"]["kind"], "unmanaged", "{r}");
    assert!(mods_dir(dir.path()).join("disk/collect.sh").is_file());

    // A gallery mod the person changed.
    let r = phone.call(
        "gallery.install",
        json!({"id": "system-load", "expect": null}),
    );
    let digest = r["result"]["digest"].clone();
    let notes = mods_dir(dir.path()).join("system-load/notes.txt");
    fs::write(&notes, "mine").unwrap();
    let r = phone.call(
        "gallery.remove",
        json!({"id": "system-load", "expect": digest}),
    );
    assert_eq!(r["error"]["data"]["kind"], "modified", "{r}");
    assert!(notes.is_file());
}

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
    let stages = dir.path().join(".config/pocketdevdesk/mods-work/git-fetch");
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

#[test]
fn fetch_refuses_a_hostile_url_and_runs_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let marker = dir.path().join("marker");
    let (_hc, mut phone) = phone(dir.path());
    for url in [
        format!("ext::sh -c touch% {}", marker.display()),
        format!("--upload-pack=touch {}", marker.display()),
        "file:///etc".to_string(),
        "ssh://git@example.com/a/b".to_string(),
    ] {
        let r = phone.call("mods.fetch", json!({"url": url}));
        assert_eq!(r["error"]["code"], -32061, "{r}");
        assert_eq!(r["error"]["data"]["kind"], "bad_url", "{r}");
    }
    assert!(!marker.exists());
    assert!(!dir
        .path()
        .join(".config/pocketdevdesk/mods-work/git-fetch")
        .exists());
}

#[test]
fn fetch_without_git_says_so() {
    let dir = tempfile::tempdir().unwrap();
    let empty = dir.path().join("empty-path");
    fs::create_dir_all(&empty).unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("PATH", empty.to_str().unwrap())]);
    phone.hello();
    // A valid URL: refused only because git cannot start, so nothing reaches the network.
    let r = phone.call("mods.fetch", json!({"url": "https://example.invalid/a/b"}));
    assert_eq!(r["error"]["data"]["kind"], "no_git", "{r}");
    assert_eq!(
        r["error"]["message"],
        "git is not installed on this machine"
    );
}

#[test]
fn install_takes_only_a_stage_pocketd_made() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    for stage in ["../../.ssh", "0123456789abcdef", ""] {
        let r = phone.call(
            "mods.install",
            json!({"stage": stage, "commit": "0".repeat(40)}),
        );
        assert_eq!(r["error"]["data"]["kind"], "no_stage", "{stage:?}: {r}");
    }
    let r = phone.call("mods.install", json!({"stage": "0123456789abcdef"}));
    assert_eq!(r["error"]["code"], -32602, "commit is required: {r}");
}

#[test]
fn mod_add_at_the_machine_refuses_a_bad_url() {
    let dir = tempfile::tempdir().unwrap();
    let out = std::process::Command::new(env!("CARGO_BIN_EXE_pocketd"))
        .args(["mod", "add", "ssh://git@example.com/a/b"])
        .env("HOME", dir.path())
        .output()
        .unwrap();
    assert_eq!(out.status.code(), Some(1));
    let err = String::from_utf8_lossy(&out.stderr);
    assert!(err.contains("https://"), "{err}");
    assert!(!mods_dir(dir.path()).exists());
}
