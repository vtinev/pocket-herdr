//! The desktop herdr app shows only the terminals its layout names: the `herdr-app`
//! document in herdr-core (spaces, each with tabs, each tab a row of blocks that name a
//! terminal). A session started from the phone gets a tab there, so the desk shows it too.
//!
//! Where: the space holding another terminal of the session's project; else the space the
//! desk names after the project; else the space whose folder is the project; else a new
//! space on the project's folder, unnamed so the desk names it as its own. The document is written with its version, so a change the desk made meanwhile
//! is never overwritten: on a conflict it is read again and the tab added to that.

use hc::Hc;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::Read;
use std::path::{Path, PathBuf};

pub const DOC: &str = "herdr-app";
/// The shared space older versions put every phone session in: no project's home.
const OLD_PHONE_SPACE: &str = "Phone";
/// Reads and writes before giving up when the desk keeps changing the layout.
const TRIES: usize = 3;

/// The project a folder belongs to: the nearest folder up to (not past) `home` that holds
/// `.git`, else the folder itself.
pub fn project_root(cwd: &Path, home: &Path) -> PathBuf {
    let mut at = Some(cwd);
    while let Some(dir) = at {
        if dir.join(".git").exists() {
            return dir.to_path_buf();
        }
        if dir == home {
            break;
        }
        at = dir.parent();
    }
    cwd.to_path_buf()
}

/// Whether a layout node, or anything under it, names `terminal`.
fn names_terminal(node: &Value, terminal: &str) -> bool {
    match node {
        Value::Object(o) => {
            o.get("terminal").and_then(Value::as_str) == Some(terminal)
                || o.values().any(|v| names_terminal(v, terminal))
        }
        Value::Array(a) => a.iter().any(|v| names_terminal(v, terminal)),
        _ => false,
    }
}

/// Every terminal a layout node names.
fn terminals_in(node: &Value, out: &mut Vec<String>) {
    match node {
        Value::Object(o) => {
            if let Some(t) = o.get("terminal").and_then(Value::as_str) {
                out.push(t.to_string());
            }
            o.values().for_each(|v| terminals_in(v, out));
        }
        Value::Array(a) => a.iter().for_each(|v| terminals_in(v, out)),
        _ => {}
    }
}

/// What the layout knows about the terminals: each one's project, and the name the desk
/// shows for each space (its `name`, or the first part of a terminal's `where` label).
#[derive(Default)]
pub struct Known {
    pub roots: HashMap<String, PathBuf>,
    pub space_names: HashMap<String, String>,
}

/// The layout with a tab for `terminal` added, or `None` when it already has one, or when
/// there is no layout (the desk app has never run).
pub fn with_tab(
    layout: &Value,
    terminal: &str,
    root: &Path,
    known: &Known,
    id: &mut dyn FnMut(&str) -> String,
) -> Option<Value> {
    let spaces = layout.get("spaces")?.as_array()?;
    if names_terminal(&layout["spaces"], terminal) {
        return None;
    }
    let display = |s: &Value| -> String {
        let own = s["name"].as_str().unwrap_or_default();
        if !own.is_empty() {
            return own.to_string();
        }
        s["id"]
            .as_str()
            .and_then(|id| known.space_names.get(id))
            .cloned()
            .unwrap_or_default()
    };
    let base = root
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default();
    let holds_project = |s: &Value| {
        if s["name"] == OLD_PHONE_SPACE {
            return false;
        }
        let mut ts = Vec::new();
        terminals_in(&s["tabs"], &mut ts);
        ts.iter()
            .any(|t| known.roots.get(t).is_some_and(|r| r == root))
    };
    // The desk's folders are a hint at best (spaces get renamed and reused): where the
    // project already lives comes first, then the name the desk shows, then the folder.
    let pick = spaces
        .iter()
        .position(holds_project)
        .or_else(|| {
            spaces
                .iter()
                .position(|s| !base.is_empty() && display(s) == base)
        })
        .or_else(|| {
            spaces
                .iter()
                .position(|s| s["folder"].as_str().map(Path::new) == Some(root))
        });

    let tab_id = id("tb");
    let tab = json!({
        "id": tab_id,
        "name": "",
        "root": {
            "children": [{"content": {"terminal": terminal}, "id": id("p"), "type": "block"}],
            "id": tab_id,
            "type": "row",
        },
    });
    let mut out = layout.clone();
    let spaces = out["spaces"].as_array_mut()?;
    match pick {
        Some(i) => match spaces[i]["tabs"].as_array_mut() {
            Some(tabs) => tabs.push(tab),
            None => spaces[i]["tabs"] = json!([tab]),
        },
        None => spaces.push(json!({
            "folder": root.to_string_lossy(),
            "id": id("sp"),
            "name": "",
            "tabs": [tab],
        })),
    }
    Some(out)
}

/// A new layout id: the prefix and 32 hex digits, as the desk writes them.
pub fn new_id(prefix: &str) -> String {
    let mut b = [0u8; 16];
    if std::fs::File::open("/dev/urandom")
        .and_then(|mut f| f.read_exact(&mut b))
        .is_err()
    {
        // Unique enough for a layout id when there is no urandom.
        let n = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0)
            ^ u128::from(std::process::id());
        b = n.to_le_bytes();
    }
    let hex: String = b.iter().map(|x| format!("{x:02x}")).collect();
    format!("{prefix}{hex}")
}

/// Make sure the desk shows every session the phone started, plus `extra` (address, cwd:
/// one just started, which a list may not show yet). Runs on its own connection, off the
/// loop; failures are only logged.
pub async fn sync(socket: PathBuf, home: PathBuf, extra: Vec<(String, String)>) {
    let hc = match Hc::connect(&socket).await {
        Ok(hc) => hc,
        Err(e) => {
            eprintln!("pocketd: desk layout: {e}");
            return;
        }
    };
    let list: hc::types::ListResult = match hc.call("terminal.list", json!({})).await {
        Ok(l) => l,
        Err(e) => {
            eprintln!("pocketd: desk layout: {e}");
            return;
        }
    };
    let mut known = Known::default();
    let mut mine = Vec::new();
    for t in &list.terminals {
        if t.cwd.is_empty() {
            continue;
        }
        known
            .roots
            .insert(t.address.clone(), project_root(Path::new(&t.cwd), &home));
        // The desk's own name for a space: the first part of its terminals' `where`.
        if let (Some(space), Some(at)) = (t.labels.get("herdr.space"), t.labels.get("where")) {
            let name = at.split(" / ").next().unwrap_or_default().trim();
            if !name.is_empty() {
                known.space_names.insert(space.clone(), name.to_string());
            }
        }
        if t.labels.get(agents::STARTED_LABEL).map(String::as_str) == Some("1")
            && t.state != "finished"
        {
            mine.push((t.address.clone(), t.cwd.clone()));
        }
    }
    for (t, cwd) in extra {
        if !mine.iter().any(|(m, _)| *m == t) {
            mine.push((t, cwd));
        }
    }
    place(&hc, &mine, &home, &known).await;
}

/// Add tabs for `terminals` (address, cwd) the layout does not show yet, in one write.
/// Failures are logged: the phone works the same without the desk seeing a session.
pub async fn place(hc: &Hc, terminals: &[(String, String)], home: &Path, known: &Known) {
    if terminals.is_empty() {
        return;
    }
    for _ in 0..TRIES {
        let doc: Value = match hc.call("doc.get", json!({"name": DOC})).await {
            Ok(d) => d,
            Err(e) => {
                eprintln!("pocketd: reading the desk layout failed: {e}");
                return;
            }
        };
        let Some(version) = doc["version"].as_u64() else {
            return;
        };
        let mut layout = doc["value"].clone();
        let mut changed = false;
        for (t, cwd) in terminals {
            let root = project_root(Path::new(cwd), home);
            if let Some(next) = with_tab(&layout, t, &root, known, &mut new_id) {
                layout = next;
                changed = true;
            }
        }
        if !changed {
            return;
        }
        let set: Result<Value, _> = hc
            .call(
                "doc.set",
                json!({"name": DOC, "value": layout, "version": version}),
            )
            .await;
        match set {
            Ok(_) => return,
            // The desk changed it meanwhile: read it again and add to that.
            Err(hc::HcError::Api { kind: Some(k), .. }) if k == "conflict" => continue,
            Err(e) => {
                eprintln!("pocketd: writing the desk layout failed: {e}");
                return;
            }
        }
    }
    eprintln!("pocketd: the desk layout kept changing; sessions not added to it");
}

#[cfg(test)]
mod tests {
    use super::*;

    fn layout() -> Value {
        json!({"spaces": [
            {"folder": "/h", "id": "spA", "name": "", "tabs": [
                {"id": "tb1", "name": "", "root": {"children": [
                    {"content": {"terminal": "t1"}, "id": "p1", "type": "block"}], "id": "tb1", "type": "row"}}]},
            {"folder": "/h/Projects/word", "id": "spB", "name": "", "tabs": []},
            {"folder": "/h", "id": "spC", "name": "wsl", "tabs": []},
        ]})
    }

    fn ids() -> impl FnMut(&str) -> String {
        let mut n = 0;
        move |p: &str| {
            n += 1;
            format!("{p}{n}")
        }
    }

    fn space_of(l: &Value, terminal: &str) -> String {
        l["spaces"]
            .as_array()
            .unwrap()
            .iter()
            .find(|s| names_terminal(&s["tabs"], terminal))
            .map(|s| {
                s["id"]
                    .as_str()
                    .unwrap_or(s["name"].as_str().unwrap())
                    .to_string()
            })
            .unwrap()
    }

    #[test]
    fn a_space_on_the_project_folder_takes_it() {
        let l = with_tab(
            &layout(),
            "t9",
            Path::new("/h/Projects/word"),
            &Known::default(),
            &mut ids(),
        )
        .unwrap();
        assert_eq!(space_of(&l, "t9"), "spB");
    }

    #[test]
    fn else_the_space_holding_that_project() {
        let mut known = Known::default();
        known
            .roots
            .insert("t1".into(), PathBuf::from("/h/Projects/pocket"));
        let l = with_tab(
            &layout(),
            "t9",
            Path::new("/h/Projects/pocket"),
            &known,
            &mut ids(),
        )
        .unwrap();
        assert_eq!(space_of(&l, "t9"), "spA");
    }

    #[test]
    fn else_the_space_the_desk_names_after_it() {
        let mut known = Known::default();
        known.space_names.insert("spA".into(), "dropkeep".into());
        let l = with_tab(
            &layout(),
            "t9",
            Path::new("/h/Projects/dropkeep"),
            &known,
            &mut ids(),
        )
        .unwrap();
        assert_eq!(space_of(&l, "t9"), "spA");
    }

    #[test]
    fn else_a_space_of_its_own_made_once() {
        let l = with_tab(
            &layout(),
            "t9",
            Path::new("/h/Projects/new"),
            &Known::default(),
            &mut ids(),
        )
        .unwrap();
        let made = l["spaces"].as_array().unwrap().last().unwrap().clone();
        // Unnamed, as the desk makes them: it names the space from the folder.
        assert_eq!(made["name"], "");
        assert_eq!(made["folder"], "/h/Projects/new");
        let mut known = Known::default();
        known
            .roots
            .insert("t9".into(), PathBuf::from("/h/Projects/new"));
        let same = with_tab(&l, "t10", Path::new("/h/Projects/new"), &known, &mut ids()).unwrap();
        assert_eq!(
            same["spaces"].as_array().unwrap().len(),
            4,
            "the same space"
        );
        assert_eq!(space_of(&same, "t10"), space_of(&same, "t9"));
        let other = with_tab(
            &l,
            "t11",
            Path::new("/h/Projects/other"),
            &known,
            &mut ids(),
        )
        .unwrap();
        assert_eq!(
            other["spaces"].as_array().unwrap().len(),
            5,
            "another project, another space"
        );
    }

    /// Seen on the owner's desk: a dropkeep agent landed in the old shared "Phone" space,
    /// which must not pull the next one in after it.
    #[test]
    fn an_old_phone_space_is_no_project_s_home() {
        let mut l = layout();
        l["spaces"].as_array_mut().unwrap().push(json!(
            {"folder": "/h", "id": "spP", "name": "Phone", "tabs": [
                {"id": "tb2", "name": "", "root": {"children": [
                    {"content": {"terminal": "t6"}, "id": "p2", "type": "block"}], "id": "tb2", "type": "row"}}]}));
        let mut known = Known::default();
        known
            .roots
            .insert("t6".into(), PathBuf::from("/h/Projects/dropkeep"));
        let l = with_tab(
            &l,
            "t9",
            Path::new("/h/Projects/dropkeep"),
            &known,
            &mut ids(),
        )
        .unwrap();
        assert_ne!(space_of(&l, "t9"), "spP");
        assert_eq!(
            l["spaces"].as_array().unwrap().last().unwrap()["folder"],
            "/h/Projects/dropkeep"
        );
    }

    /// Seen on the owner's desk: the space on the wordtavern folder is the one they call
    /// "daytrading-bot"; their wordtavern terminals live in another space.
    #[test]
    fn the_space_holding_the_project_beats_the_folder() {
        let mut known = Known::default();
        known
            .roots
            .insert("t1".into(), PathBuf::from("/h/Projects/word"));
        let l = with_tab(
            &layout(),
            "t9",
            Path::new("/h/Projects/word"),
            &known,
            &mut ids(),
        )
        .unwrap();
        assert_eq!(space_of(&l, "t9"), "spA");
    }

    #[test]
    fn a_tab_is_shaped_as_the_desk_writes_it() {
        let l = with_tab(
            &layout(),
            "t9",
            Path::new("/h/Projects/word"),
            &Known::default(),
            &mut ids(),
        )
        .unwrap();
        let tab = &l["spaces"][1]["tabs"][0];
        assert_eq!(tab["name"], "");
        assert_eq!(tab["root"]["type"], "row");
        assert_eq!(tab["root"]["id"], tab["id"]);
        assert_eq!(
            tab["root"]["children"][0],
            json!({"content": {"terminal": "t9"}, "id": "p2", "type": "block"})
        );
    }

    #[test]
    fn a_terminal_already_shown_is_left_alone() {
        assert!(with_tab(
            &layout(),
            "t1",
            Path::new("/h/x"),
            &Known::default(),
            &mut ids()
        )
        .is_none());
    }

    #[test]
    fn no_layout_no_change() {
        assert!(with_tab(
            &Value::Null,
            "t9",
            Path::new("/h/x"),
            &Known::default(),
            &mut ids()
        )
        .is_none());
    }

    #[test]
    fn ids_look_like_the_desks() {
        let id = new_id("tb");
        assert_eq!(id.len(), 34);
        assert!(id[2..].chars().all(|c| c.is_ascii_hexdigit()));
    }
}
