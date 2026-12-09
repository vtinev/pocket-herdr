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
