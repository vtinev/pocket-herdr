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
