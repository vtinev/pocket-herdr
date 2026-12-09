mod common;

use common::*;
use serde_json::json;
use std::path::Path;

const OLD: &str = "c01999d3-9bc4-4dd3-94e0-da302c572e78";
const NEW: &str = "b9975380-d861-4cea-ad28-fb36b4e90e5c";

fn log(home: &Path, cwd: &str, id: &str, lines: &[&str]) {
    let slug: String = cwd
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
        .collect();
    let dir = home.join(".claude/projects").join(slug);
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(
        dir.join(format!("{id}.jsonl")),
        lines.iter().map(|l| format!("{l}\n")).collect::<String>(),
    )
    .unwrap();
}

/// Claude Code's record of the session pid 1 (the fake terminal's foreground) runs.
fn running(home: &Path, cwd: &str, id: &str) {
    let dir = home.join(".claude/sessions");
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(
        dir.join("1.json"),
        json!({"pid": 1, "sessionId": id, "cwd": cwd}).to_string(),
    )
    .unwrap();
}

#[test]
fn chat_moves_to_new_session() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/rebind";
    log(dir.path(), cwd, OLD, &[&user_line("u1", "hello a")]);
    running(dir.path(), cwd, OLD);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "idle")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert_eq!(texts(&sub["result"]["events"]), ["hello a"]);

    // /clear, or a new claude in the same terminal: the same pid now runs NEW.
    log(dir.path(), cwd, NEW, &[&user_line("u2", "hello b")]);
    running(dir.path(), cwd, NEW);
    let pushed = phone.notification("chat.events");
    assert!(pushed["params"]["cursor"]["file"]
        .as_str()
        .unwrap()
        .ends_with(&format!("{NEW}.jsonl")));
    assert_eq!(texts(&pushed["params"]["events"]), ["hello b"]);
}

const T1: u64 = 1_796_816_000_000; // 2026-12-09T11:33:20Z
const T2: u64 = T1 + 300_000; // 11:38:20Z

fn codex_terminal(address: &str, cwd: &str, created_ms: u64) -> serde_json::Value {
    json!({
        "address": address, "argv": ["codex"], "cwd": cwd, "created_ms": created_ms,
        "state": "live", "status": {"state": "idle", "app": "codex"},
        "status_ms": created_ms + 1000,
        "foreground": {"pid": 9, "name": "codex", "argv": ["codex"], "cwd": cwd}
    })
}

fn rollout(home: &Path, name: &str, cwd: &str, ts: &str) -> std::path::PathBuf {
    let dir = home.join(".codex/sessions/2026/12/09");
    std::fs::create_dir_all(&dir).unwrap();
    let p = dir.join(name);
    std::fs::write(
        &p,
        format!(
            "{}\n",
            json!({"type": "session_meta", "payload": {"cwd": cwd, "timestamp": ts}})
        ),
    )
    .unwrap();
    p
}

fn with_created(mut t: serde_json::Value, created_ms: u64) -> serde_json::Value {
    t["created_ms"] = json!(created_ms);
    t
}

#[test]
fn codex_new_terminal_waits_not_guesses() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/codex";
    // t1's session, still being written after t2 started.
    rollout(
        dir.path(),
        "rollout-a.jsonl",
        cwd,
        "2026-12-09T11:33:25.000Z",
    );
    let hc = FakeHc::start(
        dir.path(),
        vec![codex_terminal("t1", cwd, T1), codex_terminal("t2", cwd, T2)],
    );
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t2"}));
    assert_eq!(sub["result"]["waiting"], true, "{sub}");
    assert_eq!(sub["result"]["events"], json!([]));
}

#[test]
fn taken_includes_unopened_chats() {
    // No ~/.claude/sessions: the fallback rules. t1's chat is never opened.
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/shared";
    log(dir.path(), cwd, OLD, &[&user_line("u1", "t1's history")]);
    let hc = FakeHc::start(
        dir.path(),
        vec![
            claude_terminal("t1", cwd, "idle"),
            with_created(claude_terminal("t2", cwd, "idle"), T2),
        ],
    );
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t2"}));
    assert_eq!(sub["result"]["waiting"], true, "{sub}");
    assert_eq!(sub["result"]["events"], json!([]));
}

#[test]
fn guessed_bind_is_replaced() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/alone";
    // Started before the terminal: only a guess (a resumed session, say).
    rollout(
        dir.path(),
        "rollout-old.jsonl",
        cwd,
        "2026-12-09T09:00:00.000Z",
    );
    let hc = FakeHc::start(dir.path(), vec![codex_terminal("t1", cwd, T1)]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert!(sub["result"]["cursor"]["file"]
        .as_str()
        .unwrap()
        .ends_with("rollout-old.jsonl"));

    // The terminal's own session appears.
    rollout(
        dir.path(),
        "rollout-own.jsonl",
        cwd,
        "2026-12-09T11:33:25.000Z",
    );
    let pushed = phone.notification("chat.events");
    assert!(pushed["params"]["cursor"]["file"]
        .as_str()
        .unwrap()
        .ends_with("rollout-own.jsonl"));
}
