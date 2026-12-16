//! Switching an agent's model from the phone, through each agent's own picker, walked
//! on the screens captured from the real agents (`fixtures/<agent>/model-picker/`).

mod common;

use common::*;
use serde_json::{json, Value};

const DOWN: &[u8] = b"\x1b[B";

fn fixture(rel: &str) -> String {
    fixture_screen(rel)
}

/// Claude's idle screen with `shown` in its input box.
fn claude_box(shown: &str) -> String {
    let s = fixture("claude/sends/in-box.txt");
    let held = "❯\u{a0}Reply with just: ok\n  sitting in the box before enter";
    assert!(s.contains(held));
    s.replace(held, &format!("❯\u{a0}{shown}"))
}

fn typed(hc: &FakeHc) -> Vec<Vec<u8>> {
    hc.raw_sent().into_iter().map(|(_, b)| b).collect()
}

fn start(dir: &std::path::Path, terminal: Value, env: &[(&str, &str)]) -> (FakeHc, Phone) {
    let hc = FakeHc::start(dir, vec![terminal]);
    let mut phone = Phone::start_with(dir, &hc.path, env);
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    (hc, phone)
}

#[test]
fn claude_lists_its_models_from_its_picker_and_closes_it() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path(), claude_terminal("t1", "/w/m", "idle"), &[]);
    hc.set_screens(&[&claude_box("")]);
    hc.screens_after(b"/model", &[&claude_box("/model")]);
    hc.screens_after(b"\r", &[&fixture("claude/model-picker/01-picker.txt")]);
    let r = phone.call("agent.models", json!({"terminal": "t1"}));
    let models = r["result"]["models"]
        .as_array()
        .unwrap_or_else(|| panic!("{r}"));
    let labels: Vec<&str> = models
        .iter()
        .map(|m| m["label"].as_str().unwrap())
        .collect();
    assert_eq!(labels[1], "Opus 5.5");
    assert_eq!(models[1]["current"], true);
    assert_eq!(models.len(), 5);
    assert_eq!(
        typed(&hc),
        [b"/model".to_vec(), b"\r".to_vec(), b"\x1b".to_vec()]
    );
}

#[test]
fn claude_switches_for_this_session_and_confirms_its_question() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path(), claude_terminal("t1", "/w/m", "idle"), &[]);
    hc.set_screens(&[&claude_box("")]);
    hc.screens_after(b"/model", &[&claude_box("/model")]);
    hc.screens_after(b"\r", &[&fixture("claude/model-picker/01-picker.txt")]);
    hc.screens_after(DOWN, &[&fixture("claude/model-picker/01-picker.txt")]);
    hc.screens_after(DOWN, &[&fixture("claude/model-picker/02-moved.txt")]);
    hc.screens_after(b"s", &[&fixture("claude/model-picker/03-confirm.txt")]);
    hc.screens_after(b"\r", &[&fixture("claude/model-picker/04-switched.txt")]);
    let r = phone.call(
        "agent.set_model",
        json!({"terminal": "t1", "id": "Sonnet 5.5"}),
    );
    assert_eq!(r["result"]["model"], "Sonnet 5.5", "{r}");
    assert_eq!(
        typed(&hc),
        [
            b"/model".to_vec(),
            b"\r".to_vec(),
            DOWN.to_vec(),
            DOWN.to_vec(),
            b"s".to_vec(),
            b"\r".to_vec()
        ]
    );
}

#[test]
fn a_selection_that_does_not_move_backs_out_unswitched() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path(), claude_terminal("t1", "/w/m", "idle"), &[]);
    hc.set_screens(&[&claude_box("")]);
    hc.screens_after(b"/model", &[&claude_box("/model")]);
    // The picker never shows the move: no `s`, Esc out.
    hc.screens_after(b"\r", &[&fixture("claude/model-picker/01-picker.txt")]);
    let r = phone.call(
        "agent.set_model",
        json!({"terminal": "t1", "id": "Haiku 5.5"}),
    );
    assert_eq!(r["error"]["code"], -32023, "{r}");
    let keys = typed(&hc);
    assert_eq!(keys.last().unwrap(), b"\x1b");
    assert!(!keys.contains(&b"s".to_vec()), "{keys:?}");
}

#[test]
fn a_draft_at_the_desk_is_left_alone() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path(), claude_terminal("t1", "/w/m", "idle"), &[]);
    hc.set_screens(&[&claude_box("fix the bug")]);
    hc.screens_after(b"/model", &[&claude_box("fix the bug/model")]);
    let r = phone.call("agent.models", json!({"terminal": "t1"}));
    assert_eq!(r["error"]["code"], -32025, "{r}");
    // What was typed is taken back out; no Enter.
    assert_eq!(typed(&hc), [b"/model".to_vec(), vec![0x7f; 6]]);
}

#[test]
fn a_working_agent_is_not_touched() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path(), claude_terminal("t1", "/w/m", "working"), &[]);
    let r = phone.call("agent.models", json!({"terminal": "t1"}));
    assert_eq!(r["error"]["code"], -32025, "{r}");
    assert_eq!(r["error"]["message"], "Switch models when it stops working");
    assert!(hc.raw_sent().is_empty());
}

fn codex_terminal() -> Value {
    json!({
        "address": "t1", "argv": ["codex"], "cwd": "/w/m", "created_ms": 1_796_974_516_109u64,
        "state": "live", "status": {"state": "idle", "app": "codex"},
        "status_ms": 1_796_974_516_200u64,
        "foreground": {"pid": 1, "name": "codex", "argv": ["codex"], "cwd": "/w/m"}
    })
}

#[test]
fn codex_switches_and_keeps_the_reasoning_level_it_offers() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path(), codex_terminal(), &[]);
    let idle = fixture("codex/model-picker/04-switched.txt");
    assert!(idle.contains("› Ask Codex to do anything"));
    hc.set_screens(&[&idle]);
    hc.screens_after(
        b"/model",
        &[&idle.replace("› Ask Codex to do anything", "› /model")],
    );
    hc.screens_after(b"\r", &[&fixture("codex/model-picker/01-model.txt")]);
    hc.screens_after(b"\r", &[&fixture("codex/model-picker/02-effort.txt")]);
    hc.screens_after(b"s", &[&idle]);
    let r = phone.call(
        "agent.set_model",
        json!({"terminal": "t1", "id": "GPT-6.2-Astra"}),
    );
    assert_eq!(r["result"]["model"], "GPT-6.2-Astra", "{r}");
    assert_eq!(
        typed(&hc),
        [
            b"/model".to_vec(),
            b"\r".to_vec(),
            b"\r".to_vec(),
            b"s".to_vec()
        ]
    );
}

#[test]
fn codex_suggesting_the_command_before_it_is_all_typed_is_no_draft() {
    // Codex 0.177 suggests `/model` above its input while `/mod` is still arriving.
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path(), codex_terminal(), &[]);
    let idle = fixture("codex/model-picker/04-switched.txt");
    hc.set_screens(&[&idle]);
    hc.screens_after(
        b"/model",
        &[
            &fixture("codex/model-picker/00-typing.txt"),
            &fixture("codex/model-picker/00-typed.txt"),
        ],
    );
    hc.screens_after(b"\r", &[&fixture("codex/model-picker/01-model.txt")]);
    let r = phone.call("agent.models", json!({"terminal": "t1"}));
    let models = r["result"]["models"]
        .as_array()
        .unwrap_or_else(|| panic!("{r}"));
    assert!(!models.is_empty(), "{r}");
    assert_eq!(
        typed(&hc),
        [b"/model".to_vec(), b"\r".to_vec(), b"\x1b".to_vec()]
    );
}

#[test]
fn codex_lists_its_models_under_a_table_in_its_answer() {
    // Codex draws a table's rows with `────` rules, indented: no input box.
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path(), codex_terminal(), &[]);
    let idle = fixture("codex/model-picker/00-idle-table.txt");
    assert!(idle.contains("› Ask Codex to do anything"));
    hc.set_screens(&[&idle]);
    hc.screens_after(
        b"/model",
        &[&idle.replace("› Ask Codex to do anything", "› /model")],
    );
    hc.screens_after(b"\r", &[&fixture("codex/model-picker/01-model.txt")]);
    let r = phone.call("agent.models", json!({"terminal": "t1"}));
    let models = r["result"]["models"]
        .as_array()
        .unwrap_or_else(|| panic!("{r}"));
    assert!(!models.is_empty(), "{r}");
}

#[test]
fn opencode_lists_from_its_cli_and_picks_by_typing_the_name() {
    let dir = tempfile::tempdir().unwrap();
    let list = format!(
        "{}/../../../fixtures/opencode/model-picker/models-verbose.txt",
        env!("CARGO_MANIFEST_DIR")
    );
    let bin = dir.path().join("opencode");
    std::fs::write(&bin, format!("#!/bin/sh\ncat '{list}'\n")).unwrap();
    let mut perms = std::fs::metadata(&bin).unwrap().permissions();
    std::os::unix::fs::PermissionsExt::set_mode(&mut perms, 0o755);
    std::fs::set_permissions(&bin, perms).unwrap();
    let term = json!({
        "address": "t1", "argv": ["opencode"], "cwd": "/tmp", "created_ms": 1_796_974_516_109u64,
        "state": "live", "status": {"state": "idle", "app": "opencode"},
        "status_ms": 1_796_974_516_200u64,
        "foreground": {"pid": 1, "name": "opencode", "argv": ["opencode"], "cwd": "/tmp"}
    });
    let (hc, mut phone) = start(
        dir.path(),
        term,
        &[("POCKETD_OPENCODE", bin.to_str().unwrap())],
    );
    let r = phone.call("agent.models", json!({"terminal": "t1"}));
    let models = r["result"]["models"]
        .as_array()
        .unwrap_or_else(|| panic!("{r}"));
    assert_eq!(models.len(), 13);
    assert!(hc.raw_sent().is_empty(), "listing types nothing");

    let idle = fixture("opencode/model-picker/03-switched.txt");
    hc.set_screens(&[&idle]);
    hc.screens_after(
        b"/models",
        &[&fixture("opencode/model-picker/00-typed.txt")],
    );
    hc.screens_after(b"\r", &[&fixture("opencode/model-picker/01-picker.txt")]);
    hc.screens_after(
        b"qwen/qwen3.8-27b",
        &[&fixture("opencode/model-picker/02-filtered.txt")],
    );
    hc.screens_after(b"\r", &[&idle]);
    let r = phone.call(
        "agent.set_model",
        json!({"terminal": "t1", "id": "local/qwen/qwen3.8-27b"}),
    );
    assert_eq!(r["result"]["model"], "qwen/qwen3.8-27b (40k, local)", "{r}");
    assert_eq!(
        typed(&hc),
        [
            b"/models".to_vec(),
            b"\r".to_vec(),
            b"qwen/qwen3.8-27b".to_vec(),
            b"\r".to_vec()
        ]
    );
}

/// agy's idle screen: its input as in the capture, before `/model` was typed.
fn agy_idle() -> String {
    let typed = fixture("agy/model-picker/01-typed.txt");
    let at = typed.find("> /model").expect("input row");
    // The input row alone, without the command list it suggests under it.
    let end = typed[at..].find('\n').map_or(typed.len(), |i| at + i);
    let rule_end = typed[end + 1..]
        .find('\n')
        .map_or(typed.len(), |i| end + 1 + i);
    format!("{}>\n{}", &typed[..at], &typed[end + 1..=rule_end])
}

#[test]
fn agy_lists_its_models_from_its_picker_and_closes_it() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path(), agy_terminal("t1", "/w/m", "idle"), &[]);
    hc.set_screens(&[&agy_idle()]);
    hc.screens_after(b"/model", &[&fixture("agy/model-picker/01-typed.txt")]);
    hc.screens_after(b"\r", &[&fixture("agy/model-picker/02-picker.txt")]);
    let r = phone.call("agent.models", json!({"terminal": "t1"}));
    let models = r["result"]["models"]
        .as_array()
        .unwrap_or_else(|| panic!("{r}"));
    let labels: Vec<&str> = models
        .iter()
        .map(|m| m["label"].as_str().unwrap())
        .collect();
    assert_eq!(
        labels,
        [
            "Gemini 4 Neon",
            "Gemini 4 Carbon",
            "Gemini 4 Hydrogen",
            "Orchestrator",
            "Claude Opus 5.5",
            "Claude Sonnet 5.5"
        ]
    );
    assert_eq!(models[0]["current"], true);
    assert_eq!(models[1]["current"], false);
    assert_eq!(
        typed(&hc),
        [b"/model".to_vec(), b"\r".to_vec(), b"\x1b".to_vec()]
    );
}

#[test]
fn agy_switches_with_enter_and_waits_for_its_word() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = start(dir.path(), agy_terminal("t1", "/w/m", "idle"), &[]);
    hc.set_screens(&[&agy_idle()]);
    hc.screens_after(b"/model", &[&fixture("agy/model-picker/01-typed.txt")]);
    hc.screens_after(b"\r", &[&fixture("agy/model-picker/02-picker.txt")]);
    hc.screens_after(DOWN, &[&fixture("agy/model-picker/03-moved-down.txt")]);
    hc.screens_after(b"\r", &[&fixture("agy/model-picker/04-after-select.txt")]);
    let r = phone.call(
        "agent.set_model",
        json!({"terminal": "t1", "id": "Gemini 4 Carbon"}),
    );
    assert_eq!(r["result"]["model"], "Gemini 4 Carbon", "{r}");
    assert_eq!(
        typed(&hc),
        [
            b"/model".to_vec(),
            b"\r".to_vec(),
            DOWN.to_vec(),
            b"\r".to_vec()
        ]
    );
}
