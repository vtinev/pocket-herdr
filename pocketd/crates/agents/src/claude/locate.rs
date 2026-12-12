use crate::proc::Proc;
use crate::{parse_iso_ms, Locator};
use hc::types::Terminal;
use std::collections::HashSet;
use std::fs::File;
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};

/// Claude Code's project directory name for a working directory: every character that
/// is not an ASCII letter or digit becomes `-`.
pub fn slug(cwd: &str) -> String {
    cwd.chars()
        .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
        .collect()
}

pub struct ClaudeLocator;

impl Locator for ClaudeLocator {
    fn locate(&self, t: &Terminal, taken: &HashSet<PathBuf>, home: &Path) -> Option<PathBuf> {
        locate(t, taken, home, true)
    }

    fn locate_started(
        &self,
        t: &Terminal,
        taken: &HashSet<PathBuf>,
        home: &Path,
    ) -> Option<PathBuf> {
        locate(t, taken, home, false)
    }
}

fn locate(t: &Terminal, taken: &HashSet<PathBuf>, home: &Path, guess: bool) -> Option<PathBuf> {
    locate_with(t, taken, home, &Proc::system(), guess)
}

fn locate_with(
    t: &Terminal,
    taken: &HashSet<PathBuf>,
    home: &Path,
    proc: &Proc,
    guess: bool,
) -> Option<PathBuf> {
    {
        // The agent's own working directory, which can differ from where the terminal started.
        let cwd = t
            .foreground
            .as_ref()
            .map(|f| f.cwd.as_str())
            .filter(|c| !c.is_empty())
            .unwrap_or(&t.cwd);
        // Claude Code names each running process's session: the log is that session's,
        // or none yet. Never a guess, which would show another agent's history.
        let mut taken = taken.clone();
        let mut guess = guess;
        if let Some(fg) = t.foreground.as_ref() {
            if home.join(".claude").join("sessions").is_dir() {
                if agent_session(home, proc, fg.pid).is_some() {
                    return session_log_with(home, proc, fg.pid, cwd)
                        .filter(|p| !taken.contains(p));
                }
                // No session file of its own (a wrapper process, say): only a log that
                // began after the terminal and that no live session names.
                taken.extend(live_session_logs(home, proc));
                guess = false;
            }
        }
        let taken = &taken;
        let dir = home.join(".claude").join("projects").join(slug(cwd));
        let mut candidates = Vec::new();
        for entry in std::fs::read_dir(dir).ok()?.flatten() {
            let path = entry.path();
            if path.extension().is_some_and(|e| e == "jsonl") && !taken.contains(&path) {
                let modified = entry.metadata().and_then(|m| m.modified()).ok();
                candidates.push((first_timestamp(&path), modified, path));
            }
        }
        // The log that started at or just after the terminal did.
        let started_after = candidates
            .iter()
            .filter(|(ts, _, _)| ts.is_some_and(|ts| ts + GRACE_MS >= t.created_ms))
            .min_by_key(|(ts, _, _)| *ts);
        if let Some((_, _, path)) = started_after {
            return Some(path.clone());
        }
        if !guess {
            return None;
        }
        candidates
            .into_iter()
            .max_by_key(|(_, modified, _)| *modified)
            .map(|(_, _, path)| path)
    }
}

/// The log of the session Claude Code runs as `pid` (its `~/.claude/sessions/<pid>.json`),
/// if that file names a valid session id for `cwd` and the log exists.
pub fn session_log(home: &Path, pid: i32, cwd: &str) -> Option<PathBuf> {
    session_log_with(home, &Proc::system(), pid, cwd)
}

/// Where the session Claude Code runs as `pid` writes its log, whether or not it has
/// written anything yet (a new session's log appears with its first message).
pub fn session_log_path(home: &Path, pid: i32, cwd: &str) -> Option<PathBuf> {
    let (id, file_cwd) = agent_session(home, &Proc::system(), pid)?;
    (file_cwd == cwd).then(|| log_path(home, &file_cwd, &id))
}

fn session_log_with(home: &Path, proc: &Proc, pid: i32, cwd: &str) -> Option<PathBuf> {
    let (id, file_cwd) = agent_session(home, proc, pid)?;
    if file_cwd != cwd {
        return None;
    }
    let log = log_path(home, &file_cwd, &id);
    log.is_file().then_some(log)
}

fn log_path(home: &Path, cwd: &str, id: &str) -> PathBuf {
    home.join(".claude")
        .join("projects")
        .join(slug(cwd))
        .join(format!("{id}.jsonl"))
}

/// The live session of the Claude Code that `pid` is or runs: a terminal's foreground can
/// be a wrapper (`sh -lc 'cd … && claude --resume …'`, as hc resumes kept terminals) whose
/// child is Claude. Looks a few levels down, never further.
fn agent_session(home: &Path, proc: &Proc, pid: i32) -> Option<(String, String)> {
    let mut level = vec![pid];
    for _ in 0..4 {
        let mut next = Vec::new();
        for p in level {
            if let Some(s) = live_session(home, proc, p) {
                return Some(s);
            }
            next.extend(proc.children(p));
        }
        if next.is_empty() {
            break;
        }
        level = next;
    }
    None
}

/// The session id and cwd in `~/.claude/sessions/<pid>.json`, if the file is the live
/// process's: Claude Code leaves files of dead processes behind, and pids are reused, so
/// its `procStart` must match the process's start (when `/proc` can tell).
fn live_session(home: &Path, proc: &Proc, pid: i32) -> Option<(String, String)> {
    let file = home
        .join(".claude")
        .join("sessions")
        .join(format!("{pid}.json"));
    let v: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(file).ok()?).ok()?;
    if let (Some(recorded), Some(now)) = (v["procStart"].as_str(), proc.start_ticks(pid)) {
        if recorded != now.to_string() {
            return None;
        }
    }
    let id = v["sessionId"].as_str()?;
    if id.is_empty() || id.len() > 64 || !id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
    {
        return None;
    }
    Some((id.to_string(), v["cwd"].as_str()?.to_string()))
}

/// The logs of every Claude process alive now (its session file proven by `procStart`).
fn live_session_logs(home: &Path, proc: &Proc) -> HashSet<PathBuf> {
    let dir = home.join(".claude").join("sessions");
    let mut logs = HashSet::new();
    for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        let Some(pid) = name
            .strip_suffix(".json")
            .and_then(|p| p.parse::<i32>().ok())
        else {
            continue;
        };
        // Only a provably live process counts: a pid nobody runs any more claims nothing.
        if proc.start_ticks(pid).is_none() {
            continue;
        }
        if let Some((id, cwd)) = live_session(home, proc, pid) {
            logs.insert(log_path(home, &cwd, &id));
        }
    }
    logs
}

/// The log of the subagent a `Task`/`Agent` tool call started: the session's
/// `<session>/subagents/agent-<id>.meta.json` whose `toolUseId` matches names its
/// `agent-<id>.jsonl`. An id that could leave the directory finds nothing.
pub fn subagent_log(main_log: &Path, tool_use_id: &str) -> Option<PathBuf> {
    if tool_use_id.is_empty()
        || !tool_use_id
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
    {
        return None;
    }
    let dir = main_log.with_extension("").join("subagents");
    for entry in std::fs::read_dir(&dir).ok()?.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        let Some(stem) = name.strip_suffix(".meta.json") else {
            continue;
        };
        let Ok(text) = std::fs::read_to_string(entry.path()) else {
            continue;
        };
        let Ok(meta) = serde_json::from_str::<serde_json::Value>(&text) else {
            continue;
        };
        if meta["toolUseId"].as_str() == Some(tool_use_id) {
            let log = dir.join(format!("{stem}.jsonl"));
            return log.is_file().then_some(log);
        }
    }
    None
}

/// A log may start a moment before hc records the terminal.
const GRACE_MS: u64 = 2000;

fn first_timestamp(path: &Path) -> Option<u64> {
    let first = BufReader::new(File::open(path).ok()?)
        .lines()
        .next()?
        .ok()?;
    let v: serde_json::Value = serde_json::from_str(&first).ok()?;
    parse_iso_ms(v.get("timestamp")?.as_str()?)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::fs;

    fn terminal(cwd: &str, created_ms: u64) -> Terminal {
        serde_json::from_value(
            json!({"address": "t1", "cwd": cwd, "created_ms": created_ms, "state": "live"}),
        )
        .unwrap()
    }

    fn session(home: &Path, cwd: &str, name: &str, first_ts: &str) -> PathBuf {
        let dir = home.join(".claude/projects").join(slug(cwd));
        fs::create_dir_all(&dir).unwrap();
        let p = dir.join(name);
        fs::write(
            &p,
            format!("{{\"type\":\"user\",\"timestamp\":\"{first_ts}\"}}\n"),
        )
        .unwrap();
        p
    }

    #[test]
    fn slug_replaces_non_alphanumerics() {
        assert_eq!(slug("/home/u/my.proj"), "-home-u-my-proj");
        assert_eq!(slug("/tmp/a_b c"), "-tmp-a-b-c");
    }

    #[test]
    fn two_terminals_same_cwd_get_distinct_logs() {
        let home = tempfile::tempdir().unwrap();
        let t0: u64 = 1_796_816_000_000; // 2026-12-09T11:33:20Z
        let a = session(home.path(), "/w/app", "a.jsonl", "2026-12-09T11:33:25.000Z");
        let b = session(home.path(), "/w/app", "b.jsonl", "2026-12-09T11:38:25.000Z");
        let first = terminal("/w/app", t0);
        let second = terminal("/w/app", t0 + 300_000);
        let mut taken = HashSet::new();
        let got1 = ClaudeLocator.locate(&first, &taken, home.path()).unwrap();
        assert_eq!(got1, a);
        taken.insert(got1);
        let got2 = ClaudeLocator.locate(&second, &taken, home.path()).unwrap();
        assert_eq!(got2, b);
    }

    #[test]
    fn falls_back_to_newest_untaken_log() {
        let home = tempfile::tempdir().unwrap();
        let old = session(
            home.path(),
            "/w/app",
            "old.jsonl",
            "2026-12-09T09:00:00.000Z",
        );
        // The terminal was created after every log started (an agent resumed an old session).
        let t = terminal("/w/app", 1_796_816_000_000);
        assert_eq!(
            ClaudeLocator.locate(&t, &HashSet::new(), home.path()),
            Some(old)
        );
    }

    #[test]
    fn subagent_log_is_found_by_its_tool_use_id() {
        let home = tempfile::tempdir().unwrap();
        let main = session(
            home.path(),
            "/w/app",
            "s1.jsonl",
            "2026-12-09T09:00:00.000Z",
        );
        let dir = main.with_extension("").join("subagents");
        fs::create_dir_all(&dir).unwrap();
        for (id, tool) in [("a1", "toolu_1"), ("b2", "toolu_2")] {
            fs::write(dir.join(format!("agent-{id}.jsonl")), "{}\n").unwrap();
            fs::write(
                dir.join(format!("agent-{id}.meta.json")),
                json!({"toolUseId": tool, "description": "d"}).to_string(),
            )
            .unwrap();
        }
        assert_eq!(
            subagent_log(&main, "toolu_2"),
            Some(dir.join("agent-b2.jsonl"))
        );
        assert_eq!(subagent_log(&main, "toolu_9"), None);
        assert_eq!(subagent_log(&main, "../x"), None);
        assert_eq!(subagent_log(&main, "a/b"), None);
        assert_eq!(subagent_log(&main, ".."), None);
    }

    fn running(cwd: &str, created_ms: u64, pid: i32) -> Terminal {
        serde_json::from_value(json!({
            "address": "t1", "cwd": cwd, "created_ms": created_ms, "state": "live",
            "foreground": {"pid": pid, "name": "claude", "argv": ["claude"], "cwd": cwd}
        }))
        .unwrap()
    }

    fn session_file(home: &Path, pid: i32, id: &str, cwd: &str) {
        let dir = home.join(".claude/sessions");
        fs::create_dir_all(&dir).unwrap();
        fs::write(
            dir.join(format!("{pid}.json")),
            json!({"pid": pid, "sessionId": id, "cwd": cwd}).to_string(),
        )
        .unwrap();
    }

    const OLD: &str = "c01999d3-9bc4-4dd3-94e0-da302c572e78";
    const NEW: &str = "b9975380-d861-4cea-ad28-fb36b4e90e5c";

    #[test]
    fn session_log_by_pid() {
        let home = tempfile::tempdir().unwrap();
        session(
            home.path(),
            "/w",
            &format!("{OLD}.jsonl"),
            "2026-12-09T22:42:20.000Z",
        );
        let new = session(
            home.path(),
            "/w",
            &format!("{NEW}.jsonl"),
            "2026-12-09T22:50:48.000Z",
        );
        session_file(home.path(), 130717, NEW, "/w");
        assert_eq!(session_log(home.path(), 130717, "/w"), Some(new));
    }

    #[test]
    fn session_log_wrong_cwd_is_none() {
        let home = tempfile::tempdir().unwrap();
        session(
            home.path(),
            "/w",
            &format!("{NEW}.jsonl"),
            "2026-12-09T22:50:48.000Z",
        );
        session_file(home.path(), 130717, NEW, "/w");
        assert_eq!(session_log(home.path(), 130717, "/other"), None);
    }

    #[test]
    fn session_log_bad_id_is_none() {
        let home = tempfile::tempdir().unwrap();
        session(home.path(), "/w", "x.jsonl", "2026-12-09T22:50:48.000Z");
        session_file(home.path(), 7, "../x", "/w");
        assert_eq!(session_log(home.path(), 7, "/w"), None);
    }

    #[test]
    fn locate_prefers_pid_over_first_started() {
        let home = tempfile::tempdir().unwrap();
        session(
            home.path(),
            "/w",
            &format!("{OLD}.jsonl"),
            "2026-12-09T22:42:20.000Z",
        );
        let new = session(
            home.path(),
            "/w",
            &format!("{NEW}.jsonl"),
            "2026-12-09T22:50:48.000Z",
        );
        session_file(home.path(), 130717, NEW, "/w");
        // Created before both logs started: the first-started rule picks OLD.
        let t = running("/w", 1_796_855_000_000, 130717);
        assert_eq!(
            ClaudeLocator.locate(&t, &HashSet::new(), home.path()),
            Some(new)
        );
    }

    #[test]
    fn locate_waits_when_session_log_missing() {
        let home = tempfile::tempdir().unwrap();
        session(
            home.path(),
            "/w",
            &format!("{OLD}.jsonl"),
            "2026-12-09T22:52:00.000Z",
        );
        session_file(home.path(), 130717, NEW, "/w");
        let t = running("/w", 1_796_856_472_726, 130717);
        assert_eq!(ClaudeLocator.locate(&t, &HashSet::new(), home.path()), None);
        assert_eq!(
            ClaudeLocator.locate_started(&t, &HashSet::new(), home.path()),
            None
        );
    }

    #[test]
    fn new_agent_never_gets_neighbours_log() {
        let home = tempfile::tempdir().unwrap();
        let proc_root = home.path().join("proc");
        // The neighbour's log, still being written after the new terminal started.
        session(
            home.path(),
            "/w",
            &format!("{OLD}.jsonl"),
            "2026-12-09T22:52:00.000Z",
        );
        session_file_started(home.path(), 129584, OLD, "/w", "700");
        fake_proc(&proc_root, 129584, 700);
        // Pid 200's own session file is not written yet.
        let t = running("/w", 1_796_856_472_726, 200);
        let p = Proc::at(&proc_root);
        assert_eq!(
            locate_with(&t, &HashSet::new(), home.path(), &p, true),
            None
        );
        assert_eq!(
            locate_with(&t, &HashSet::new(), home.path(), &p, false),
            None
        );
    }

    /// A fake `/proc` where `pid` started `ticks` clock ticks after boot.
    fn fake_proc(root: &Path, pid: i32, ticks: u64) {
        fs::create_dir_all(root.join(pid.to_string())).unwrap();
        fs::write(root.join("stat"), "cpu 0 0\nbtime 1796000000\n").unwrap();
        let mut rest = vec!["0".to_string(); 30];
        rest[0] = "S".into();
        rest[19] = ticks.to_string();
        fs::write(
            root.join(pid.to_string()).join("stat"),
            format!("{pid} (claude x) {}", rest.join(" ")),
        )
        .unwrap();
    }

    fn session_file_started(home: &Path, pid: i32, id: &str, cwd: &str, proc_start: &str) {
        let dir = home.join(".claude/sessions");
        fs::create_dir_all(&dir).unwrap();
        fs::write(
            dir.join(format!("{pid}.json")),
            json!({"pid": pid, "sessionId": id, "cwd": cwd, "procStart": proc_start}).to_string(),
        )
        .unwrap();
    }

    #[test]
    fn session_log_ignores_a_reused_pid() {
        let home = tempfile::tempdir().unwrap();
        let proc_root = home.path().join("proc");
        let old = session(
            home.path(),
            "/w",
            &format!("{OLD}.jsonl"),
            "2026-12-09T22:42:20.000Z",
        );
        // A dead claude's file; pid 482 now belongs to a process started later.
        session_file_started(home.path(), 482, OLD, "/w", "111");
        fake_proc(&proc_root, 482, 222);
        let p = Proc::at(&proc_root);
        assert_eq!(session_log_with(home.path(), &p, 482, "/w"), None);
        fake_proc(&proc_root, 482, 111);
        assert_eq!(session_log_with(home.path(), &p, 482, "/w"), Some(old));
    }

    #[test]
    fn missing_pid_file_falls_back_strictly_without_live_sessions_logs() {
        let home = tempfile::tempdir().unwrap();
        let proc_root = home.path().join("proc");
        // Both began after the terminal; the first is a live neighbour's (pid 400).
        session(
            home.path(),
            "/w",
            &format!("{OLD}.jsonl"),
            "2026-12-09T22:50:00.000Z",
        );
        let mine = session(
            home.path(),
            "/w",
            &format!("{NEW}.jsonl"),
            "2026-12-09T22:51:00.000Z",
        );
        session_file_started(home.path(), 400, OLD, "/w", "500");
        fake_proc(&proc_root, 400, 500);
        // pid 300 (a wrapper, say) wrote no session file.
        let t = running("/w", 1_796_856_000_000, 300);
        let p = Proc::at(&proc_root);
        assert_eq!(
            locate_with(&t, &HashSet::new(), home.path(), &p, true),
            Some(mine)
        );
        // Nothing that began after the terminal: wait, never guess.
        let late = running("/w", 1_796_857_000_000, 300);
        assert_eq!(
            locate_with(&late, &HashSet::new(), home.path(), &p, true),
            None
        );
    }

    #[test]
    fn resumed_claude_under_a_wrapper_shell_shows_its_own_log() {
        let home = tempfile::tempdir().unwrap();
        let proc_root = home.path().join("proc");
        // hc resumes a kept terminal as `sh -lc 'cd … && claude --resume …'`: the
        // foreground is sh (4594), Claude is its child (4598), the log began long before.
        let mine = session(
            home.path(),
            "/w",
            &format!("{OLD}.jsonl"),
            "2026-12-01T09:00:00.000Z",
        );
        session_file_started(home.path(), 4598, OLD, "/w", "70432");
        fake_proc(&proc_root, 4594, 70430);
        fake_proc(&proc_root, 4598, 70432);
        let task = proc_root.join("4594/task/4594");
        fs::create_dir_all(&task).unwrap();
        fs::write(task.join("children"), "4598 ").unwrap();
        let t = running("/w", 1_797_062_049_987, 4594);
        let p = Proc::at(&proc_root);
        assert_eq!(
            locate_with(&t, &HashSet::new(), home.path(), &p, false),
            Some(mine.clone())
        );
        assert_eq!(session_log_with(home.path(), &p, 4594, "/w"), Some(mine));
    }

    #[test]
    fn no_logs_means_none() {
        let home = tempfile::tempdir().unwrap();
        assert_eq!(
            ClaudeLocator.locate(&terminal("/w/none", 1), &HashSet::new(), home.path()),
            None
        );
    }
}
