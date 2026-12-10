//! When an agent last did something: its log's last write, so a "working" agent that has
//! been quiet for hours reads as such.

mod common;

use common::*;
use serde_json::json;
use std::path::{Path, PathBuf};
use std::time::{Duration, UNIX_EPOCH};

const ID: &str = "4c56f479-a3c6-4838-bcea-1ba7e1622ebd";
const CWD: &str = "/w/act";

/// A working Claude agent (pid 1) and its session log.
fn agent(dir: &Path) -> (FakeHc, PathBuf) {
    let sessions = dir.join(".claude/sessions");
    std::fs::create_dir_all(&sessions).unwrap();
    std::fs::write(
        sessions.join("1.json"),
        json!({"pid": 1, "sessionId": ID, "cwd": CWD}).to_string(),
    )
    .unwrap();
    let logs = dir.join(".claude/projects/-w-act");
    std::fs::create_dir_all(&logs).unwrap();
    let log = logs.join(format!("{ID}.jsonl"));
    std::fs::write(&log, format!("{}\n", user_line("u0", "go"))).unwrap();
    let hc = FakeHc::start(dir, vec![claude_terminal("t1", CWD, "working")]);
    (hc, log)
}

fn touch(log: &Path, ms: u64) {
    let f = std::fs::File::options().write(true).open(log).unwrap();
    f.set_modified(UNIX_EPOCH + Duration::from_millis(ms))
        .unwrap();
}

#[test]
fn an_agent_says_when_its_log_last_moved() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, log) = agent(dir.path());
    touch(&log, 1_796_816_200_000);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(
        r["result"]["agents"][0]["active_ms"], 1_796_816_200_000u64,
        "{r}"
    );
}

#[test]
fn a_log_that_moves_is_pushed_while_the_phone_looks() {
    let dir = tempfile::tempdir().unwrap();
    let (hc, log) = agent(dir.path());
    touch(&log, 1_796_816_200_000);
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_ACTIVITY_MS", "50")]);
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    touch(&log, 1_796_816_300_000);
    let n = phone.notification("agents.changed");
    assert_eq!(
        n["params"]["upsert"][0]["active_ms"], 1_796_816_300_000u64,
        "{n}"
    );
}
