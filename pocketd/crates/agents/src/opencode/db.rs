use rusqlite::{params, Connection, OpenFlags};
use serde_json::{json, Value};
use std::fs::OpenOptions;
use std::io::{self, Write};
use std::path::{Path, PathBuf};

/// OpenCode's database under `home`.
pub(crate) fn db_path(home: &Path) -> PathBuf {
    home.join(".local/share/opencode/opencode.db")
}

/// The mirror of session `sid` under `home`.
pub(crate) fn mirror_path(home: &Path, sid: &str) -> PathBuf {
    home.join(".pocketdevdesk/opencode")
        .join(format!("{sid}.jsonl"))
}

/// Whether `path` is a session mirror (so its rows are synced before it is read).
pub fn is_mirror(path: &Path) -> bool {
    path.parent()
        .is_some_and(|d| d.ends_with(".pocketdevdesk/opencode"))
        && path.extension().is_some_and(|e| e == "jsonl")
}

/// Read-only: OpenCode writes, pocketd never does. WAL readers never block it.
pub(crate) fn open(home: &Path) -> rusqlite::Result<Connection> {
    let c = Connection::open_with_flags(
        db_path(home),
        OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )?;
    c.busy_timeout(std::time::Duration::from_millis(500))?;
    Ok(c)
}

/// Where a table's rows were read up to: the newest `time_updated`, and the rows read
/// at that very time (a row updated in the same millisecond later is still new).
#[derive(Default, serde::Serialize, serde::Deserialize)]
struct Mark {
    at: i64,
    ids: Vec<String>,
}

#[derive(Default, serde::Serialize, serde::Deserialize)]
struct State {
    m: Mark,
    p: Mark,
}

/// Append to the mirror at `mirror` every row of its session changed since the last
/// sync: messages first, so a part's message is known before it.
pub fn sync(mirror: &Path) -> io::Result<()> {
    let (Some(sid), Some(home)) = (
        mirror.file_stem().and_then(|s| s.to_str()),
        mirror.ancestors().nth(3),
    ) else {
        return Ok(());
    };
    let state_path = mirror.with_extension("state");
    let mut state: State = std::fs::read(&state_path)
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or_default();
    // A mirror gone (or never written) starts over, whatever the state said.
    if !mirror.exists() {
        state = State::default();
    }
    let c = open(home).map_err(io::Error::other)?;
    let mut lines: Vec<(i64, String)> = Vec::new();
    let rows = |sql: &str,
                mark: &mut Mark,
                lines: &mut Vec<(i64, String)>,
                part: bool|
     -> rusqlite::Result<()> {
        let mut stmt = c.prepare(sql)?;
        let mut rows = stmt.query(params![sid, mark.at])?;
        let mut next = Mark {
            at: mark.at,
            ids: mark.ids.clone(),
        };
        while let Some(r) = rows.next()? {
            let id: String = r.get("id")?;
            let at: i64 = r.get("time_updated")?;
            if at == mark.at && mark.ids.contains(&id) {
                continue;
            }
            let data: String = r.get("data")?;
            let data: Value = serde_json::from_str(&data).unwrap_or(Value::Null);
            let line = if part {
                // The part carries its message's role: a message row may be updated
                // (and so mirrored) after its parts.
                let m: String = r.get("message_id")?;
                let role: Option<String> = r.get("role")?;
                json!({"k": "p", "id": id, "m": m, "role": role, "data": data})
            } else {
                json!({"k": "m", "id": id, "data": data})
            };
            lines.push((at, line.to_string()));
            if at > next.at {
                next = Mark {
                    at,
                    ids: Vec::new(),
                };
            }
            next.ids.push(id);
        }
        *mark = next;
        Ok(())
    };
    rows(
        "select id, time_updated, data from message where session_id = ?1 \
         and time_updated >= ?2 order by time_updated, id",
        &mut state.m,
        &mut lines,
        false,
    )
    .map_err(io::Error::other)?;
    rows(
        "select p.id, p.message_id, p.time_updated, p.data, \
         json_extract(m.data, '$.role') as role from part p \
         left join message m on m.id = p.message_id where p.session_id = ?1 \
         and p.time_updated >= ?2 order by p.time_updated, p.id",
        &mut state.p,
        &mut lines,
        true,
    )
    .map_err(io::Error::other)?;
    // In the order things changed: a turn's error after the question that led to it.
    lines.sort_by_key(|(at, _)| *at);
    let out: String = lines.into_iter().map(|(_, l)| l + "\n").collect();
    if let Some(dir) = mirror.parent() {
        std::fs::create_dir_all(dir)?;
    }
    // Created even when empty: a session with no rows yet still has its (empty) log.
    let mut f = OpenOptions::new().create(true).append(true).open(mirror)?;
    if !out.is_empty() {
        f.write_all(out.as_bytes())?;
    }
    std::fs::write(&state_path, serde_json::to_vec(&state)?)?;
    Ok(())
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// An OpenCode database under `home` with the tables pocketd reads.
    pub(crate) fn db(home: &Path) -> Connection {
        let p = db_path(home);
        std::fs::create_dir_all(p.parent().unwrap()).unwrap();
        let c = Connection::open(p).unwrap();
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

    pub(crate) fn put_message(c: &Connection, sid: &str, id: &str, at: i64, data: Value) {
        c.execute(
            "insert or replace into message values (?1, ?2, ?3, ?3, ?4)",
            params![id, sid, at, data.to_string()],
        )
        .unwrap();
    }

    pub(crate) fn put_part(c: &Connection, sid: &str, mid: &str, id: &str, at: i64, data: Value) {
        c.execute(
            "insert or replace into part values (?1, ?2, ?3, ?4, ?4, ?5)",
            params![id, mid, sid, at, data.to_string()],
        )
        .unwrap();
    }

    fn lines(p: &Path) -> Vec<Value> {
        std::fs::read_to_string(p)
            .unwrap()
            .lines()
            .map(|l| serde_json::from_str(l).unwrap())
            .collect()
    }

    #[test]
    fn a_sync_appends_only_rows_changed_since_the_last() {
        let home = tempfile::tempdir().unwrap();
        let c = db(home.path());
        put_message(&c, "s1", "m1", 10, json!({"role": "user"}));
        put_part(
            &c,
            "s1",
            "m1",
            "p1",
            10,
            json!({"type": "text", "text": "hi"}),
        );
        put_part(
            &c,
            "s2",
            "m9",
            "p9",
            10,
            json!({"type": "text", "text": "other session"}),
        );
        let mirror = mirror_path(home.path(), "s1");
        sync(&mirror).unwrap();
        assert_eq!(lines(&mirror).len(), 2);
        sync(&mirror).unwrap();
        assert_eq!(lines(&mirror).len(), 2, "nothing changed: nothing appended");
        // Same millisecond, another row; then a row updated in place.
        put_part(
            &c,
            "s1",
            "m1",
            "p2",
            10,
            json!({"type": "text", "text": "same ms"}),
        );
        put_part(
            &c,
            "s1",
            "m1",
            "p1",
            11,
            json!({"type": "text", "text": "hi there"}),
        );
        sync(&mirror).unwrap();
        let all = lines(&mirror);
        assert_eq!(all.len(), 4);
        assert_eq!(all[0]["k"], "m");
        assert_eq!(all[2]["id"], "p2");
        assert_eq!(all[3]["data"]["text"], "hi there");
        assert!(is_mirror(&mirror));
    }
}

#[cfg(test)]
pub(crate) mod fixture {
    use super::tests::db;
    use rusqlite::params;
    use serde_json::Value;
    use std::path::{Path, PathBuf};

    /// Loads `fixtures/opencode/<name>/rows.json` (rows of a real session) into an
    /// OpenCode database under `home`, and gives the session id and its folder.
    pub(crate) fn load(home: &Path, name: &str) -> (String, String) {
        let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../../../fixtures/opencode")
            .join(name)
            .join("rows.json");
        let rows: Value = serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap();
        let c = db(home);
        let s = &rows["session"];
        c.execute(
            "insert into session values (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![
                s["id"].as_str(),
                s["parent_id"].as_str(),
                s["directory"].as_str(),
                s["title"].as_str(),
                s["time_created"].as_i64(),
                s["time_updated"].as_i64(),
                s["time_archived"].as_i64()
            ],
        )
        .unwrap();
        let sid = s["id"].as_str().unwrap();
        for m in rows["messages"].as_array().unwrap() {
            c.execute(
                "insert into message values (?1, ?2, ?3, ?4, ?5)",
                params![
                    m["id"].as_str(),
                    sid,
                    m["time_created"].as_i64(),
                    m["time_updated"].as_i64(),
                    m["data"].to_string()
                ],
            )
            .unwrap();
        }
        for p in rows["parts"].as_array().unwrap() {
            c.execute(
                "insert into part values (?1, ?2, ?3, ?4, ?5, ?6)",
                params![
                    p["id"].as_str(),
                    p["message_id"].as_str(),
                    sid,
                    p["time_created"].as_i64(),
                    p["time_updated"].as_i64(),
                    p["data"].to_string()
                ],
            )
            .unwrap();
        }
        (
            sid.to_string(),
            s["directory"].as_str().unwrap().to_string(),
        )
    }
}
