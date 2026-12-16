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

/// The input box holding `shown` (one line) where `in-box.txt` holds `IN_BOX`.
fn in_box(shown: &str) -> String {
    let s = screen("in-box.txt");
    assert!(s.contains("❯\u{a0}Reply with just: ok\n  sitting"));
    s.replace(
        // Claude draws a no-break space after its marker in the box.
        "❯\u{a0}Reply with just: ok\n  sitting in the box before enter",
        &format!("❯\u{a0}{shown}"),
    )
}

fn len(p: &Path) -> u64 {
    std::fs::metadata(p).unwrap().len()
}

#[test]
fn slow_redraw_confirms_by_log() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    let before = len(&log);
    // The text never seems to leave the box, but the agent took it.
    hc.set_screens(&[&screen("in-box.txt")]);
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
    // Claude shows a pasted image path as a placeholder in the box.
    hc.set_screens(&[&in_box("")]);
    hc.screens_on_paste(&[&in_box("what is this [Image #1]")]);
    hc.screens_on_enter(&[&screen("after-enter.txt")]);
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
    hc.set_screens(&[&in_box("Reply with just: ok (queued)")]);
    hc.screens_on_enter(&[&screen("queued.txt")]);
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
    hc.set_screens(&[&screen("in-box.txt")]);
    hc.screens_on_enter(&[&screen("after-enter.txt")]);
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

#[test]
fn retry_while_queued_types_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    let since = len(&log);
    hc.set_screens(&[&screen("queued.txt")]);
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "Reply with just: ok (queued)",
               "retry": true, "since": since, "since_file": log.to_str().unwrap()}),
    );
    assert_eq!(r["result"]["sent"], "queued", "{r}");
    assert_eq!((pastes(&hc), enters(&hc)), (0, 0));
}

#[test]
fn retry_without_since_types_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    append(&log, &user_line("u1", "fix the tests"));
    hc.set_screens(&[&screen("after-enter.txt")]);
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "fix the tests", "retry": true}),
    );
    assert_eq!(r["error"]["code"], -32022, "{r}");
    assert_eq!(pastes(&hc), 0, "it may have landed: never typed again");
}

#[test]
fn retry_since_in_another_file_types_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, _log) = agent(dir.path());
    hc.set_screens(&[&screen("after-enter.txt")]);
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "fix the tests", "retry": true,
               "since": 3, "since_file": "/elsewhere/old.jsonl"}),
    );
    assert_eq!(r["error"]["code"], -32022, "{r}");
    assert_eq!(pastes(&hc), 0);
}

#[test]
fn retry_since_past_the_end_is_unsure() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    append(&log, &user_line("u1", "yes"));
    let since = len(&log) + 10_000;
    hc.set_screens(&[&screen("after-enter.txt")]);
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "yes", "retry": true,
               "since": since, "since_file": log.to_str().unwrap()}),
    );
    assert_eq!(
        r["error"]["code"], -32022,
        "an old 'yes' is not this one: {r}"
    );
    assert_eq!(pastes(&hc), 0);
}

#[test]
fn another_queued_message_does_not_confirm_this_one() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, _log) = agent(dir.path());
    let s = screen("queued.txt").replace(
        "Press up to edit queued messages",
        "please also update the changelog",
    );
    hc.set_screens(&[&s]);
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "please also update the changelog"}),
    );
    assert_ne!(r["result"]["sent"], "queued", "still in the box: {r}");
}

#[test]
fn a_send_says_which_log_its_offset_is_in() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    hc.set_screens(&[&in_box("fix the tests")]);
    hc.screens_on_enter(&[&screen("after-enter.txt")]);
    hc.append_on_enter(&log, &user_line("u1", "fix the tests"));
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "fix the tests"}),
    );
    assert_eq!(r["result"]["log_file"], log.to_str().unwrap(), "{r}");
}

/// herdr-core holds a read that asks for history after new output for ~2.5 s: a send
/// reads the visible screen only.
#[test]
fn a_send_reads_the_screen_without_history() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    hc.set_screens(&[&in_box("fix the tests")]);
    hc.screens_on_enter(&[&screen("after-enter.txt")]);
    hc.append_on_enter(&log, &user_line("u1", "fix the tests"));
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "fix the tests"}),
    );
    assert_eq!(r["result"]["sent"], "seen", "{r}");
    let with_history: Vec<_> = hc.reads().into_iter().filter(|(_, l)| *l > 0).collect();
    assert!(
        with_history.is_empty(),
        "reads with history: {with_history:?}"
    );
}

/// Seen on the owner's phone: the paste never showed in the box and the log never got
/// the line. With a log to watch, only the log proves a send: not "trusted", unsure.
#[test]
fn a_line_the_log_never_gets_is_unsure_not_sent() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    let before = len(&log);
    // Seen in the box, entered, gone from the box, and still not in the log.
    hc.set_screens(&[&screen("in-box.txt")]);
    hc.screens_on_enter(&[&screen("after-enter.txt")]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": IN_BOX}));
    assert_eq!(r["error"]["code"], -32022, "{r}");
    assert_eq!(r["error"]["data"]["log_offset"], json!(before), "{r}");
}

fn ctrl_u(hc: &FakeHc) -> bool {
    hc.raw_sent()
        .iter()
        .any(|(_, b)| b.iter().all(|&c| c == 0x15))
}

#[test]
fn a_paste_that_never_shows_gets_no_enter() {
    // An unreadable dialog took the keys while hc still says working: an Enter would
    // confirm whatever it has highlighted.
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, _log) = agent(dir.path());
    hc.set_screens(&[&screen("after-enter.txt")]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": IN_BOX}));
    assert_eq!(r["error"]["code"], -32050, "{r}");
    assert!(
        r["error"]["message"].as_str().unwrap().contains("not sent"),
        "{r}"
    );
    assert_eq!(enters(&hc), 0);
    assert!(ctrl_u(&hc), "the paste is cleared");
}

#[test]
fn the_text_above_the_box_is_not_the_paste() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, _log) = agent(dir.path());
    let above = format!(
        "❯ {}\n{}",
        IN_BOX.replace('\n', "\n  "),
        screen("after-enter.txt")
    );
    hc.set_screens(&[&above]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": IN_BOX}));
    assert_eq!(r["error"]["code"], -32050, "{r}");
    assert_eq!(enters(&hc), 0);
}

#[test]
fn a_collapsed_paste_still_gets_its_enter() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    let collapsed = in_box("[Pasted text #1 +1 lines]");
    assert_ne!(collapsed, screen("in-box.txt"));
    hc.set_screens(&[&in_box("")]);
    hc.screens_on_paste(&[&collapsed]);
    hc.screens_on_enter(&[&screen("after-enter.txt")]);
    hc.append_on_enter(&log, &user_line("u1", IN_BOX));
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": IN_BOX}));
    assert_eq!(r["result"]["sent"], "seen", "{r}");
    assert_eq!(enters(&hc), 1);
}

/// Captured from Claude Code 2.1.348 (`collapsed-paste.txt`): a 12-line bracketed paste shows
/// in the box only as `[Pasted text #1 +12 lines]`. The marker is the proof it landed.
#[test]
fn a_captured_collapsed_paste_gets_its_enter() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    let collapsed = screen("collapsed-paste.txt");
    let marker = "[Pasted text #1 +12 lines]";
    assert!(collapsed.contains(marker));
    let empty = collapsed.replace(marker, "");
    let text: String = (1..=12)
        .map(|i| format!("line {i} of a pasted block for the capture\n"))
        .collect();
    hc.set_screens(&[&empty]);
    hc.screens_on_paste(&[&collapsed]);
    hc.screens_on_enter(&[&screen("after-enter.txt")]);
    hc.append_on_enter(&log, &user_line("u1", &text));
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": text}));
    assert_eq!(r["result"]["sent"], "seen", "{r}");
    assert_eq!(enters(&hc), 1);
    assert_eq!(pastes(&hc), 1);
}

/// Seen on the owner's phone: OpenCode 1.19.6 shows a paste of 3+ lines or over 150
/// characters as `[Pasted ~N lines]` (its source: `[Pasted ~${lines} lines]`), so the
/// text itself never shows in its input. The marker is the proof, as for Claude.
#[test]
fn an_opencode_paste_summary_still_gets_its_enter() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    let typed = fixture_screen("opencode/model-picker/00-typed.txt");
    let row = "┃  /models\n";
    assert!(typed.contains(row));
    let empty = typed.replacen(row, "┃\n", 1);
    let collapsed = typed.replacen(row, "┃  [Pasted ~4 lines]\n", 1);
    let text = "Check what information you can gather from here.\nDon't run the scripts.\nI don't want to connect to a\nnetwork yet, just read.";
    hc.set_screens(&[&empty]);
    hc.screens_on_paste(&[&collapsed]);
    hc.screens_on_enter(&[&empty]);
    hc.append_on_enter(&log, &user_line("u1", text));
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": text}));
    assert_eq!(r["result"]["sent"], "seen", "{r}");
    assert_eq!(enters(&hc), 1);
    assert_eq!(pastes(&hc), 1);
}

#[test]
fn a_tail_wrapped_across_two_rows_of_the_box_still_counts_as_shown() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, log) = agent(dir.path());
    let text = "Reply with just: ok and then stop right there";
    // The box wrapped the line: no single row holds its last 20 characters.
    let wrapped = in_box("Reply with just: ok and then stop\n  right there");
    hc.set_screens(&[&wrapped]);
    hc.screens_on_enter(&[&screen("after-enter.txt")]);
    hc.append_on_enter(&log, &user_line("u1", text));
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": text}));
    assert_eq!(r["result"]["sent"], "seen", "{r}");
    assert_eq!(enters(&hc), 1);
}

#[test]
fn a_marker_left_in_the_box_does_not_pass_for_a_new_paste() {
    // An earlier unsure send left "[Pasted text #1]" in the box; the new paste never
    // showed: that old marker is no proof it landed.
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, _log) = agent(dir.path());
    hc.set_screens(&[&in_box("[Pasted text #1 +3 lines]")]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": IN_BOX}));
    assert_eq!(r["error"]["code"], -32050, "{r}");
    assert_eq!(enters(&hc), 0);
}

/// Seen on the owner's phone: `/model` opens Claude's picker, and Claude logs the
/// command only when the picker closes. Its line leaving the box is the proof.
#[test]
fn a_slash_command_is_confirmed_by_the_screen_not_the_log() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone, _log) = agent(dir.path());
    hc.set_screens(&[&in_box("/model")]);
    hc.screens_on_enter(&[&screen("after-enter.txt")]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": "/model"}));
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    assert_eq!(enters(&hc), 1);
}

fn codex_screen(name: &str) -> String {
    fixture_screen(&format!("codex/plain-turn/screens/{name}"))
}

/// Seen on the owner's phone: a Codex session writes its rollout only with its first
/// message, so before it there is no log to watch. The rollout begun since is the proof.
#[test]
fn a_codex_first_message_is_confirmed_by_the_rollout_it_begins() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/codex";
    let codex = json!({
        "address": "t1", "argv": ["codex"], "cwd": cwd, "created_ms": 1_796_974_516_109u64,
        "state": "live", "status": {"state": "idle", "app": "codex"},
        "status_ms": 1_796_974_516_200u64,
        "foreground": {"pid": 1, "name": "codex", "argv": ["codex"], "cwd": cwd}
    });
    let hc = FakeHc::start(dir.path(), vec![codex]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let text = "Can we extend this to regular terminals?";
    let idle = codex_screen("02-idle.txt");
    assert!(idle.contains("›⠁Ask Codex to do anything"));
    hc.set_screens(&[&idle.replace("⠁Ask Codex to do anything", &format!(" {text}"))]);
    // Codex is slow to start a session: the line still shows in the box.
    let day = dir.path().join(".codex/sessions/2026/12/11");
    std::fs::create_dir_all(&day).unwrap();
    // The first two records of a real rollout (codex-cli 0.175), cut to what is read.
    let meta = json!({"timestamp": "2026-12-11T07:36:36.609Z", "type": "session_meta",
        "payload": {"id": "01a26407", "timestamp": "2026-12-11T07:35:16.000Z", "cwd": cwd}});
    let user = json!({"timestamp": "2026-12-11T07:36:36.648Z", "type": "response_item",
        "payload": {"type": "message", "id": "msg_1", "role": "user",
            "content": [{"type": "input_text", "text": text}]}});
    hc.append_on_enter(
        &day.join("rollout-2026-12-11T09-35-16-01a26407.jsonl"),
        &format!("{meta}\n{user}"),
    );
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": text}));
    assert_eq!(r["result"]["sent"], "seen", "{r}");
    assert_eq!(enters(&hc), 1);
}
