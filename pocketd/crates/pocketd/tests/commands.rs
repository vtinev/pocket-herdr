//! The `/` menu and the keys that drive a command's panel.

mod common;

use common::*;
use serde_json::{json, Value};
use std::fs;

const BASH_PROMPT: &str = "claude/bash-permission/screens/05-blocked.txt";

fn phone_with(dir: &std::path::Path, state: &str) -> (FakeHc, Phone) {
    let hc = FakeHc::start(dir, vec![claude_terminal("t1", "/w/p", state)]);
    if state == "blocked" {
        hc.set_screens(&[&fixture_screen(BASH_PROMPT)]);
    }
    let mut phone = Phone::start(dir, &hc.path);
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    (hc, phone)
}

#[test]
fn commands_list_offers_the_agents_own_skills() {
    let dir = tempfile::tempdir().unwrap();
    let skill = dir.path().join(".claude/skills/caveman/SKILL.md");
    fs::create_dir_all(skill.parent().unwrap()).unwrap();
    fs::write(
        &skill,
        "---\nname: caveman\ndescription: Terse voice\n---\n",
    )
    .unwrap();
    let (_hc, mut phone) = phone_with(dir.path(), "done");
    let r = phone.call("commands.list", json!({"terminal": "t1"}));
    let list = r["result"]["commands"].as_array().unwrap();
    let caveman = list.iter().find(|c| c["name"] == "caveman").unwrap();
    assert_eq!(caveman["trigger"], "/");
    assert_eq!(caveman["source"], "user");
    assert_eq!(caveman["description"], "Terse voice");
    assert!(list.iter().any(|c| c["name"] == "compact"));
}

#[test]
fn keys_hc_may_have_taken_are_never_pressed_again() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    hc.drop_after_typing();
    let r = phone.call(
        "agent.keys",
        json!({"terminal": "t1", "keys": ["down", "space"]}),
    );
    assert_eq!(r["error"]["code"], -32022, "unsure, look again: {r}");
    assert_eq!(hc.raw_sent().len(), 1);
    assert!(
        hc.keys_sent().is_empty(),
        "no second press through terminal.keys"
    );
}

#[test]
fn keys_drive_a_panel_when_nothing_is_asked() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    let r = phone.call(
        "agent.keys",
        json!({"terminal": "t1", "keys": ["down", "enter"]}),
    );
    // Typed straight in: terminal.keys waits for ~3 s of quiet before every press.
    assert_eq!(r["result"], json!({}));
    assert_eq!(hc.raw_sent(), [("t1".to_string(), b"\x1b[B\r".to_vec())]);
    assert!(hc.keys_sent().is_empty());
    // At the terminal's own size: a different one made the agent redraw its menu at
    // that width and left old lines on screen.
    let a = &hc.attaches()[0];
    assert_eq!(
        (a["cols"].as_u64(), a["rows"].as_u64()),
        (Some(132), Some(40))
    );
}

#[test]
fn keys_are_refused_while_a_prompt_waits_for_its_card() {
    // Enter on a permission prompt would approve it: that answer belongs to the guarded card.
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "blocked");
    let r = phone.call("agent.keys", json!({"terminal": "t1", "keys": ["enter"]}));
    assert!(r["error"].is_object(), "{r}");
    assert!(hc.keys_sent().is_empty());
    assert!(hc.raw_sent().is_empty());
}

#[test]
fn only_navigation_keys_are_pressed() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    for keys in [
        json!(["y"]),
        json!(["ctrl+1"]),
        json!(["ctrl+D"]),
        json!(["alt+é"]),
        json!(["alt+"]),
        json!([]),
        json!("enter"),
    ] {
        let r: Value = phone.call("agent.keys", json!({"terminal": "t1", "keys": keys}));
        assert!(r["error"].is_object(), "{keys}: {r}");
    }
    assert!(hc.keys_sent().is_empty());
    assert!(hc.raw_sent().is_empty());
}

#[test]
fn a_photo_lands_beside_the_agent_and_its_path_comes_back() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    let r = phone.call(
        "agent.put",
        json!({"terminal": "t1", "name": "photo.jpg", "data": "AAEC"}),
    );
    assert_eq!(r["result"]["path"], "/files/t1/photo.jpg", "{r}");
    assert_eq!(hc.puts()[0]["data"], "AAEC");
}

#[test]
fn a_photo_name_is_only_a_name() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    for name in ["../x.jpg", "a/b.jpg", "", ".."] {
        let r = phone.call(
            "agent.put",
            json!({"terminal": "t1", "name": name, "data": "AAEC"}),
        );
        assert!(r["error"].is_object(), "{name}: {r}");
    }
    assert!(hc.puts().is_empty());
}

fn shown_screen(phone: &mut Phone) -> Value {
    let r = phone.call("screen.read", json!({"terminal": "t1"}));
    assert!(r["result"]["screen_hash"].is_string(), "{r}");
    r["result"]["screen_hash"].clone()
}

#[test]
fn a_key_for_the_same_screen_is_sent() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    hc.set_screens(&["Edit file?\n 1. Yes\n 2. No\n"]);
    let hash = shown_screen(&mut phone);
    assert_eq!(hash.as_str().unwrap().len(), 16);
    let r = phone.call(
        "agent.keys",
        json!({"terminal": "t1", "keys": ["down"], "screen_hash": hash}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    // The fake records a typed frame on its own thread, after pocketd has answered.
    assert_eq!(
        hc.raw_sent_when(|r| !r.is_empty()),
        [("t1".to_string(), b"\x1b[B".to_vec())]
    );
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "hi", "screen_hash": hash}),
    );
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    assert_eq!(
        hc.raw_sent_when(|r| r.len() >= 3).len(),
        3,
        "the key, the text, its Enter"
    );
}

#[test]
fn a_key_for_a_changed_screen_is_not_sent() {
    // The agent needs the person, on a dialog the phone cannot read: a stray key could
    // approve something else.
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "blocked");
    hc.set_screens(&[
        "Some dialog\nplease wait\n",
        "Another dialog\nplease wait\n",
    ]);
    let hash = shown_screen(&mut phone);
    let r = phone.call(
        "agent.keys",
        json!({"terminal": "t1", "keys": ["enter"], "screen_hash": hash}),
    );
    assert_eq!(r["error"]["code"], -32023, "{r}");
    assert_eq!(r["error"]["data"]["kind"], "screen_changed");
    assert!(hc.raw_sent().is_empty() && hc.keys_sent().is_empty());
}

#[test]
fn a_needs_you_key_without_a_hash_is_refused() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "blocked");
    hc.set_screens(&["Some dialog\nplease wait\n"]);
    let r = phone.call("agent.keys", json!({"terminal": "t1", "keys": ["enter"]}));
    assert_eq!(r["error"]["code"], -32023, "{r}");
    assert!(r["error"]["message"]
        .as_str()
        .unwrap()
        .contains("Look at the screen first"));
    // A line cannot answer a dialog: the keys can.
    let hash = shown_screen(&mut phone);
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "yes", "screen_hash": hash}),
    );
    assert!(
        r["error"]["message"]
            .as_str()
            .unwrap()
            .contains("Use the keys"),
        "{r}"
    );
    assert!(hc.raw_sent().is_empty() && hc.keys_sent().is_empty());
    let r = phone.call(
        "agent.keys",
        json!({"terminal": "t1", "keys": ["down"], "screen_hash": hash}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
}

#[test]
fn a_prompt_that_appears_while_working_blocks_the_enter() {
    // hc still says working (and so does the cache), but the screen now shows a
    // permission prompt: nothing may be sent into it.
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "working");
    hc.set_screens(&[&fixture_screen(BASH_PROMPT)]);
    for (method, params) in [
        ("agent.keys", json!({"terminal": "t1", "keys": ["enter"]})),
        ("agent.send", json!({"terminal": "t1", "text": "1"})),
    ] {
        let r = phone.call(method, params);
        assert_eq!(
            r["error"]["data"]["kind"], "prompt_showing",
            "{method}: {r}"
        );
        assert!(r["error"]["message"]
            .as_str()
            .unwrap()
            .contains("from its card"));
    }
    assert!(hc.raw_sent().is_empty() && hc.keys_sent().is_empty() && hc.sends().is_empty());
}

#[test]
fn keys_and_send_refuse_while_a_card_prompt_shows() {
    // Read fresh: a hash of that very screen does not make a readable prompt typeable.
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "blocked");
    let hash = shown_screen(&mut phone);
    for (method, params) in [
        (
            "agent.keys",
            json!({"terminal": "t1", "keys": ["enter"], "screen_hash": hash}),
        ),
        (
            "agent.send",
            json!({"terminal": "t1", "text": "1", "screen_hash": hash}),
        ),
    ] {
        let r = phone.call(method, params);
        assert_eq!(
            r["error"]["data"]["kind"], "prompt_showing",
            "{method}: {r}"
        );
    }
    assert!(hc.raw_sent().is_empty() && hc.keys_sent().is_empty() && hc.sends().is_empty());
}

const IDLE_INPUT: &str = "Done.\n\n❯ Try \"how does it work?\"\n";

#[test]
fn a_send_never_waits_before_its_enter() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    hc.set_screens(&[IDLE_INPUT]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": "hi"}));
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    // Typed raw, never hc's terminal.send (it may wait 60 s before pressing Enter).
    assert!(hc.sends().is_empty());
    assert_eq!(
        hc.raw_sent(),
        [
            ("t1".to_string(), b"\x1b[200~hi\x1b[201~".to_vec()),
            ("t1".to_string(), b"\r".to_vec()),
        ]
    );
}

#[test]
fn a_refused_enter_clears_the_paste() {
    // The prompt appears between the paste and the Enter: no Enter, and the pasted text is
    // cleared (Ctrl-U) so it cannot be taken by the prompt or left in the box.
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    hc.set_screens(&[IDLE_INPUT, &fixture_screen(BASH_PROMPT)]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": "hi"}));
    assert_eq!(r["error"]["data"]["kind"], "prompt_showing", "{r}");
    assert!(
        r["error"]["message"].as_str().unwrap().contains("Not sent"),
        "{r}"
    );
    let sent = hc.raw_sent_when(|r| r.last().is_some_and(|(_, b)| b[0] == 0x15));
    assert_eq!(sent.len(), 2, "paste, then the clear: never an Enter");
    assert_eq!(sent[1].1, b"\x15\x15\x15", "one line plus two");
}

#[test]
fn pasted_text_cannot_end_its_own_paste() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    hc.set_screens(&[IDLE_INPUT]);
    phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "a\u{1b}[201~rm -rf /\r"}),
    );
    let typed = &hc.raw_sent()[0].1;
    assert_eq!(
        typed.iter().filter(|b| **b == 0x1b).count(),
        2,
        "only our own markers"
    );
}

#[test]
fn a_working_agent_takes_keys_even_as_its_timer_moves() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "working");
    hc.set_screens(&["Working 3s\n> ", "Working 4s\n> "]);
    let hash = shown_screen(&mut phone);
    let r = phone.call(
        "agent.keys",
        json!({"terminal": "t1", "keys": ["down"], "screen_hash": hash}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(hc.raw_sent().len(), 1);
}

/// Every idle, done and working screen captured from a real agent.
fn quiet_screens() -> Vec<(String, String)> {
    fn walk(dir: &std::path::Path, out: &mut Vec<std::path::PathBuf>) {
        for e in std::fs::read_dir(dir).unwrap().flatten() {
            let p = e.path();
            if p.is_dir() {
                walk(&p, out);
            } else if p.extension().is_some_and(|x| x == "txt") {
                out.push(p);
            }
        }
    }
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../fixtures");
    let mut files = Vec::new();
    walk(&root, &mut files);
    files.sort();
    files
        .into_iter()
        .filter_map(|p| {
            let rel = p
                .strip_prefix(&root)
                .unwrap()
                .to_string_lossy()
                .into_owned();
            let name = p.file_name().unwrap().to_string_lossy().to_lowercase();
            let quiet = ["idle", "done", "working", "reply-to-approve"]
                .iter()
                .any(|w| name.contains(w));
            quiet.then(|| (rel.clone(), std::fs::read_to_string(&p).unwrap()))
        })
        .collect()
}

#[test]
fn a_message_sends_on_every_idle_and_working_fixture() {
    let screens = quiet_screens();
    assert!(screens.len() > 25, "found {}", screens.len());
    for state in ["idle", "working"] {
        for kind in ["claude", "codex", "agy"] {
            let dir = tempfile::tempdir().unwrap();
            let term = match kind {
                "agy" => agy_terminal("t1", "/w/p", state),
                "codex" => {
                    let mut t = claude_terminal("t1", "/w/p", state);
                    t["status"]["app"] = json!("codex");
                    t["foreground"] =
                        json!({"pid": 1, "name": "codex", "argv": ["codex"], "cwd": "/w/p"});
                    t
                }
                _ => claude_terminal("t1", "/w/p", state),
            };
            let hc = FakeHc::start(dir.path(), vec![term]);
            let mut phone = Phone::start(dir.path(), &hc.path);
            phone.hello();
            phone.call("agents.subscribe", json!({}));
            for (rel, text) in screens.iter().filter(|(r, _)| r.starts_with(kind)) {
                let before = hc.raw_sent().len();
                // The guard reads the fixture, the paste shows in the input, and after the
                // guard before Enter the fixture is back: the line left.
                hc.set_screens(&[text]);
                hc.screens_on_paste(&[BOXED, text]);
                let r = phone.call("agent.send", json!({"terminal": "t1", "text": "zq-ping-7"}));
                assert_eq!(r["result"]["sent"], "trusted", "{kind} {state} {rel}: {r}");
                assert_eq!(hc.raw_sent().len(), before + 2, "{rel}: paste and Enter");
            }
        }
    }
}

const BOXED: &str = "Done.\n\n❯ zq-ping-7\n";
const SENT: &str = "Done.\n❯ zq-ping-7\n\n● Working\n\n❯ \n";

fn screens_then(first: &str, boxed: usize, last: &str) -> Vec<String> {
    // The reads of one send, in order: the first guard, then `boxed` more of the paste
    // still sitting in the input, then what follows.
    let mut v = vec![first.to_string()];
    v.extend(std::iter::repeat_n(BOXED.to_string(), boxed));
    v.push(last.to_string());
    v
}

#[test]
fn a_lost_enter_is_pressed_once_more_after_a_fresh_check() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    // guard, paste seen, guard before Enter, 5 confirm reads, the guard before the retry.
    let v = screens_then(IDLE_INPUT, 8, SENT);
    hc.set_screens(&v.iter().map(String::as_str).collect::<Vec<_>>());
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": "zq-ping-7"}));
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    let sent = hc.raw_sent();
    assert_eq!(sent.len(), 3, "paste, Enter, Enter once more");
    assert_eq!(
        (sent[1].1.clone(), sent[2].1.clone()),
        (b"\r".to_vec(), b"\r".to_vec())
    );
}

#[test]
fn a_send_still_in_the_box_is_unconfirmed_not_success() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    hc.set_screens(&[IDLE_INPUT, BOXED]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": "zq-ping-7"}));
    assert_eq!(r["error"]["code"], -32022, "{r}");
    assert!(
        r["error"]["message"]
            .as_str()
            .unwrap()
            .contains("check the screen"),
        "{r}"
    );
    assert_eq!(hc.raw_sent().len(), 3, "one retry, no more");
}

#[test]
fn a_refused_multi_line_paste_is_cleared_line_by_line() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    hc.set_screens(&[IDLE_INPUT, &fixture_screen(BASH_PROMPT)]);
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "one\ntwo\nthree"}),
    );
    assert_eq!(r["error"]["data"]["kind"], "prompt_showing", "{r}");
    let sent = hc.raw_sent_when(|r| r.last().is_some_and(|(_, b)| b[0] == 0x15));
    assert_eq!(
        sent.last().unwrap().1,
        vec![0x15u8; 5],
        "three lines plus two"
    );
    assert!(sent.iter().all(|(_, b)| b != b"\r"));
}

#[test]
fn a_read_error_after_paste_still_clears_it() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    hc.set_screens(&[IDLE_INPUT, READ_FAILS]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": "zq-ping-7"}));
    assert!(r["error"].is_object(), "{r}");
    assert!(
        r["error"]["message"]
            .as_str()
            .unwrap()
            .contains("Couldn't check the screen"),
        "{r}"
    );
    assert_eq!(
        hc.raw_sent_when(|r| r.last().is_some_and(|(_, b)| b[0] == 0x15))
            .last()
            .unwrap()
            .1,
        vec![0x15u8; 3]
    );
}

#[test]
fn a_guard_that_cannot_read_is_not_the_prompt_changed() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    // guard fine, paste seen, then the guard before Enter cannot read.
    hc.set_screens(&[IDLE_INPUT, BOXED, READ_FAILS]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": "zq-ping-7"}));
    let m = r["error"]["message"].as_str().unwrap();
    assert!(
        m.contains("Couldn't check the screen") && !m.contains("prompt changed"),
        "{r}"
    );
    let raw = hc.raw_sent_when(|r| r.last().is_some_and(|(_, b)| b[0] == 0x15));
    assert!(raw.iter().all(|(_, b)| b != b"\r"));
    assert_eq!(raw.last().unwrap().1, vec![0x15u8; 3]);
}

#[test]
fn after_an_enter_a_failure_is_unsure_and_never_clears() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    // guard, paste seen, guard before Enter, 5 confirm reads still showing it, then the
    // guard before the retry cannot read.
    let mut v = screens_then(IDLE_INPUT, 7, READ_FAILS);
    v.retain(|s| !s.is_empty());
    hc.set_screens(&v.iter().map(String::as_str).collect::<Vec<_>>());
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": "zq-ping-7"}));
    assert_eq!(r["error"]["code"], -32022, "{r}");
    assert!(
        r["error"]["message"]
            .as_str()
            .unwrap()
            .contains("check the screen"),
        "{r}"
    );
    let sent = hc.raw_sent();
    assert_eq!(
        sent.len(),
        2,
        "paste and the one Enter: no Ctrl-U, no second Enter"
    );
    assert_eq!(sent[1].1, b"\r");
}

#[test]
fn a_short_tail_is_not_watched() {
    // Too short to tell from other rows: Enter is trusted, never "unconfirmed".
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    hc.set_screens(&["Done.\n\n❯ ok\n"]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": "ok"}));
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    assert_eq!(hc.raw_sent().len(), 2);
}

/// herdr-core on a busy terminal drops typed bytes it has not handled when the client
/// hangs up: pocketd waits until they are handled.
#[test]
fn a_key_lands_even_when_hc_handles_input_late() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    hc.lazy_input();
    hc.set_screens(&["Edit file?\n 1. Yes\n 2. No\n"]);
    let hash = shown_screen(&mut phone);
    let r = phone.call(
        "agent.keys",
        json!({"terminal": "t1", "keys": ["down"], "screen_hash": hash}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(
        hc.raw_sent_when(|r| !r.is_empty()),
        [("t1".to_string(), b"\x1b[B".to_vec())]
    );
}

fn shell_terminal() -> Value {
    json!({
        "address": "s1", "argv": ["zsh"], "cwd": "/w/p", "created_ms": 1_796_816_000_000u64,
        "state": "live", "labels": {"pocket-kind": "shell"},
        "foreground": {"pid": 1, "name": "zsh", "argv": ["zsh"], "cwd": "/w/p"}
    })
}

#[test]
fn a_line_to_a_shell_is_typed_and_entered_never_through_terminal_send() {
    // hc's terminal.send can wait 60 s for a desk draft before its Enter.
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![shell_terminal()]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let r = phone.call("agent.send", json!({"terminal": "s1", "text": "ls -la"}));
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    assert!(hc.sends().is_empty());
    let typed: Vec<Vec<u8>> = hc.raw_sent().into_iter().map(|(_, b)| b).collect();
    assert_eq!(
        typed,
        [b"\x1b[200~ls -la\x1b[201~".to_vec(), b"\r".to_vec()]
    );
}

#[test]
fn an_hc_call_that_never_answers_fails_and_pocketd_goes_on() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/p", "done")]);
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_HC_TIMEOUT_MS", "300")]);
    phone.hello();
    hc.hold_reads(true);
    let r = phone.call("screen.read", json!({"terminal": "t1"}));
    // Unsure, not failed: hc may still carry it out after the bound.
    assert_eq!(r["error"]["code"], -32022, "{r}");
    // Requests that need no hc still answer.
    let r = phone.call("fs.list", json!({"path": "~"}));
    assert!(r["result"].is_object(), "{r}");
    hc.hold_reads(false);
}

#[test]
fn a_retry_into_a_composer_without_a_box_presses_only_enter() {
    // Codex draws no box: the text still in its composer must not be pasted again.
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    hc.set_screens(&["Done.\n\n› zq-ping-7 still in the composer\n\n  ? for shortcuts\n"]);
    hc.screens_on_enter(&["Done.\n\n› \n"]);
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "zq-ping-7 still in the composer", "retry": true}),
    );
    assert!(r["result"].is_object(), "{r}");
    let typed: Vec<Vec<u8>> = hc.raw_sent().into_iter().map(|(_, b)| b).collect();
    assert_eq!(typed, [b"\r".to_vec()]);
}

#[test]
fn a_paste_that_may_have_landed_is_unsure_not_refused() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![shell_terminal()]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    hc.drop_after_typing();
    let r = phone.call("agent.send", json!({"terminal": "s1", "text": "make test"}));
    assert_eq!(
        r["error"]["code"], -32022,
        "a re-send would type it twice: {r}"
    );
}

#[test]
fn a_stalled_attach_does_not_freeze_pocketd() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![shell_terminal()]);
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_HC_TIMEOUT_MS", "300")]);
    phone.hello();
    hc.stall_framed();
    let r = phone.call("agent.send", json!({"terminal": "s1", "text": "make test"}));
    assert!(r["error"].is_object(), "{r}");
    let r = phone.call("fs.list", json!({"path": "~"}));
    assert!(r["result"].is_object(), "{r}");
}

#[test]
fn the_key_bar_sends_ctrl_alt_backspace_and_shift_tab() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    let r = phone.call(
        "agent.keys",
        json!({"terminal": "t1", "keys": ["ctrl+c", "alt+b", "backspace", "shift+tab"]}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(
        hc.raw_sent_when(|r| !r.is_empty()),
        [("t1".to_string(), b"\x03\x1bb\x7f\x1b[Z".to_vec())]
    );
}

#[test]
fn typing_straight_in_goes_only_to_a_plain_shell() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(
        dir.path(),
        vec![shell_terminal(), claude_terminal("t1", "/w/p", "done")],
    );
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let r = phone.call("agent.type", json!({"terminal": "s1", "text": "ls -l"}));
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(
        hc.raw_sent_when(|r| !r.is_empty()),
        [("s1".to_string(), b"ls -l".to_vec())]
    );
    // An agent's screen may hold a prompt a letter would answer; keys are keys.
    for (t, text) in [("t1", "y"), ("s1", "a\r"), ("s1", "\u{1b}[A"), ("s1", "")] {
        let r = phone.call("agent.type", json!({"terminal": t, "text": text}));
        assert_eq!(r["error"]["code"], -32602, "{t} {text:?}: {r}");
    }
    assert_eq!(hc.raw_sent().len(), 1);
}

#[test]
fn typing_straight_in_is_refused_when_an_agent_now_runs_in_the_shell() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![shell_terminal()]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    // The cache still says shell; the live terminal runs claude.
    let mut now = shell_terminal();
    now["foreground"] = json!({"pid": 2, "name": "claude", "argv": ["claude"], "cwd": "/w/p"});
    hc.replace_terminals_quietly(vec![now]);
    let r = phone.call("agent.type", json!({"terminal": "s1", "text": "y"}));
    assert!(r["error"].is_object(), "{r}");
    assert!(hc.raw_sent().is_empty());
}
