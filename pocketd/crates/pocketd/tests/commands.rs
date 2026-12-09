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
    for keys in [json!(["y"]), json!(["ctrl+d"]), json!([]), json!("enter")] {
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
    assert_eq!(hc.raw_sent(), [("t1".to_string(), b"\x1b[B".to_vec())]);
    let r = phone.call(
        "agent.send",
        json!({"terminal": "t1", "text": "hi", "screen_hash": hash}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(hc.raw_sent().len(), 3, "the key, the text, its Enter");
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
    assert_eq!(r["result"], json!({}), "{r}");
    // Typed raw, never hc's terminal.send (it may wait 60 s before pressing Enter).
    assert!(hc.sends().is_empty());
    assert_eq!(
        hc.raw_sent(),
        [
            ("t1".to_string(), b"\x1b[200~hi\x1b[201~".to_vec()),
            ("t1".to_string(), b"\r".to_vec()),
        ]
    );

    // The screen read just before the Enter shows a prompt now: the text is typed, the
    // Enter is not.
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    hc.set_screens(&[IDLE_INPUT, &fixture_screen(BASH_PROMPT)]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": "hi"}));
    assert_eq!(r["error"]["data"]["kind"], "prompt_showing", "{r}");
    assert_eq!(hc.raw_sent().len(), 1, "no Enter");
}

#[test]
fn a_send_does_not_clobber_a_draft_at_the_desk() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, mut phone) = phone_with(dir.path(), "done");
    hc.set_screens(&["Done.\n\n❯ half a thought\n"]);
    let r = phone.call("agent.send", json!({"terminal": "t1", "text": "hi"}));
    assert!(
        r["error"]["message"]
            .as_str()
            .unwrap()
            .contains("typing at the desk"),
        "{r}"
    );
    assert!(hc.raw_sent().is_empty() && hc.sends().is_empty());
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
