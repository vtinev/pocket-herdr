use crate::Locator;
use hc::types::Terminal;
use std::collections::HashSet;
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

/// Only the end of the history is read: it grows with every message ever typed.
const HISTORY_TAIL: u64 = 256 * 1024;

pub struct AgyLocator;

impl Locator for AgyLocator {
    fn locate(&self, t: &Terminal, taken: &HashSet<PathBuf>, home: &Path) -> Option<PathBuf> {
        let cwd = t
            .foreground
            .as_ref()
            .map(|f| f.cwd.as_str())
            .filter(|c| !c.is_empty())
            .unwrap_or(&t.cwd);
        let cwd = trim_slash(cwd);
        let root = home.join(".gemini").join("antigravity-cli");
        let mut found: Vec<(u64, PathBuf)> = Vec::new();
        // Newest first, so a conversation counts from its latest message; the earliest
        // one that began after the terminal is the terminal's own.
        for line in history_tail(&root.join("history.jsonl"))?.lines().rev() {
            let Ok(v) = serde_json::from_str::<serde_json::Value>(line) else {
                continue;
            };
            let (Some(ws), Some(id), Some(ts)) = (
                v["workspace"].as_str(),
                v["conversationId"].as_str(),
                v["timestamp"].as_u64(),
            ) else {
                continue;
            };
            if trim_slash(ws) != cwd || !is_uuid(id) || ts < t.created_ms {
                continue;
            }
            let path = root
                .join("brain")
                .join(id)
                .join(".system_generated/logs/transcript.jsonl");
            if taken.contains(&path) || !path.is_file() {
                continue;
            }
            // One conversation has a line per message: keep its earliest.
            match found.iter_mut().find(|(_, p)| *p == path) {
                Some(entry) => entry.0 = ts,
                None => found.push((ts, path)),
            }
        }
        found.into_iter().min_by_key(|(ts, _)| *ts).map(|(_, p)| p)
    }
}

fn trim_slash(s: &str) -> &str {
    if s.len() > 1 {
        s.trim_end_matches('/')
    } else {
        s
    }
}

/// `8-4-4-4-12` hex digits: the id becomes part of a path, so nothing else passes.
fn is_uuid(s: &str) -> bool {
    s.len() == 36
        && s.char_indices().all(|(i, c)| match i {
            8 | 13 | 18 | 23 => c == '-',
            _ => c.is_ascii_hexdigit(),
        })
}

/// The last `HISTORY_TAIL` bytes of the file, from the first whole line.
fn history_tail(path: &Path) -> Option<String> {
    let mut file = File::open(path).ok()?;
    let len = file.metadata().ok()?.len();
    let start = len.saturating_sub(HISTORY_TAIL);
    file.seek(SeekFrom::Start(start)).ok()?;
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes).ok()?;
    let text = String::from_utf8_lossy(&bytes).into_owned();
    if start == 0 {
        return Some(text);
    }
    // The cut can fall inside a line: drop the partial first one.
    Some(text.split_once('\n')?.1.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::fs;

    const A: &str = "11111111-1111-4111-8111-111111111111";
    const B: &str = "22222222-2222-4222-8222-222222222222";
    const T0: u64 = 1_796_816_000_000;

    fn terminal(cwd: &str, created_ms: u64) -> Terminal {
        serde_json::from_value(
            json!({"address": "t1", "cwd": cwd, "created_ms": created_ms, "state": "live"}),
        )
        .unwrap()
    }

    fn cli(home: &Path) -> PathBuf {
        home.join(".gemini/antigravity-cli")
    }

    fn transcript(home: &Path, id: &str) -> PathBuf {
        let p = cli(home).join(format!(
            "brain/{id}/.system_generated/logs/transcript.jsonl"
        ));
        fs::create_dir_all(p.parent().unwrap()).unwrap();
        fs::write(&p, "{}\n").unwrap();
        p
    }

    /// Appends one history line; `id` None is the line agy writes before it has a conversation.
    fn history(home: &Path, workspace: &str, ts: u64, id: Option<&str>) {
        use std::io::Write;
        fs::create_dir_all(cli(home)).unwrap();
        let mut v = json!({"display": "hi", "timestamp": ts, "workspace": workspace});
        if let Some(id) = id {
            v["conversationId"] = json!(id);
        }
        let mut f = fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(cli(home).join("history.jsonl"))
            .unwrap();
        writeln!(f, "{v}").unwrap();
    }

    fn locate(home: &Path, cwd: &str, created: u64, taken: &HashSet<PathBuf>) -> Option<PathBuf> {
        AgyLocator.locate(&terminal(cwd, created), taken, home)
    }

    #[test]
    fn agy_finds_the_conversation_by_workspace() {
        let home = tempfile::tempdir().unwrap();
        history(home.path(), "/w/other", T0 + 1000, Some(B));
        transcript(home.path(), B);
        history(home.path(), "/w/app", T0 + 2000, Some(A));
        let want = transcript(home.path(), A);
        assert_eq!(
            locate(home.path(), "/w/app", T0, &HashSet::new()),
            Some(want)
        );
    }

    #[test]
    fn agy_ignores_a_trailing_slash_on_the_workspace() {
        let home = tempfile::tempdir().unwrap();
        history(home.path(), "/w/app/", T0 + 2000, Some(A));
        let want = transcript(home.path(), A);
        assert_eq!(
            locate(home.path(), "/w/app", T0, &HashSet::new()),
            Some(want.clone())
        );
        assert_eq!(
            locate(home.path(), "/w/app/", T0, &HashSet::new()),
            Some(want)
        );
    }

    #[test]
    fn agy_has_nothing_until_the_first_message_is_sent() {
        let home = tempfile::tempdir().unwrap();
        let t = HashSet::new();
        assert_eq!(
            locate(home.path(), "/w/app", T0, &t),
            None,
            "no history at all"
        );
        // An older conversation in the folder belongs to an earlier agent, not this one.
        history(home.path(), "/w/app", T0 - 60_000, Some(A));
        transcript(home.path(), A);
        assert_eq!(locate(home.path(), "/w/app", T0, &t), None);
        // The line written before the conversation exists names no conversation.
        history(home.path(), "/w/app", T0 + 1000, None);
        assert_eq!(locate(home.path(), "/w/app", T0, &t), None);
        // A conversation whose transcript is not on disk yet is not found.
        history(home.path(), "/w/app", T0 + 1000, Some(B));
        assert_eq!(locate(home.path(), "/w/app", T0, &t), None);
        let want = transcript(home.path(), B);
        assert_eq!(locate(home.path(), "/w/app", T0, &t), Some(want));
    }

    #[test]
    fn agy_ignores_ids_that_are_not_uuids() {
        let home = tempfile::tempdir().unwrap();
        history(home.path(), "/w/app", T0 + 1000, Some("../../etc"));
        assert_eq!(locate(home.path(), "/w/app", T0, &HashSet::new()), None);
    }

    #[test]
    fn agy_picks_the_conversation_its_terminal_started() {
        let home = tempfile::tempdir().unwrap();
        // Terminal one starts first and talks twice; terminal two starts later.
        history(home.path(), "/w/app", T0 + 10_000, Some(A));
        let a = transcript(home.path(), A);
        history(home.path(), "/w/app", T0 + 50_000, Some(A));
        history(home.path(), "/w/app", T0 + 70_000, Some(B));
        let b = transcript(home.path(), B);
        let none = HashSet::new();
        assert_eq!(locate(home.path(), "/w/app", T0, &none), Some(a.clone()));
        assert_eq!(
            locate(home.path(), "/w/app", T0 + 60_000, &none),
            Some(b.clone())
        );
        // Once one is claimed the other still gets its own.
        let taken: HashSet<_> = [a].into();
        assert_eq!(locate(home.path(), "/w/app", T0, &taken), Some(b));
    }

    #[test]
    fn agy_reads_only_the_end_of_a_big_history() {
        let home = tempfile::tempdir().unwrap();
        history(home.path(), "/w/app", T0 + 1000, Some(A));
        let want = transcript(home.path(), A);
        for i in 0..4000 {
            history(home.path(), "/w/filler", T0 + 2000 + i, Some(B));
        }
        // The entry sits before the last 256 KiB, so it is not looked for.
        assert_eq!(locate(home.path(), "/w/app", T0, &HashSet::new()), None);
        history(home.path(), "/w/app", T0 + 9000, Some(A));
        assert_eq!(
            locate(home.path(), "/w/app", T0, &HashSet::new()),
            Some(want)
        );
    }
}
