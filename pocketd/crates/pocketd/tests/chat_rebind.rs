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

/// A fake `/proc` under `root`: each (pid, seconds after boot) started then.
fn fake_proc(root: &Path, procs: &[(i32, u64)]) {
    std::fs::create_dir_all(root).unwrap();
    // Boot at T1 - 1 h.
    std::fs::write(root.join("stat"), format!("btime {}\n", T1 / 1000 - 3600)).unwrap();
    for (pid, secs) in procs {
        let mut rest = vec!["0".to_string(); 30];
        rest[0] = "S".into();
        rest[19] = (secs * 100).to_string();
        std::fs::create_dir_all(root.join(pid.to_string())).unwrap();
        std::fs::write(
            root.join(pid.to_string()).join("stat"),
            format!("{pid} (codex) {}", rest.join(" ")),
        )
        .unwrap();
    }
}

fn with_pid(mut t: serde_json::Value, pid: i32) -> serde_json::Value {
    t["foreground"]["pid"] = json!(pid);
    t
}

#[test]
fn codex_shared_folder_orders_by_process_start() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/order";
    let proc_root = dir.path().join("proc");
    // t1's terminal is older, but codex started in it after t2's did.
    // Seconds after boot (T1 - 1 h): t2's codex at T2 + 30 s, t1's at T2 + 4 min.
    fake_proc(&proc_root, &[(11, 3600 + 300 + 240), (12, 3600 + 300 + 30)]);
    rollout(
        dir.path(),
        "rollout-t2own.jsonl",
        cwd,
        "2026-12-09T11:39:20.000Z",
    );
    rollout(
        dir.path(),
        "rollout-t1own.jsonl",
        cwd,
        "2026-12-09T11:43:20.000Z",
    );
    let hc = FakeHc::start(
        dir.path(),
        vec![
            with_pid(codex_terminal("t1", cwd, T1), 11),
            with_pid(codex_terminal("t2", cwd, T2), 12),
        ],
    );
    let root = proc_root.to_string_lossy().into_owned();
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t2"}));
    assert!(
        sub["result"]["cursor"]["file"]
            .as_str()
            .unwrap()
            .ends_with("rollout-t2own.jsonl"),
        "{sub}"
    );
}

#[test]
fn guess_never_moves_to_a_neighbours_session() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/alone";
    // Started before the terminal: a guess (a resumed session, say).
    let old = rollout(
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

    // Another codex in the folder starts its own session.
    hc.set_terminals(vec![
        codex_terminal("t1", cwd, T1),
        codex_terminal("t3", cwd, T2),
    ]);
    rollout(
        dir.path(),
        "rollout-t3.jsonl",
        cwd,
        "2026-12-09T11:38:25.000Z",
    );
    // t1 keeps its own conversation: the next thing it hears is from it.
    append(&old, &json!({"type": "event_msg"}).to_string());
    append(&old, &json!({"type": "response_item", "payload": {"type": "message", "role": "user", "content": [{"type": "input_text", "text": "still t1"}]}}).to_string());
    let pushed = phone.notification("chat.events");
    assert!(
        pushed["params"]["cursor"]["file"]
            .as_str()
            .unwrap()
            .ends_with("rollout-old.jsonl"),
        "{pushed}"
    );
}

fn codex_user(text: &str) -> String {
    json!({"type": "response_item", "payload": {"type": "message", "id": text, "role": "user",
        "content": [{"type": "input_text", "text": text}]}})
    .to_string()
}

/// `/new` in Codex begins another rollout in the same terminal: the open chat moves
/// to it (only an agent alone in its folder: a neighbour's would look the same).
#[test]
fn codex_chat_moves_to_the_rollout_a_new_session_begins() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/codex-new";
    let a = rollout(
        dir.path(),
        "rollout-a.jsonl",
        cwd,
        "2026-12-09T11:33:25.000Z",
    );
    append(&a, &codex_user("hello a"));
    let hc = FakeHc::start(dir.path(), vec![codex_terminal("t1", cwd, T1)]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert_eq!(texts(&sub["result"]["events"]), ["hello a"], "{sub}");

    let b = rollout(
        dir.path(),
        "rollout-b.jsonl",
        cwd,
        "2026-12-09T11:40:00.000Z",
    );
    append(&b, &codex_user("hello b"));
    let pushed = phone.notification("chat.events");
    assert!(pushed["params"]["cursor"]["file"]
        .as_str()
        .unwrap()
        .ends_with("rollout-b.jsonl"));
    assert_eq!(texts(&pushed["params"]["events"]), ["hello b"]);
}

fn opencode_terminal(cwd: &str, created_ms: u64) -> serde_json::Value {
    json!({
        "address": "t1", "argv": ["opencode"], "cwd": cwd, "created_ms": created_ms,
        "state": "live", "status": {"state": "idle", "app": "opencode"},
        "status_ms": created_ms + 1000,
        "foreground": {"pid": 9, "name": "opencode", "argv": ["opencode"], "cwd": cwd}
    })
}

/// An OpenCode database under `home` with the columns pocketd reads.
fn opencode_db(home: &Path) -> rusqlite::Connection {
    let dir = home.join(".local/share/opencode");
    std::fs::create_dir_all(&dir).unwrap();
    let c = rusqlite::Connection::open(dir.join("opencode.db")).unwrap();
    c.execute_batch(
        "create table session (id text primary key, parent_id text, directory text, \
           title text, time_created integer, time_updated integer, time_archived integer);
         create table message (id text primary key, session_id text, time_created integer, \
           time_updated integer, data text);
         create table part (id text primary key, message_id text, session_id text, \
           time_created integer, time_updated integer, data text);",
    )
    .unwrap();
    c
}

/// A session begun at `at` in `cwd`: the person's `ask`, then the agent's `answer`.
fn opencode_turn(c: &rusqlite::Connection, sid: &str, cwd: &str, at: i64, ask: &str, answer: &str) {
    let exec = |sql: &str, p: &[&dyn rusqlite::ToSql]| c.execute(sql, p).unwrap();
    exec(
        "insert into session values (?1, null, ?2, 't', ?3, ?3, null)",
        &[&sid, &cwd, &at],
    );
    for (i, (role, text)) in [("user", ask), ("assistant", answer)].iter().enumerate() {
        let t = at + i as i64 + 1;
        let mid = format!("{sid}-m{i}");
        let data = json!({"role": role, "modelID": "qwen3-coder"}).to_string();
        exec(
            "insert into message values (?1, ?2, ?3, ?3, ?4)",
            &[&mid, &sid, &t, &data],
        );
        let part = json!({"type": "text", "text": text}).to_string();
        exec(
            "insert into part values (?1, ?2, ?3, ?4, ?4, ?5)",
            &[&format!("{mid}-p"), &mid, &sid, &t, &part],
        );
    }
}

#[test]
fn an_opencode_chat_reads_its_session_and_follows_a_new_one() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/oc";
    let c = opencode_db(dir.path());
    opencode_turn(
        &c,
        "ses_old",
        cwd,
        T1 as i64 - 3_600_000,
        "before",
        "earlier",
    );
    opencode_turn(&c, "ses_a", cwd, T1 as i64 + 5_000, "hi", "hello");
    let hc = FakeHc::start(dir.path(), vec![opencode_terminal(cwd, T1)]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert_eq!(texts(&sub["result"]["events"]), ["hi", "hello"], "{sub}");
    assert_eq!(sub["result"]["model"], "qwen3-coder", "{sub}");

    // The session goes on: what it gains reaches the open chat.
    let mid = "ses_a-m1";
    c.execute(
        "insert into part values ('more', ?1, 'ses_a', ?2, ?2, ?3)",
        rusqlite::params![
            mid,
            T1 as i64 + 9_000,
            json!({"type": "text", "text": "and more"}).to_string()
        ],
    )
    .unwrap();
    let pushed = phone.notification("chat.events");
    assert_eq!(texts(&pushed["params"]["events"]), ["and more"]);

    // `/new`: a session begun later in the folder.
    opencode_turn(&c, "ses_b", cwd, T1 as i64 + 60_000, "again", "fresh");
    let pushed = phone.notification("chat.events");
    assert!(pushed["params"]["cursor"]["file"]
        .as_str()
        .unwrap()
        .ends_with("ses_b.jsonl"));
    assert_eq!(texts(&pushed["params"]["events"]), ["again", "fresh"]);
}

#[test]
fn a_new_agent_in_the_terminal_never_shows_the_last_ones_chat() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/again";
    let proc_root = dir.path().join("proc");
    // Seconds after boot (T1 - 1 h): the first codex at T1 + 30 s, the next at T1 + 10 min.
    fake_proc(&proc_root, &[(11, 3600 + 30), (12, 3600 + 600)]);
    let first = rollout(
        dir.path(),
        "rollout-first.jsonl",
        cwd,
        "2026-12-09T11:34:00.000Z",
    );
    // Last written by the first codex, before the next one started.
    std::fs::File::options()
        .write(true)
        .open(&first)
        .unwrap()
        .set_modified(std::time::UNIX_EPOCH + std::time::Duration::from_millis(T1 + 60_000))
        .unwrap();
    let hc = FakeHc::start(
        dir.path(),
        vec![with_pid(codex_terminal("t1", cwd, T1), 11)],
    );
    let root = proc_root.to_string_lossy().into_owned();
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert!(
        sub["result"]["cursor"]["file"]
            .as_str()
            .unwrap()
            .ends_with("rollout-first.jsonl"),
        "{sub}"
    );

    // It quits and another codex starts in the same terminal, with no log yet.
    hc.set_terminals(vec![with_pid(codex_terminal("t1", cwd, T1), 12)]);
    let emptied = phone.notification("chat.events");
    assert_eq!(emptied["params"]["events"], json!([]), "{emptied}");
    assert_eq!(emptied["params"]["cursor"]["file"], "", "{emptied}");
    let again = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert_eq!(again["result"]["waiting"], true, "{again}");
    assert_eq!(again["result"]["events"], json!([]));

    // Its first message makes its own log, which the open chat then shows.
    let own = rollout(
        dir.path(),
        "rollout-second.jsonl",
        cwd,
        "2026-12-09T11:43:30.000Z",
    );
    append(&own, &codex_user("second"));
    let pushed = phone.notification("chat.events");
    assert!(
        pushed["params"]["cursor"]["file"]
            .as_str()
            .unwrap()
            .ends_with("rollout-second.jsonl"),
        "{pushed}"
    );
}

fn written_at(path: &Path, ms: u64) {
    std::fs::File::options()
        .write(true)
        .open(path)
        .unwrap()
        .set_modified(std::time::UNIX_EPOCH + std::time::Duration::from_millis(ms))
        .unwrap();
}

fn with_args(mut t: serde_json::Value, args: &[&str]) -> serde_json::Value {
    let mut argv = vec!["/usr/bin/zsh", "-lic", "exec \"$0\"", "codex"];
    argv.extend_from_slice(args);
    t["argv"] = json!(argv);
    t
}

#[test]
fn a_resumed_session_shows_its_history_before_its_first_message() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/resumed";
    let proc_root = dir.path().join("proc");
    fake_proc(&proc_root, &[(12, 3600 + 600)]);
    let old = rollout(
        dir.path(),
        "rollout-old.jsonl",
        cwd,
        "2026-12-09T09:00:00.000Z",
    );
    written_at(&old, T1 - 3_600_000);
    let hc = FakeHc::start(
        dir.path(),
        vec![with_args(
            with_pid(codex_terminal("t1", cwd, T1), 12),
            &["resume", "--last"],
        )],
    );
    let root = proc_root.to_string_lossy().into_owned();
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert!(
        sub["result"]["cursor"]["file"]
            .as_str()
            .unwrap()
            .ends_with("rollout-old.jsonl"),
        "{sub}"
    );
}

#[test]
fn codex_resume_with_an_id_finds_that_session_beside_a_neighbour() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/byid";
    let id = "01a26f3c-3786-74a1-8bf1-7c4e9f8bf17e";
    rollout(
        dir.path(),
        &format!("rollout-2026-12-09T09-00-00-{id}.jsonl"),
        cwd,
        "2026-12-09T09:00:00.000Z",
    );
    rollout(
        dir.path(),
        "rollout-2026-12-09T10-00-00-01a26f3c-0000-0000-0000-000000000000.jsonl",
        cwd,
        "2026-12-09T10:00:00.000Z",
    );
    let hc = FakeHc::start(
        dir.path(),
        vec![
            codex_terminal("t1", cwd, T1),
            with_args(codex_terminal("t2", cwd, T2), &["resume", id]),
        ],
    );
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t2"}));
    assert!(
        sub["result"]["cursor"]["file"]
            .as_str()
            .unwrap()
            .ends_with(&format!("{id}.jsonl")),
        "{sub}"
    );
}

/// A chat opened and closed while its agent had no log: the log that then appears is
/// sent to no one (only open chats look for theirs).
#[test]
fn a_chat_closed_before_its_log_appears_gets_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/closed";
    let other = "/w/other";
    let open = claude_log(dir.path(), other, &[&user_line("u1", "hello other")]);
    let hc = FakeHc::start(
        dir.path(),
        vec![
            codex_terminal("t1", cwd, T1),
            claude_terminal("t2", other, "idle"),
        ],
    );
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let closed = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert_eq!(closed["result"]["waiting"], true, "{closed}");
    let closed_sub = closed["result"]["sub"].clone();
    let r = phone.call("chat.unsubscribe", json!({"sub": closed_sub}));
    assert_eq!(r["result"], json!({}), "{r}");
    // Another chat stays open, so pocketd keeps polling.
    let kept = phone.call("chat.subscribe", json!({"terminal": "t2"}));
    assert_eq!(texts(&kept["result"]["events"]), ["hello other"], "{kept}");

    // t1's log appears, then the open chat gains a line: the poll that sends that line
    // has also looked for waiting logs.
    let late = rollout(
        dir.path(),
        "rollout-late.jsonl",
        cwd,
        "2026-12-09T11:34:00.000Z",
    );
    append(&late, &codex_user("late"));
    append(&open, &user_line("u2", "after"));
    let pushed = phone.notification("chat.events");
    assert_eq!(pushed["params"]["sub"], kept["result"]["sub"], "{pushed}");
    assert_eq!(texts(&pushed["params"]["events"]), ["after"], "{pushed}");
    let stray: Vec<&serde_json::Value> = phone
        .backlog
        .iter()
        .filter(|v| v["method"] == "chat.events" && v["params"]["sub"] == closed_sub)
        .collect();
    assert!(stray.is_empty(), "{stray:?}");
}

/// The terminal's previous agent began its log after the terminal was made. The agent
/// running now has no start time in /proc: nothing ties that log to it, so its chat waits.
#[test]
fn an_agent_without_a_start_time_never_shows_the_last_agents_log() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/nostart";
    let proc_root = dir.path().join("proc");
    // /proc has its boot time but no entry for pid 12.
    fake_proc(&proc_root, &[]);
    let previous = rollout(
        dir.path(),
        "rollout-previous.jsonl",
        cwd,
        "2026-12-09T11:34:00.000Z",
    );
    append(&previous, &codex_user("from the previous agent"));
    written_at(&previous, T1 + 60_000);
    let hc = FakeHc::start(
        dir.path(),
        vec![with_pid(codex_terminal("t1", cwd, T1), 12)],
    );
    let root = proc_root.to_string_lossy().into_owned();
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert_eq!(sub["result"]["waiting"], true, "{sub}");
    assert_eq!(sub["result"]["events"], json!([]), "{sub}");
}

/// Without a start time, a log that names the process still binds: Claude Code's
/// session file for its pid.
#[test]
fn a_claude_without_a_start_time_still_gets_the_log_its_session_names() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/nostart-claude";
    let proc_root = dir.path().join("proc");
    fake_proc(&proc_root, &[]);
    log(
        dir.path(),
        cwd,
        OLD,
        &[&user_line("u1", "the previous agent's")],
    );
    log(dir.path(), cwd, NEW, &[&user_line("u2", "its own")]);
    running(dir.path(), cwd, NEW);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "idle")]);
    let root = proc_root.to_string_lossy().into_owned();
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert_eq!(texts(&sub["result"]["events"]), ["its own"], "{sub}");
}

/// The run id of the agent at `terminal` in an `agents.subscribe` snapshot.
fn run_in(snapshot: &serde_json::Value, terminal: &str) -> serde_json::Value {
    snapshot["result"]["agents"]
        .as_array()
        .unwrap()
        .iter()
        .find(|a| a["terminal"] == terminal)
        .unwrap_or_else(|| panic!("no {terminal} in {snapshot}"))["run_id"]
        .clone()
}

#[test]
fn another_agent_at_the_address_is_another_run() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/runs";
    let proc_root = dir.path().join("proc");
    // Seconds after boot (T1 - 1 h): the first codex at T1 + 30 s, the next at T1 + 10 min.
    fake_proc(&proc_root, &[(11, 3600 + 30), (12, 3600 + 600)]);
    let hc = FakeHc::start(
        dir.path(),
        vec![with_pid(codex_terminal("t1", cwd, T1), 11)],
    );
    let root = proc_root.to_string_lossy().into_owned();
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    phone.hello();
    let snapshot = phone.call("agents.subscribe", json!({}));
    assert_eq!(run_in(&snapshot, "t1"), "p11-1796816030000", "{snapshot}");

    hc.set_terminals(vec![with_pid(codex_terminal("t1", cwd, T1), 12)]);
    let changed = phone.notification("agents.changed");
    assert_eq!(
        changed["params"]["upsert"][0]["run_id"], "p12-1796816600000",
        "{changed}"
    );
}

#[test]
fn the_same_process_is_the_same_run_on_every_connection() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/same";
    let proc_root = dir.path().join("proc");
    fake_proc(&proc_root, &[(11, 3600 + 30)]);
    let hc = FakeHc::start(
        dir.path(),
        vec![with_pid(codex_terminal("t1", cwd, T1), 11)],
    );
    let root = proc_root.to_string_lossy().into_owned();
    let mut first = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    first.hello();
    let a = first.call("agents.subscribe", json!({}));
    let mut second = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    second.hello();
    let b = second.call("agents.subscribe", json!({}));
    assert_eq!(run_in(&a, "t1"), "p11-1796816030000", "{a}");
    assert_eq!(run_in(&a, "t1"), run_in(&b, "t1"));
}

fn shell_terminal(pid: i32, name: &str) -> serde_json::Value {
    json!({
        "address": "t1", "argv": ["/usr/bin/zsh"], "cwd": "/w/sh", "created_ms": T1,
        "state": "live",
        "foreground": {"pid": pid, "name": name, "argv": [name], "cwd": "/w/sh"}
    })
}

#[test]
fn a_shell_is_the_same_run_whatever_it_runs() {
    let dir = tempfile::tempdir().unwrap();
    let proc_root = dir.path().join("proc");
    fake_proc(&proc_root, &[(11, 3600 + 30), (12, 3600 + 600)]);
    let hc = FakeHc::start(dir.path(), vec![shell_terminal(11, "zsh")]);
    let root = proc_root.to_string_lossy().into_owned();
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    phone.hello();
    let snapshot = phone.call("agents.subscribe", json!({}));
    assert_eq!(run_in(&snapshot, "t1"), "t1796816000000", "{snapshot}");

    // It runs a command: the foreground is another process, the shell the same run.
    hc.set_terminals(vec![shell_terminal(12, "sleep")]);
    let changed = phone.notification("agents.changed");
    assert_eq!(
        changed["params"]["upsert"][0]["phase"], "working",
        "{changed}"
    );
    assert_eq!(
        changed["params"]["upsert"][0]["run_id"], "t1796816000000",
        "{changed}"
    );
}

#[test]
fn a_resumed_agent_is_a_new_run_with_the_same_log() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/resume-run";
    let proc_root = dir.path().join("proc");
    fake_proc(&proc_root, &[(11, 3600 + 30), (12, 3600 + 600)]);
    let old = rollout(
        dir.path(),
        "rollout-old.jsonl",
        cwd,
        "2026-12-09T11:34:00.000Z",
    );
    written_at(&old, T1 + 60_000);
    let hc = FakeHc::start(
        dir.path(),
        vec![with_pid(codex_terminal("t1", cwd, T1), 11)],
    );
    let root = proc_root.to_string_lossy().into_owned();
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    phone.hello();
    let snapshot = phone.call("agents.subscribe", json!({}));
    assert_eq!(run_in(&snapshot, "t1"), "p11-1796816030000", "{snapshot}");
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert!(
        sub["result"]["cursor"]["file"]
            .as_str()
            .unwrap()
            .ends_with("rollout-old.jsonl"),
        "{sub}"
    );

    // It quits and `codex resume --last` starts in the same terminal.
    hc.set_terminals(vec![with_args(
        with_pid(codex_terminal("t1", cwd, T1), 12),
        &["resume", "--last"],
    )]);
    let changed = phone.notification("agents.changed");
    assert_eq!(
        changed["params"]["upsert"][0]["run_id"], "p12-1796816600000",
        "{changed}"
    );
    let again = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert!(
        again["result"]["cursor"]["file"]
            .as_str()
            .unwrap()
            .ends_with("rollout-old.jsonl"),
        "{again}"
    );
}
