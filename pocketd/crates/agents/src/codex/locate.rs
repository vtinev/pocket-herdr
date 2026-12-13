use crate::{parse_iso_ms, Locator};
use hc::types::Terminal;
use std::collections::HashSet;
use std::fs::File;
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};

pub struct CodexLocator;

impl Locator for CodexLocator {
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
    // `codex resume <id>` names its session: that rollout, wherever and whenever it began.
    if let Some(id) = resume_id(t) {
        let suffix = format!("-{id}.jsonl");
        return recent_days(&home.join(".codex").join("sessions"))
            .into_iter()
            .flat_map(|day| std::fs::read_dir(day).into_iter().flatten().flatten())
            .map(|e| e.path())
            .find(|p| {
                p.file_name()
                    .is_some_and(|n| n.to_string_lossy().ends_with(&suffix))
            })
            .filter(|p| !taken.contains(p));
    }
    {
        let cwd = t
            .foreground
            .as_ref()
            .map(|f| f.cwd.as_str())
            .filter(|c| !c.is_empty())
            .unwrap_or(&t.cwd);
        let mut candidates = Vec::new();
        for day in recent_days(&home.join(".codex").join("sessions")) {
            for entry in std::fs::read_dir(day).ok()?.flatten() {
                let path = entry.path();
                let name = entry.file_name();
                let is_rollout = name.to_string_lossy().starts_with("rollout-")
                    && path.extension().is_some_and(|e| e == "jsonl");
                if !is_rollout || taken.contains(&path) {
                    continue;
                }
                if let Some((meta_cwd, started)) = session_meta(&path) {
                    if meta_cwd == cwd {
                        candidates.push((
                            started,
                            entry.metadata().and_then(|m| m.modified()).ok(),
                            path,
                        ));
                    }
                }
            }
        }
        let started_after = candidates
            .iter()
            .filter(|(ts, _, _)| *ts + GRACE_MS >= t.created_ms)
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

/// The session id in `codex resume <id>`, if the agent was started so.
fn resume_id(t: &Terminal) -> Option<String> {
    let words = crate::command_words(t);
    let at = words.iter().position(|w| *w == "resume")?;
    let id = words.get(at + 1)?.trim_matches(|c| c == '\'' || c == '"');
    (id.len() == 36 && id.chars().all(|c| c.is_ascii_hexdigit() || c == '-'))
        .then(|| id.to_ascii_lowercase())
}

/// The rollouts filed under today and yesterday: what a later look compares against to
/// tell a session begun since (Codex writes a rollout only with its first message).
pub fn rollouts(home: &Path) -> HashSet<PathBuf> {
    let root = home.join(".codex").join("sessions");
    recent_days(&root)
        .into_iter()
        .take(2)
        .flat_map(|day| std::fs::read_dir(day).into_iter().flatten().flatten())
        .map(|e| e.path())
        .filter(|p| {
            p.file_name()
                .is_some_and(|n| n.to_string_lossy().starts_with("rollout-"))
                && p.extension().is_some_and(|e| e == "jsonl")
        })
        .collect()
}

/// The rollouts begun in `cwd` since `known` was listed.
pub fn new_rollouts(home: &Path, cwd: &str, known: &HashSet<PathBuf>) -> Vec<PathBuf> {
    rollouts(home)
        .into_iter()
        .filter(|p| !known.contains(p))
        .filter(|p| session_meta(p).is_some_and(|(c, _)| c == cwd))
        .collect()
}

/// The newest rollout begun in `cwd` after the one at `current` (a `/new`), if it is no
/// other terminal's.
pub fn newest_rollout(
    home: &Path,
    cwd: &str,
    current: &Path,
    taken: &HashSet<PathBuf>,
) -> Option<PathBuf> {
    let (_, since) = session_meta(current)?;
    rollouts(home)
        .into_iter()
        .filter(|p| p != current && !taken.contains(p))
        .filter_map(|p| {
            let (c, started) = session_meta(&p)?;
            (c == cwd && started > since).then_some((started, p))
        })
        .max_by_key(|(started, _)| *started)
        .map(|(_, p)| p)
}

/// A rollout may start a moment before hc records the terminal.
const GRACE_MS: u64 = 2000;
/// A terminal's session is filed under a recent day; older days are not searched.
const DAYS_SEARCHED: usize = 7;

/// The newest `DAYS_SEARCHED` `YYYY/MM/DD` folders, newest first.
fn recent_days(root: &Path) -> Vec<PathBuf> {
    let subdirs = |dir: &Path| -> Vec<PathBuf> {
        let mut v: Vec<PathBuf> = std::fs::read_dir(dir)
            .into_iter()
            .flatten()
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.is_dir())
            .collect();
        v.sort();
        v.reverse();
        v
    };
    let mut days = Vec::new();
    for year in subdirs(root) {
        for month in subdirs(&year) {
            days.extend(subdirs(&month));
            if days.len() >= DAYS_SEARCHED {
                days.truncate(DAYS_SEARCHED);
                return days;
            }
        }
    }
    days
}

/// The working directory and start time (epoch ms) from a rollout's first record.
fn session_meta(path: &Path) -> Option<(String, u64)> {
    let first = BufReader::new(File::open(path).ok()?)
        .lines()
        .next()?
        .ok()?;
    let v: serde_json::Value = serde_json::from_str(&first).ok()?;
    let payload = &v["payload"];
    Some((
        payload["cwd"].as_str()?.to_string(),
        parse_iso_ms(payload["timestamp"].as_str()?)?,
    ))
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

    fn rollout(home: &Path, day: &str, name: &str, cwd: &str, ts: &str) -> PathBuf {
        let dir = home.join(".codex/sessions").join(day);
        fs::create_dir_all(&dir).unwrap();
        let p = dir.join(name);
        fs::write(&p, format!("{{\"type\":\"session_meta\",\"payload\":{{\"cwd\":\"{cwd}\",\"timestamp\":\"{ts}\"}}}}\n{{\"type\":\"event_msg\"}}\n")).unwrap();
        p
    }

    #[test]
    fn codex_matches_session_by_cwd_and_time() {
        let home = tempfile::tempdir().unwrap();
        let t0: u64 = 1_796_816_000_000; // 2026-12-09T11:33:20Z
        let _other_dir = rollout(
            home.path(),
            "2026/12/09",
            "rollout-a.jsonl",
            "/w/other",
            "2026-12-09T11:33:21.000Z",
        );
        let _earlier = rollout(
            home.path(),
            "2026/12/09",
            "rollout-b.jsonl",
            "/w/app",
            "2026-12-09T09:00:00.000Z",
        );
        let right = rollout(
            home.path(),
            "2026/12/09",
            "rollout-c.jsonl",
            "/w/app",
            "2026-12-09T11:33:25.000Z",
        );
        assert_eq!(
            CodexLocator.locate(&terminal("/w/app", t0), &HashSet::new(), home.path()),
            Some(right)
        );
    }

    #[test]
    fn codex_finds_a_session_filed_under_the_previous_day() {
        let home = tempfile::tempdir().unwrap();
        // Started 23:59:50 on the 8th (the folder), terminal created a moment earlier.
        let p = rollout(
            home.path(),
            "2026/12/08",
            "rollout-d.jsonl",
            "/w/app",
            "2026-12-08T23:59:50.000Z",
        );
        let created = 1_796_774_390_000; // 2026-12-08T23:59:50Z
        assert_eq!(
            CodexLocator.locate(&terminal("/w/app", created), &HashSet::new(), home.path()),
            Some(p)
        );
    }

    #[test]
    fn a_rollout_begun_since_the_listing_is_new_in_its_folder_only() {
        let home = tempfile::tempdir().unwrap();
        rollout(
            home.path(),
            "2026/12/11",
            "rollout-old.jsonl",
            "/w/app",
            "2026-12-11T07:00:00.000Z",
        );
        let known = rollouts(home.path());
        let fresh = rollout(
            home.path(),
            "2026/12/11",
            "rollout-new.jsonl",
            "/w/app",
            "2026-12-11T07:35:16.000Z",
        );
        rollout(
            home.path(),
            "2026/12/11",
            "rollout-elsewhere.jsonl",
            "/w/other",
            "2026-12-11T07:35:17.000Z",
        );
        assert_eq!(new_rollouts(home.path(), "/w/app", &known), vec![fresh]);
    }

    #[test]
    fn a_newer_rollout_in_the_folder_is_followed() {
        let home = tempfile::tempdir().unwrap();
        let first = rollout(
            home.path(),
            "2026/12/11",
            "rollout-1.jsonl",
            "/w/app",
            "2026-12-11T07:00:00.000Z",
        );
        assert_eq!(
            newest_rollout(home.path(), "/w/app", &first, &HashSet::new()),
            None
        );
        rollout(
            home.path(),
            "2026/12/11",
            "rollout-x.jsonl",
            "/w/other",
            "2026-12-11T08:00:00.000Z",
        );
        let second = rollout(
            home.path(),
            "2026/12/11",
            "rollout-2.jsonl",
            "/w/app",
            "2026-12-11T07:35:00.000Z",
        );
        assert_eq!(
            newest_rollout(home.path(), "/w/app", &first, &HashSet::new()),
            Some(second.clone())
        );
        let taken = HashSet::from([second]);
        assert_eq!(newest_rollout(home.path(), "/w/app", &first, &taken), None);
    }

    #[test]
    fn codex_locate_started_never_guesses() {
        let home = tempfile::tempdir().unwrap();
        rollout(
            home.path(),
            "2026/12/09",
            "rollout-old.jsonl",
            "/w/app",
            "2026-12-09T09:00:00.000Z",
        );
        let t = terminal("/w/app", 1_796_816_000_000);
        assert_eq!(
            CodexLocator.locate_started(&t, &HashSet::new(), home.path()),
            None
        );
        assert!(CodexLocator
            .locate(&t, &HashSet::new(), home.path())
            .is_some());
    }

    #[test]
    fn codex_skips_taken_sessions() {
        let home = tempfile::tempdir().unwrap();
        let a = rollout(
            home.path(),
            "2026/12/09",
            "rollout-a.jsonl",
            "/w/app",
            "2026-12-09T11:33:25.000Z",
        );
        let b = rollout(
            home.path(),
            "2026/12/09",
            "rollout-b.jsonl",
            "/w/app",
            "2026-12-09T11:34:25.000Z",
        );
        let taken: HashSet<_> = [a].into();
        assert_eq!(
            CodexLocator.locate(&terminal("/w/app", 1_796_816_000_000), &taken, home.path()),
            Some(b)
        );
    }
}
