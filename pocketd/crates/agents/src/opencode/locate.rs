use super::db::{mirror_path, open, sync};
use crate::Locator;
use hc::types::Terminal;
use rusqlite::params;
use std::collections::HashSet;
use std::path::{Path, PathBuf};

pub struct OpencodeLocator;

/// A session may begin a moment before hc records the terminal.
const GRACE_MS: i64 = 2000;

struct Session {
    id: String,
    created: i64,
    updated: i64,
}

/// The top-level sessions (not a subagent's), not archived, begun in `cwd`.
fn sessions(home: &Path, cwd: &str) -> Vec<Session> {
    let Ok(c) = open(home) else {
        return Vec::new();
    };
    let Ok(mut stmt) = c.prepare(
        "select id, time_created, time_updated from session where directory = ?1 \
         and parent_id is null and time_archived is null",
    ) else {
        return Vec::new();
    };
    stmt.query_map(params![cwd], |r| {
        Ok(Session {
            id: r.get(0)?,
            created: r.get(1)?,
            updated: r.get(2)?,
        })
    })
    .map(|rows| rows.flatten().collect())
    .unwrap_or_default()
}

fn work_dir(t: &Terminal) -> &str {
    t.foreground
        .as_ref()
        .map(|f| f.cwd.as_str())
        .filter(|c| !c.is_empty())
        .unwrap_or(&t.cwd)
}

/// The mirror of `s`, synced so it holds what the session has now.
fn mirrored(home: &Path, s: &Session) -> Option<PathBuf> {
    let p = mirror_path(home, &s.id);
    match sync(&p) {
        Ok(()) => Some(p),
        Err(e) => {
            eprintln!("pocketd: mirroring OpenCode session {} failed: {e}", s.id);
            None
        }
    }
}

fn locate(t: &Terminal, taken: &HashSet<PathBuf>, home: &Path, guess: bool) -> Option<PathBuf> {
    let free: Vec<Session> = sessions(home, work_dir(t))
        .into_iter()
        .filter(|s| !taken.contains(&mirror_path(home, &s.id)))
        .collect();
    let started = free
        .iter()
        .filter(|s| s.created + GRACE_MS >= t.created_ms as i64)
        .min_by_key(|s| s.created);
    // A guess only among sessions used since this OpenCode started (one it resumed): it
    // makes its own session at the first message, so before that the folder's last session
    // is an earlier chat, not this one's.
    let pick = match started {
        Some(s) => Some(s),
        None if guess => free
            .iter()
            .filter(|s| s.updated + GRACE_MS >= t.created_ms as i64)
            .max_by_key(|s| s.updated),
        None => None,
    }?;
    mirrored(home, pick)
}

impl Locator for OpencodeLocator {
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

/// The newest session begun in `cwd` after the one mirrored at `current` (a `/new`),
/// if it is no other terminal's.
pub fn newest_session(
    home: &Path,
    cwd: &str,
    current: &Path,
    taken: &HashSet<PathBuf>,
) -> Option<PathBuf> {
    let all = sessions(home, cwd);
    let now = current.file_stem().and_then(|s| s.to_str());
    let since = all.iter().find(|s| Some(s.id.as_str()) == now)?.created;
    let newest = all
        .iter()
        .filter(|s| s.created > since)
        .filter(|s| !taken.contains(&mirror_path(home, &s.id)))
        .max_by_key(|s| s.created)?;
    mirrored(home, newest)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::opencode::db::tests::db;
    use serde_json::json;

    fn terminal(cwd: &str, created_ms: u64) -> Terminal {
        serde_json::from_value(
            json!({"address": "t1", "cwd": cwd, "created_ms": created_ms, "state": "live"}),
        )
        .unwrap()
    }

    fn session(c: &rusqlite::Connection, id: &str, dir: &str, at: i64, parent: Option<&str>) {
        c.execute(
            "insert into session values (?1, ?2, ?3, 't', ?4, ?4, null)",
            params![id, parent, dir, at],
        )
        .unwrap();
    }

    #[test]
    fn the_session_begun_with_the_terminal_in_its_folder_is_its_own() {
        let home = tempfile::tempdir().unwrap();
        let c = db(home.path());
        session(&c, "old", "/w/app", 1_000, None);
        session(&c, "elsewhere", "/w/other", 50_000, None);
        session(&c, "mine", "/w/app", 50_500, None);
        session(&c, "sub", "/w/app", 50_100, Some("mine"));
        let t = terminal("/w/app", 50_000);
        let found = OpencodeLocator.locate_started(&t, &HashSet::new(), home.path());
        assert_eq!(found, Some(mirror_path(home.path(), "mine")));
        assert!(found.unwrap().exists(), "mirrored on the spot");
        // Taken by another terminal: never shared; no guess when strict.
        let taken = HashSet::from([mirror_path(home.path(), "mine")]);
        assert_eq!(
            OpencodeLocator.locate_started(&t, &taken, home.path()),
            None
        );
        // Nor a session last used before this OpenCode started.
        assert_eq!(OpencodeLocator.locate(&t, &taken, home.path()), None);
    }

    /// Seen on the owner's phone: OpenCode makes its session at the first message, so a
    /// fresh `opencode` has none yet, and the last session used in the folder is someone
    /// else's past chat. The chat waits instead; a session resumed (`--continue`) counts
    /// once it is used after this OpenCode started.
    #[test]
    fn a_fresh_opencode_never_shows_an_earlier_session() {
        let home = tempfile::tempdir().unwrap();
        let c = db(home.path());
        session(&c, "yesterday", "/w/app", 1_000, None);
        let t = terminal("/w/app", 50_000);
        assert_eq!(
            OpencodeLocator.locate(&t, &HashSet::new(), home.path()),
            None
        );
        // Resumed and used since this OpenCode started.
        c.execute(
            "update session set time_updated = 60000 where id = 'yesterday'",
            [],
        )
        .unwrap();
        assert_eq!(
            OpencodeLocator.locate(&t, &HashSet::new(), home.path()),
            Some(mirror_path(home.path(), "yesterday"))
        );
    }

    #[test]
    fn a_new_session_in_the_folder_is_followed() {
        let home = tempfile::tempdir().unwrap();
        let c = db(home.path());
        session(&c, "first", "/w/app", 1_000, None);
        let current = mirror_path(home.path(), "first");
        assert_eq!(
            newest_session(home.path(), "/w/app", &current, &HashSet::new()),
            None
        );
        session(&c, "second", "/w/app", 2_000, None);
        assert_eq!(
            newest_session(home.path(), "/w/app", &current, &HashSet::new()),
            Some(mirror_path(home.path(), "second"))
        );
    }
}
