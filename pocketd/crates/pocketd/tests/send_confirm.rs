//! A send is confirmed from the agent's own log; a retry never types a message twice.

mod common;

use common::*;
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

const ID: &str = "4c56f479-a3c6-4838-bcea-1ba7e1622ebd";
const CWD: &str = "/w/send";

/// A Claude agent (pid 1) whose session log exists with one earlier message.
fn agent(dir: &Path) -> (FakeHc, Phone, PathBuf) {
    let sessions = dir.join(".claude/sessions");
    std::fs::create_dir_all(&sessions).unwrap();
    std::fs::write(
        sessions.join("1.json"),
        json!({"pid": 1, "sessionId": ID, "cwd": CWD}).to_string(),
    )
    .unwrap();
    let logs = dir.join(".claude/projects/-w-send");
    std::fs::create_dir_all(&logs).unwrap();
    let log = logs.join(format!("{ID}.jsonl"));
    std::fs::write(&log, format!("{}\n", user_line("u0", "earlier"))).unwrap();
    let hc = FakeHc::start(dir, vec![claude_terminal("t1", CWD, "idle")]);
    let mut phone = Phone::start(dir, &hc.path);
    phone.hello();
    (hc, phone, log)
}

fn screen(name: &str) -> String {
    fixture_screen(&format!("claude/sends/{name}"))
}

fn enters(hc: &FakeHc) -> usize {
    hc.raw_sent().iter().filter(|(_, b)| b == b"\r").count()
}

fn pastes(hc: &FakeHc) -> usize {
    hc.raw_sent()
        .iter()
        .filter(|(_, b)| b.starts_with(b"\x1b[200~"))
        .count()
}

const IN_BOX: &str = "Reply with just: ok\nsitting in the box before enter";

fn len(p: &Path) -> u64 {
    std::fs::metadata(p).unwrap().len()
}

#[test]
fn slow_redraw_confirms_by_log() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    let before = len(&log);
    // The text never seems to leave the box, but the agent took it.
    hc.set_screens(&[&screen("after-enter.txt"), &screen("in-box.txt")]);
    hc.append_on_enter(&log, &user_line("u1", IN_BOX));
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": IN_BOX}));
    assert_eq!(r["result"]["sent"], "seen", "{r}");
    assert_eq!(r["result"]["log_offset"], json!(before));
    assert_eq!(enters(&hc), 1);
}

#[test]
fn image_paths_confirm_by_log() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    hc.set_screens(&[&screen("after-enter.txt")]);
    hc.append_on_enter(&log, &user_line("u1", "what is this [Image #1]"));
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "what is this /files/t1/scaled_1.jpg"}),
    );
    assert_eq!(r["result"]["sent"], "seen", "{r}");
}

#[test]
fn busy_agent_is_queued() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, _log) = agent(dir.path());
    hc.set_screens(&[&screen("after-enter.txt"), &screen("queued.txt")]);
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "Reply with just: ok (queued)"}),
    );
    assert_eq!(r["result"]["sent"], "queued", "{r}");
    assert_eq!(enters(&hc), 1);
}

#[test]
fn retry_after_seen_types_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    let since = len(&log);
    append(&log, &user_line("u1", "fix the tests"));
    hc.set_screens(&[&screen("after-enter.txt")]);
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "fix the tests", "retry": true, "since": since}),
    );
    assert_eq!(r["result"]["sent"], "seen", "{r}");
    assert!(hc.raw_sent().is_empty(), "{:?}", hc.raw_sent());
}

#[test]
fn retry_with_text_in_box_presses_enter_only() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    let since = len(&log);
    hc.set_screens(&[
        &screen("in-box.txt"),
        &screen("in-box.txt"),
        &screen("after-enter.txt"),
    ]);
    hc.append_on_enter(&log, &user_line("u1", IN_BOX));
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": IN_BOX, "retry": true, "since": since}),
    );
    assert_eq!(r["result"]["sent"], "seen", "{r}");
    let typed: Vec<Vec<u8>> = hc.raw_sent().into_iter().map(|(_, b)| b).collect();
    assert_eq!(typed, [b"\r".to_vec()]);
}

#[test]
fn same_text_twice_needs_two_entries() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    append(&log, &user_line("u1", "yes"));
    let since = len(&log);
    hc.set_screens(&[&screen("after-enter.txt")]);
    hc.append_on_enter(&log, &user_line("u2", "yes"));
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "yes", "retry": true, "since": since}),
    );
    // The earlier "yes" does not count: this one was typed, and its own entry seen.
    assert_eq!(pastes(&hc), 1, "{r}");
    assert_eq!(r["result"]["sent"], "seen", "{r}");
}

#[test]
fn a_send_without_a_log_is_trusted_from_the_screen() {
    let dir = tempfile::tempdir().unwrap();
    // A plain Claude agent with no session files: the screen check decides.
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/nolog", "idle")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    hc.set_screens(&[&screen("after-enter.txt")]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": "ok"}));
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    let _: Value = r;
}

#[test]
fn an_unsure_send_says_where_the_log_stood() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    let before = len(&log);
    // The text stays in its row and never reaches the log.
    hc.set_screens(&[&screen("in-box.txt")]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": IN_BOX}));
    assert_eq!(r["error"]["code"], -32022, "{r}");
    assert_eq!(r["error"]["data"]["log_offset"], json!(before), "{r}");
    assert_eq!(enters(&hc), 2, "one more Enter after a second");
}
