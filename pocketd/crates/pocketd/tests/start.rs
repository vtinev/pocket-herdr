//! Starting a new agent in a folder: only known agents or hc templates, through the
//! person's login shell (so it finds what their terminal would), never a typed command.

mod common;

use common::*;
use serde_json::{json, Value};
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;

/// A phone whose login shell finds `claude` and `codex` (fakes) and nothing else.
fn phone(dir: &Path) -> (FakeHc, Phone) {
    let bin = dir.join("bin");
    fs::create_dir_all(&bin).unwrap();
    for name in ["claude", "codex"] {
        let p = bin.join(name);
        fs::write(&p, "#!/bin/sh\n").unwrap();
        fs::set_permissions(&p, fs::Permissions::from_mode(0o755)).unwrap();
    }
    // As on a real machine, the person's profile puts their programs on PATH; the
    // login shell reads it even though pocketd's own PATH lacks them.
    fs::write(dir.join(".profile"), "export PATH=\"$HOME/bin:$PATH\"\n").unwrap();
    let hc = FakeHc::start(dir, vec![]);
    let mut phone = Phone::start_with(dir, &hc.path, &[("SHELL", "/bin/sh")]);
    phone.hello();
    (hc, phone)
}

#[test]
fn kinds_are_the_installed_agents_and_the_usable_templates() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone) = phone(dir.path());
    let r = phone.call("agents.kinds", json!({}));
    let kinds: Vec<&str> = r["result"]["agents"]
        .as_array()
        .unwrap()
        .iter()
        .map(|k| k["kind"].as_str().unwrap())
        .collect();
    assert_eq!(kinds, ["claude", "codex"], "{r}");
    let templates = r["result"]["templates"].as_array().unwrap();
    assert_eq!(
        templates.len(),
        1,
        "a template that cannot be used is left out"
    );
    assert_eq!(templates[0]["name"], "reviewer");
}

#[test]
fn start_takes_cwd_verbatim() {
    let dir = tempfile::tempdir().unwrap();
    let odd = dir.path().join("a $(touch pwned) 'q'");
    fs::create_dir_all(&odd).unwrap();
    let (hc, mut phone) = phone(dir.path());
    let r = phone.call("agent.start", json!({"kind": "claude", "cwd": odd}));
    assert_eq!(r["result"]["terminal"], "t9", "{r}");
    let run = &hc.runs()[0];
    assert_eq!(run["cwd"], json!(odd));
    assert_eq!(
        run["argv"],
        json!(["/bin/sh", "-lic", "exec \"$0\"", "claude"])
    );
    assert_eq!(run["labels"]["pocket-herdr"], "1");
    assert!(!dir.path().join("pwned").exists());
}

#[test]
fn a_template_starts_by_name_with_its_task() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone(dir.path());
    let r = phone.call(
        "agent.start",
        json!({"template": "reviewer", "cwd": dir.path(), "message": "check src/"}),
    );
    assert_eq!(r["result"]["terminal"], "t9", "{r}");
    assert_eq!(hc.runs()[0]["argv"], json!(["reviewer", "check src/"]));
}

#[test]
fn only_known_agents_in_real_folders_start() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone(dir.path());
    let bad: [Value; 5] = [
        json!({"kind": "rm -rf /", "cwd": dir.path()}),
        json!({"kind": "gemini", "cwd": dir.path()}),
        json!({"kind": "claude", "cwd": dir.path().join("nope")}),
        json!({"kind": "claude", "cwd": "relative"}),
        json!({"template": "unknown", "cwd": dir.path()}),
    ];
    for p in bad {
        let r = phone.call("agent.start", p.clone());
        assert!(r["error"].is_object(), "{p}: {r}");
    }
    assert!(hc.runs().is_empty());
}

#[test]
fn a_shell_starts_in_the_folder_with_no_program() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone(dir.path());
    let r = phone.call("agent.start", json!({"kind": "shell", "cwd": dir.path()}));
    assert_eq!(r["result"]["terminal"], "t9", "{r}");
    let run = &hc.runs()[0];
    // Neither argv nor line: hc starts the machine's own shell (terminal.run schema).
    assert!(
        run["argv"].is_null() || run["argv"] == json!([]),
        "no program: {run}"
    );
    assert!(run["line"].is_null());
    assert_eq!(run["cwd"], json!(dir.path()));
    assert_eq!(run["labels"]["pocket-herdr"], "1");
    assert_eq!(run["labels"]["pocket-kind"], "shell");

    let bad = phone.call(
        "agent.start",
        json!({"kind": "shell", "cwd": dir.path().join("nope")}),
    );
    assert!(bad["error"].is_object(), "{bad}");
    assert_eq!(hc.runs().len(), 1, "a missing folder starts nothing");
}
