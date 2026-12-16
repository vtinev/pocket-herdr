//! Drives the real `pocketd serve` binary over stdin/stdout against a fake herdr-core socket.

mod common;

use common::*;
use serde_json::json;
use std::thread;
use std::time::Instant;

#[test]
fn hello_reports_versions() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    let r = phone.hello();
    assert_eq!(r["result"]["pocketd_version"], VERSION);
    assert_eq!(r["result"]["hc_version"], "0.1.23");
    assert!(r["result"]["machine"].is_string());
    assert!(r["result"]["user"].is_string());
}

#[test]
fn hello_rejects_other_app_version() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    let r = phone.call("hello", json!({"app_version": "9.9.9"}));
    assert_eq!(r["error"]["code"], -32010);
    assert_eq!(r["error"]["data"]["pocketd_version"], VERSION);
}

#[test]
fn hello_reports_hc_not_running() {
    let dir = tempfile::tempdir().unwrap();
    let missing = dir.path().join("nothing.sock");
    let mut phone = Phone::start(dir.path(), &missing);
    let r = phone.hello();
    assert_eq!(r["error"]["code"], -32030);
    assert_eq!(
        r["error"]["data"]["socket"],
        missing.to_string_lossy().as_ref()
    );
}

#[test]
fn agents_subscribe_returns_snapshot_then_changes_only() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(
        dir.path(),
        vec![
            claude_terminal("t1", "/w/a", "working"),
            claude_terminal("t2", "/w/b", "working"),
        ],
    );
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let snap = phone.call("agents.subscribe", json!({}));
    let agents = snap["result"]["agents"].as_array().unwrap();
    assert_eq!(agents.len(), 2);
    assert_eq!(agents[0]["phase"], "working");

    // t1 now needs the person; t2 is unchanged and t3 is new.
    hc.set_terminals(vec![
        claude_terminal("t1", "/w/a", "blocked"),
        claude_terminal("t2", "/w/b", "working"),
        claude_terminal("t3", "/w/c", "idle"),
    ]);
    let changed = phone.notification("agents.changed");
    let upsert: Vec<(&str, &str)> = changed["params"]["upsert"]
        .as_array()
        .unwrap()
        .iter()
        .map(|a| {
            (
                a["terminal"].as_str().unwrap(),
                a["phase"].as_str().unwrap(),
            )
        })
        .collect();
    assert_eq!(upsert, [("t1", "needs_you"), ("t3", "idle")]);
    assert_eq!(changed["params"]["removed"], json!([]));

    // t2 goes away.
    hc.set_terminals(vec![
        claude_terminal("t1", "/w/a", "blocked"),
        claude_terminal("t3", "/w/c", "idle"),
    ]);
    let changed = phone.notification("agents.changed");
    assert_eq!(changed["params"]["upsert"], json!([]));
    assert_eq!(changed["params"]["removed"], json!(["t2"]));
}

#[test]
fn chat_subscribe_streams_appended_lines() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/chat";
    let log = claude_log(dir.path(), cwd, &[&user_line("u1", "first")]);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert_eq!(texts(&sub["result"]["events"]), ["first"]);
    assert_eq!(sub["result"]["has_older"], false);
    let sub_id = sub["result"]["sub"].clone();

    append(&log, &user_line("u2", "second"));
    let pushed = phone.notification("chat.events");
    assert_eq!(pushed["params"]["sub"], sub_id);
    assert_eq!(texts(&pushed["params"]["events"]), ["second"]);
    assert!(pushed["params"]["cursor"]["offset"].as_u64().unwrap() > 0);
}

#[test]
fn a_chat_waits_for_its_log_and_then_streams_it() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/fresh";
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "blocked")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    // A fresh agent on its trust screen has no log yet: that is not an error.
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert!(sub["error"].is_null(), "{sub}");
    assert_eq!(sub["result"]["events"], json!([]));
    assert_eq!(sub["result"]["waiting"], true);
    let sub_id = sub["result"]["sub"].clone();

    claude_log(dir.path(), cwd, &[&user_line("u1", "hello")]);
    let pushed = phone.notification("chat.events");
    assert_eq!(pushed["params"]["sub"], sub_id);
    assert_eq!(texts(&pushed["params"]["events"]), ["hello"]);
}

/// A log line whose time is before any terminal in these tests was created.
fn old_line(id: &str, text: &str) -> String {
    let mut v: serde_json::Value = serde_json::from_str(&user_line(id, text)).unwrap();
    v["timestamp"] = json!("2026-12-09T10:00:00.000Z");
    v.to_string()
}

/// Two chats are open: the waiting `t1` and a busy `t2` in another folder. Appending to
/// `t2`'s log and reading its event means a whole poll tick, which looks for waiting logs
/// first, has run since the append. Fails if `t1` was sent anything meanwhile.
fn after_a_poll_tick(
    phone: &mut Phone,
    other_log: &std::path::Path,
    other_sub: &serde_json::Value,
    n: u32,
) {
    append(other_log, &user_line(&format!("tick{n}"), "tick"));
    let pushed = phone.notification("chat.events");
    assert_eq!(&pushed["params"]["sub"], other_sub, "t1 was sent {pushed}");
}

fn waiting_pair(
    dir: &std::path::Path,
) -> (
    FakeHc,
    Phone,
    serde_json::Value,
    serde_json::Value,
    std::path::PathBuf,
) {
    let other_log = claude_log(dir, "/w/other", &[&user_line("o1", "other")]);
    let hc = FakeHc::start(
        dir,
        vec![
            claude_terminal("t1", "/w/fresh", "blocked"),
            claude_terminal("t2", "/w/other", "working"),
        ],
    );
    let mut phone = Phone::start(dir, &hc.path);
    phone.hello();
    let waiting = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert_eq!(waiting["result"]["waiting"], true, "{waiting}");
    let busy = phone.call("chat.subscribe", json!({"terminal": "t2"}));
    (
        hc,
        phone,
        waiting["result"]["sub"].clone(),
        busy["result"]["sub"].clone(),
        other_log,
    )
}

#[test]
fn a_waiting_chat_never_takes_an_older_agents_log() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone, sub1, sub2, other_log) = waiting_pair(dir.path());
    // Another agent's log, from before this terminal existed, appears in the same folder.
    let folder = claude_log(dir.path(), "/w/fresh", &[])
        .parent()
        .unwrap()
        .to_path_buf();
    std::fs::remove_file(folder.join("session.jsonl")).unwrap();
    std::fs::write(
        folder.join("older.jsonl"),
        format!("{}\n", old_line("x1", "theirs")),
    )
    .unwrap();
    for n in 0..2 {
        after_a_poll_tick(&mut phone, &other_log, &sub2, n);
    }
    // Its own log starts: that one is streamed, and only that one.
    claude_log(dir.path(), "/w/fresh", &[&user_line("m1", "mine")]);
    let pushed = phone.notification("chat.events");
    assert_eq!(pushed["params"]["sub"], sub1);
    assert_eq!(texts(&pushed["params"]["events"]), ["mine"]);
}

#[test]
fn a_waiting_chat_waits_for_its_log_to_have_a_first_record() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone, sub1, sub2, other_log) = waiting_pair(dir.path());
    // The log file exists but is empty (its first record is not written yet), and an older
    // agent's log was touched after it: neither may be taken.
    let folder = claude_log(dir.path(), "/w/fresh", &[])
        .parent()
        .unwrap()
        .to_path_buf();
    std::fs::write(
        folder.join("older.jsonl"),
        format!("{}\n", old_line("x1", "theirs")),
    )
    .unwrap();
    // The older log is the most recently touched file, as the empty one is not.
    let touched = std::time::SystemTime::now() + std::time::Duration::from_secs(60);
    std::fs::File::options()
        .write(true)
        .open(folder.join("older.jsonl"))
        .unwrap()
        .set_modified(touched)
        .unwrap();
    for n in 0..2 {
        after_a_poll_tick(&mut phone, &other_log, &sub2, n);
    }
    append(&folder.join("session.jsonl"), &user_line("m1", "mine"));
    let pushed = phone.notification("chat.events");
    assert_eq!(pushed["params"]["sub"], sub1);
    assert_eq!(texts(&pushed["params"]["events"]), ["mine"]);
}

#[test]
fn unsubscribe_stops_the_waiting_search() {
    let dir = tempfile::tempdir().unwrap();
    let (_hc, mut phone, sub1, sub2, other_log) = waiting_pair(dir.path());
    let gone = phone.call("chat.unsubscribe", json!({"sub": sub1}));
    assert!(gone["error"].is_null(), "{gone}");
    // Its log appears after the chat was closed: nothing is bound or sent for it.
    claude_log(dir.path(), "/w/fresh", &[&user_line("m1", "mine")]);
    for n in 0..2 {
        after_a_poll_tick(&mut phone, &other_log, &sub2, n);
    }
}

#[test]
fn chat_subscribe_with_cursor_sends_only_newer() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/resume";
    let log = claude_log(
        dir.path(),
        cwd,
        &[&user_line("u1", "one"), &user_line("u2", "two")],
    );
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let first = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    let cursor = first["result"]["cursor"].clone();
    phone.call("chat.unsubscribe", json!({"sub": first["result"]["sub"]}));

    append(&log, &user_line("u3", "three"));
    let again = phone.call(
        "chat.subscribe",
        json!({"terminal": "t1", "cursor": cursor}),
    );
    assert_eq!(texts(&again["result"]["events"]), ["three"]);
}

#[test]
fn chat_older_pages_before_the_window() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/older";
    let lines: Vec<String> = (0..5)
        .map(|i| user_line(&format!("u{i}"), &format!("m{i}")))
        .collect();
    let refs: Vec<&str> = lines.iter().map(String::as_str).collect();
    claude_log(dir.path(), cwd, &refs);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1", "window": 2}));
    assert_eq!(texts(&sub["result"]["events"]), ["m3", "m4"]);
    assert_eq!(sub["result"]["has_older"], true);
    let before = sub["result"]["start"].clone();
    let older = phone.call(
        "chat.older",
        json!({"terminal": "t1", "before": before, "limit": 2}),
    );
    assert_eq!(texts(&older["result"]["events"]), ["m1", "m2"]);
    assert_eq!(older["result"]["has_older"], true);
}

#[test]
fn a_subagent_thread_streams_its_own_log() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/sub";
    let main = claude_log(dir.path(), cwd, &[&user_line("u1", "main")]);
    let subs = main.with_extension("").join("subagents");
    std::fs::create_dir_all(&subs).unwrap();
    let sublog = subs.join("agent-a1.jsonl");
    // Records in a subagent's log are all marked as sidechain.
    let side = |id: &str, text: &str| {
        let mut v: serde_json::Value = serde_json::from_str(&user_line(id, text)).unwrap();
        v["isSidechain"] = json!(true);
        v.to_string()
    };
    std::fs::write(&sublog, format!("{}\n", side("s1", "from the sub"))).unwrap();
    std::fs::write(
        subs.join("agent-a1.meta.json"),
        json!({"toolUseId": "toolu_1", "description": "look around"}).to_string(),
    )
    .unwrap();
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let sub = phone.call(
        "chat.subscribe",
        json!({"terminal": "t1", "subagent": "toolu_1"}),
    );
    assert_eq!(texts(&sub["result"]["events"]), ["from the sub"]);
    let sub_id = sub["result"]["sub"].clone();

    append(&sublog, &side("s2", "more"));
    let pushed = phone.notification("chat.events");
    assert_eq!(pushed["params"]["sub"], sub_id);
    assert_eq!(texts(&pushed["params"]["events"]), ["more"]);

    let older = phone.call(
        "chat.older",
        json!({"terminal": "t1", "subagent": "toolu_1", "before": sub["result"]["start"], "limit": 2}),
    );
    assert_eq!(older["result"]["events"], json!([]));
    let unknown = phone.call(
        "chat.subscribe",
        json!({"terminal": "t1", "subagent": "toolu_9"}),
    );
    assert_eq!(unknown["error"]["code"], -32042);
}

#[test]
fn a_subagent_thread_pages_back_through_its_own_log() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/subolder";
    let main = claude_log(
        dir.path(),
        cwd,
        &[&user_line("u1", "main one"), &user_line("u2", "main two")],
    );
    let subs = main.with_extension("").join("subagents");
    std::fs::create_dir_all(&subs).unwrap();
    let side = |id: &str, text: &str| {
        let mut v: serde_json::Value = serde_json::from_str(&user_line(id, text)).unwrap();
        v["isSidechain"] = json!(true);
        v.to_string()
    };
    let lines: String = (0..5)
        .map(|i| side(&format!("s{i}"), &format!("s{i}")) + "\n")
        .collect();
    std::fs::write(subs.join("agent-a1.jsonl"), lines).unwrap();
    std::fs::write(
        subs.join("agent-a1.meta.json"),
        json!({"toolUseId": "toolu_1", "description": "look around"}).to_string(),
    )
    .unwrap();
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let sub = phone.call(
        "chat.subscribe",
        json!({"terminal": "t1", "subagent": "toolu_1", "window": 2}),
    );
    assert_eq!(texts(&sub["result"]["events"]), ["s3", "s4"], "{sub}");
    assert_eq!(sub["result"]["has_older"], true);
    let older = phone.call(
        "chat.older",
        json!({"terminal": "t1", "subagent": "toolu_1", "before": sub["result"]["start"], "limit": 2}),
    );
    assert_eq!(texts(&older["result"]["events"]), ["s1", "s2"], "{older}");
    assert_eq!(older["result"]["has_older"], true);
    let first = phone.call(
        "chat.older",
        json!({"terminal": "t1", "subagent": "toolu_1", "before": older["result"]["start"], "limit": 2}),
    );
    assert_eq!(
        texts(&first["result"]["events"]),
        ["s0"],
        "never the parent's: {first}"
    );
    assert_eq!(first["result"]["has_older"], false);
}

#[test]
fn a_subagent_thread_gets_no_live_screen() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/sublive";
    let main = claude_log(dir.path(), cwd, &[&user_line("u1", "main")]);
    let subs = main.with_extension("").join("subagents");
    std::fs::create_dir_all(&subs).unwrap();
    let sublog = subs.join("agent-a1.jsonl");
    std::fs::write(&sublog, "").unwrap();
    std::fs::write(
        subs.join("agent-a1.meta.json"),
        json!({"toolUseId": "toolu_1"}).to_string(),
    )
    .unwrap();
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    phone.call(
        "chat.subscribe",
        json!({"terminal": "t1", "subagent": "toolu_1"}),
    );
    // Each tick reads live text before it polls logs: once the event of a later tick has
    // arrived, every earlier tick's live text would be in the backlog already.
    for i in 0..2 {
        append(&sublog, &user_line(&format!("s{i}"), "tick"));
        phone.notification("chat.events");
    }
    assert!(
        phone.backlog.iter().all(|v| v["method"] != "chat.live"),
        "{:?}",
        phone.backlog
    );
}

#[test]
fn chat_subscribe_for_unknown_terminal_is_an_error() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let r = phone.call("chat.subscribe", json!({"terminal": "t404"}));
    assert_eq!(r["error"]["code"], -32040);
}

#[test]
fn requests_before_hello_are_refused() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["error"]["code"], -32002);
}

#[test]
fn exits_on_stdin_eof() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    phone.stdin.take();
    // Poll for the exit: the condition is awaited, never slept for as a duration.
    let deadline = Instant::now() + WAIT;
    let status = loop {
        if let Some(status) = phone.child.try_wait().unwrap() {
            break status;
        }
        assert!(
            Instant::now() < deadline,
            "pocketd kept running after stdin closed"
        );
        thread::yield_now();
    };
    assert!(status.success(), "{status:?}");
}

#[test]
fn a_working_agy_chat_shows_what_its_screen_has_before_the_log_does() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/agy";
    let user = json!({"step_index": 0, "source": "USER_EXPLICIT", "type": "USER_INPUT",
        "status": "DONE", "created_at": "2026-12-09T11:34:00Z", "content": "count"})
    .to_string();
    agy_log(dir.path(), cwd, &[&user]);
    let hc = FakeHc::start(dir.path(), vec![agy_terminal("t1", cwd, "working")]);
    let sep = "────────────────────────────────────────";
    let screen = |body: &str| format!("{sep}\n> count\n{body}\n{sep}\n>\n{sep}\nesc to cancel\n");
    hc.set_screens(&[
        &screen("⣷  Generating..."),
        &screen("▸ Thought for 2s\n  one\n  two"),
    ]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    let sub_id = sub["result"]["sub"].clone();

    let live = phone.notification("chat.live");
    assert_eq!(live["params"]["sub"], sub_id);
    assert_eq!(live["params"]["text"], "Generating…");
    let live = phone.notification("chat.live");
    assert_eq!(live["params"]["text"], "Thought for 2s\none\ntwo");

    // The turn ends: the live part goes, once.
    hc.set_terminals(vec![agy_terminal("t1", cwd, "idle")]);
    let live = phone.notification("chat.live");
    assert_eq!(live["params"]["text"], serde_json::Value::Null);
}

#[test]
fn a_working_claude_chat_shows_its_status_and_step_before_the_log_does() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/claude-live";
    claude_log(dir.path(), cwd, &[&user_line("u1", "count")]);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "working")]);
    let sep = "────────────────────────────────────────";
    let screen = |body: &str, rows: &str| {
        format!("● earlier\n\n{body}\n\n\n{sep}\n❯ \n{sep}\n  ⏵⏵ auto mode on · esc to interrupt\n{rows}")
    };
    hc.set_screens(&[
        &screen("✻ Considering… (3s · ↓ 12 tokens)", ""),
        &screen(
            "● Reading 1 file…\n  ⎿  a.txt\n✶ Considering… (5s · ↓ 40 tokens)",
            "  ● main\n  ◯ general-purpose  Reading a.txt",
        ),
    ]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    let sub_id = sub["result"]["sub"].clone();

    let live = phone.notification("chat.live");
    assert_eq!(live["params"]["sub"], sub_id);
    assert_eq!(live["params"]["text"], "Considering… (3s · ↓ 12 tokens)");
    let live = phone.notification("chat.live");
    assert_eq!(
        live["params"]["text"],
        "Considering… (5s · ↓ 40 tokens)\nReading 1 file…\na.txt\ngeneral-purpose · Reading a.txt"
    );

    // The turn ends: the live part goes, once.
    hc.set_terminals(vec![claude_terminal("t1", cwd, "idle")]);
    let live = phone.notification("chat.live");
    assert_eq!(live["params"]["text"], serde_json::Value::Null);
}

#[test]
fn a_failed_screen_read_clears_the_live_text() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/claude-fail";
    claude_log(dir.path(), cwd, &[&user_line("u1", "count")]);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "working")]);
    let sep = "────────────────────────────────────────";
    hc.set_screens(&[&format!(
        "● x\n\n✻ Considering… (3s · ↓ 12 tokens)\n{sep}\n❯ \n{sep}\n"
    )]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    phone.call("chat.subscribe", json!({"terminal": "t1"}));
    let live = phone.notification("chat.live");
    assert_eq!(live["params"]["text"], "Considering… (3s · ↓ 12 tokens)");

    // The screen can no longer be read while the agent still works: old text is not kept.
    hc.fail_reads();
    let live = phone.notification("chat.live");
    assert_eq!(live["params"]["text"], serde_json::Value::Null);
}

fn hello_phone(dir: &std::path::Path, hc: &FakeHc) -> Phone {
    let mut phone = Phone::start(dir, &hc.path);
    phone.hello();
    phone
}

#[test]
fn rename_is_gone_so_names_match_herdr_app() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/app", "idle")]);
    let mut phone = hello_phone(dir.path(), &hc);
    let r = phone.call("agent.rename", json!({"terminal": "t1", "title": "x"}));
    assert_eq!(r["error"]["code"], -32601);
    assert!(hc.labels().is_empty());
}

#[test]
fn end_kills_the_terminal() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/app", "idle")]);
    let mut phone = hello_phone(dir.path(), &hc);
    let r = phone.call("agent.end", json!({"terminal": "t1"}));
    assert_eq!(r["result"], json!({}));
    assert_eq!(hc.kills(), vec![json!({"terminal": "t1"})]);
}

#[test]
fn end_of_a_gone_terminal_says_so() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    hc.fail_kill_with("not_found", "no such terminal t1");
    let mut phone = hello_phone(dir.path(), &hc);
    let r = phone.call("agent.end", json!({"terminal": "t1"}));
    assert_eq!(r["error"]["code"], -32050);
    assert_eq!(r["error"]["message"], "no such terminal t1");
    assert_eq!(r["error"]["data"]["kind"], "not_found");
}

#[test]
fn another_hc_refusal_is_not_classified_as_gone() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    hc.fail_kill_with("unavailable", "machine busy");
    let mut phone = hello_phone(dir.path(), &hc);
    let r = phone.call("agent.end", json!({"terminal": "t1"}));
    assert_eq!(r["error"]["code"], -32050);
    assert_eq!(r["error"]["data"]["kind"], "unavailable");
}

/// herdr-core holds a read that asks for history after new output for ~2.5 s, and a working
/// agent always has new output: the live read must not hold up anything else.
#[test]
fn a_slow_live_read_holds_up_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/agy";
    let user = json!({"step_index": 0, "source": "USER_EXPLICIT", "type": "USER_INPUT",
        "status": "DONE", "created_at": "2026-12-09T11:34:00Z", "content": "count"})
    .to_string();
    agy_log(dir.path(), cwd, &[&user]);
    let hc = FakeHc::start(dir.path(), vec![agy_terminal("t1", cwd, "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    let before = hc.reads().len();
    hc.hold_reads(true);
    phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert!(hc.wait_until(|h| h.reads().len() > before), "no live read");
    // The live read hangs; the session still answers.
    let r = phone.call("fs.list", json!({"path": dir.path().to_str().unwrap()}));
    hc.hold_reads(false);
    assert!(r["result"]["entries"].is_array(), "{r}");
}

/// A fake `/proc` in `dir`: boot at 2026-12-09T10:33:20Z, `pid` started `secs` after boot.
/// Returns its path for `POCKET_PROC_ROOT`.
fn proc_with(dir: &std::path::Path, pid: i32, secs: u64) -> String {
    let root = dir.join("proc");
    std::fs::create_dir_all(root.join(pid.to_string())).unwrap();
    std::fs::write(root.join("stat"), "btime 1796812400\n").unwrap();
    let mut rest = vec!["0".to_string(); 30];
    rest[0] = "S".into();
    rest[19] = (secs * 100).to_string();
    std::fs::write(
        root.join(pid.to_string()).join("stat"),
        format!("{pid} (claude) {}", rest.join(" ")),
    )
    .unwrap();
    root.to_string_lossy().into_owned()
}

/// pocketd after `hello`, once the desk layout's own `terminal.list` (on its own
/// connection) is in: what follows in `hc.calls()` is the phone's doing.
fn settled_phone(dir: &std::path::Path, hc: &FakeHc, env: &[(&str, &str)]) -> Phone {
    let mut phone = Phone::start_with(dir, &hc.path, env);
    phone.hello();
    assert!(hc.wait_until(|h| h.calls().iter().any(|c| c == "terminal.list")));
    phone
}

/// Every write, with a run id that is not the terminal's.
fn writes_with(run: &str) -> Vec<(&'static str, serde_json::Value)> {
    vec![
        (
            "agent.send",
            json!({"terminal": "t1", "text": "hello there", "run_id": run}),
        ),
        ("agent.interrupt", json!({"terminal": "t1", "run_id": run})),
        ("agent.end", json!({"terminal": "t1", "run_id": run})),
        (
            "agent.set_model",
            json!({"terminal": "t1", "id": "opus", "run_id": run}),
        ),
        (
            "ask.answer",
            json!({"terminal": "t1", "ask_id": "0123456789abcdef", "choice_id": "1", "run_id": run}),
        ),
        (
            "ask.answer",
            json!({"terminal": "t1", "ask_id": "0123456789abcdef", "choice_ids": ["1"], "run_id": run}),
        ),
        (
            "agent.keys",
            json!({"terminal": "t1", "keys": ["down"], "run_id": run}),
        ),
        (
            "agent.put",
            json!({"terminal": "t1", "name": "a.txt", "data": "aGk=", "run_id": run}),
        ),
    ]
}

fn assert_refused_after_one_list(phone: &mut Phone, hc: &FakeHc, run: &str) {
    for (method, params) in writes_with(run) {
        let before = hc.calls().len();
        let r = phone.call(method, params.clone());
        assert_eq!(r["error"]["code"], -32044, "{method} {params}: {r}");
        assert_eq!(r["error"]["message"], "a new agent started here", "{r}");
        assert_eq!(hc.calls()[before..], ["terminal.list"], "{method} {params}");
    }
    assert!(hc.keys_sent().is_empty() && hc.kills().is_empty() && hc.puts().is_empty());
    assert!(hc.raw_sent().is_empty(), "{:?}", hc.raw_sent());
}

#[test]
fn a_write_for_another_run_is_refused_before_anything_is_done() {
    let dir = tempfile::tempdir().unwrap();
    let root = proc_with(dir.path(), 1, 3600 + 30);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/app", "idle")]);
    let mut phone = settled_phone(dir.path(), &hc, &[("POCKET_PROC_ROOT", &root)]);
    assert_refused_after_one_list(&mut phone, &hc, "p1-1796816000000");
}

#[test]
fn the_cached_table_never_lets_an_old_run_write() {
    let dir = tempfile::tempdir().unwrap();
    let root = proc_with(dir.path(), 1, 3600 + 30);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/app", "idle")]);
    let mut phone = settled_phone(dir.path(), &hc, &[("POCKET_PROC_ROOT", &root)]);
    let snapshot = phone.call("agents.subscribe", json!({}));
    let seen = snapshot["result"]["agents"][0]["run_id"]
        .as_str()
        .unwrap()
        .to_string();
    assert_eq!(seen, "p1-1796816030000");

    // Another agent now runs there (pid 2, no start time); no event tells pocketd.
    let mut next = claude_terminal("t1", "/w/app", "idle");
    next["foreground"]["pid"] = json!(2);
    hc.replace_terminals_quietly(vec![next]);
    assert_refused_after_one_list(&mut phone, &hc, &seen);

    // The terminal is gone: refused the same way.
    hc.replace_terminals_quietly(vec![]);
    assert_refused_after_one_list(&mut phone, &hc, &seen);
}

#[test]
fn a_write_for_the_current_run_or_none_goes_ahead() {
    let dir = tempfile::tempdir().unwrap();
    let root = proc_with(dir.path(), 1, 3600 + 30);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/app", "idle")]);
    let mut phone = settled_phone(dir.path(), &hc, &[("POCKET_PROC_ROOT", &root)]);

    let before = hc.calls().len();
    let r = phone.call(
        "agent.interrupt",
        json!({"terminal": "t1", "run_id": "p1-1796816030000"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(
        hc.calls()[before..],
        ["terminal.list", "terminal.interrupt"]
    );

    // No run id: as before, with no extra read.
    let before = hc.calls().len();
    let r = phone.call("agent.interrupt", json!({"terminal": "t1"}));
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(hc.calls()[before..], ["terminal.interrupt"]);

    let r = phone.call(
        "agent.end",
        json!({"terminal": "t1", "run_id": "p1-1796816030000"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(hc.kills(), vec![json!({"terminal": "t1"})]);
}

#[test]
fn a_herdr_core_agent_has_no_backend_fields_on_the_wire() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/a", "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let snap = phone.call("agents.subscribe", json!({}));
    let agent = &snap["result"]["agents"][0];
    assert_eq!(agent["terminal"], "t1", "{snap}");
    for key in ["backend", "capabilities", "unavailable_reasons"] {
        assert!(agent.get(key).is_none(), "{key} must be left out: {agent}");
    }
}
