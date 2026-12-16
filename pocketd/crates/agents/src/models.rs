//! Switching an agent's model from the phone: what each agent's own picker shows, read
//! from its screen (captured in `fixtures/<agent>/model-picker/`).
//!
//! - Claude Code: `/model` lists numbered rows, `❯` on the selected one, `✔` on the
//!   current one; `s` uses the selected model for this session only, and a conversation
//!   with history asks "Switch model?" first.
//! - Codex: `/model` lists numbered rows, `›` on the selected one, "(current)" on the
//!   current one; Enter goes on to the reasoning level, where `s` keeps the selected
//!   level for this session only.
//! - agy: `/model` lists unnumbered rows under "Switch Model" and a search line, `>`
//!   on the selected one, "(current)" to the right of the current one; Enter picks it
//!   and saves it as agy's default (there is no session-only key), then says
//!   "Model set to …".
//! - OpenCode: `/models` lists models under provider headings, which plain text cannot
//!   tell from models: the list comes from `opencode models --verbose`, and a model is
//!   picked by typing its name, which leaves its row alone under the search line.

use crate::AgentKind;
use serde::Serialize;

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct ModelRow {
    /// What the phone sends back to pick it: the row's label, for OpenCode its
    /// `provider/model` id.
    pub id: String,
    pub label: String,
    #[serde(skip_serializing_if = "String::is_empty")]
    pub note: String,
    pub current: bool,
}

/// A numbered picker on screen: its rows, and the one selected.
#[derive(Debug, Clone, PartialEq)]
pub struct Picker {
    pub rows: Vec<ModelRow>,
    pub selected: Option<usize>,
}

/// What opens the agent's model picker, for agents whose picker pocketd can drive.
pub fn picker_command(kind: AgentKind) -> Option<&'static str> {
    match kind {
        AgentKind::Claude | AgentKind::Codex | AgentKind::Agy => Some("/model"),
        AgentKind::Opencode => Some("/models"),
        _ => None,
    }
}

/// The model list showing on `screen`, the last one if history holds older ones.
pub fn parse_picker(kind: AgentKind, screen: &str) -> Option<Picker> {
    if kind == AgentKind::Agy {
        return agy_picker(screen);
    }
    let (header, marker, current_mark) = match kind {
        AgentKind::Claude => ("Select model", '❯', " ✔"),
        AgentKind::Codex => ("Select Model and Effort", '›', " (current)"),
        _ => return None,
    };
    let lines: Vec<&str> = screen.lines().collect();
    let start = lines.iter().rposition(|l| l.trim() == header)?;
    let mut rows = Vec::new();
    let mut selected = None;
    // Rows follow the header, after a line of explanation and blank lines; the first
    // line that is no row after them ends the list.
    for (i, line) in lines[start + 1..].iter().map(|l| l.trim()).enumerate() {
        let Some((is_selected, rest)) = numbered(line, marker) else {
            if rows.is_empty() && i < 4 {
                continue;
            }
            break;
        };
        let (label, note) = split_columns(rest);
        let current = label.ends_with(current_mark.trim()) && label.contains(current_mark);
        let label = label.strip_suffix(current_mark).unwrap_or(label).trim();
        if is_selected {
            selected = Some(rows.len());
        }
        rows.push(ModelRow {
            id: label.to_string(),
            label: label.to_string(),
            note: note.to_string(),
            current,
        });
    }
    (!rows.is_empty()).then_some(Picker { rows, selected })
}

/// agy's picker: the rows after the search line's rule, up to the blank line before
/// its Effort slider.
fn agy_picker(screen: &str) -> Option<Picker> {
    let lines: Vec<&str> = screen.lines().collect();
    let start = lines.iter().rposition(|l| l.trim() == "Switch Model")?;
    let rule = start
        + lines[start..]
            .iter()
            .position(|l| l.trim().starts_with('─'))?;
    let mut rows = Vec::new();
    let mut selected = None;
    for line in lines[rule + 1..].iter().map(|l| l.trim()) {
        if line.is_empty() {
            if rows.is_empty() {
                continue;
            }
            break;
        }
        let (is_selected, rest) = match line.strip_prefix('>') {
            Some(r) => (true, r.trim()),
            None => (false, line),
        };
        let (label, note) = split_columns(rest);
        if is_selected {
            selected = Some(rows.len());
        }
        rows.push(ModelRow {
            id: label.to_string(),
            label: label.to_string(),
            note: String::new(),
            current: note == "(current)",
        });
    }
    (!rows.is_empty()).then_some(Picker { rows, selected })
}

/// agy's word that `label` is now its model.
pub fn agy_model_set(screen: &str, label: &str) -> bool {
    let want = format!("Model set to {label}");
    screen.lines().any(|l| {
        l.trim_start_matches(|c: char| c.is_whitespace() || c == '⎿')
            .starts_with(&want)
    })
}

/// `❯ 4.  Sonnet 5.5   Most…` → (selected, "Sonnet 5.5   Most…").
fn numbered(line: &str, marker: char) -> Option<(bool, &str)> {
    let (selected, rest) = match line.strip_prefix(marker) {
        Some(r) => (true, r.trim_start()),
        None => (false, line),
    };
    let digits = rest.find(|c: char| !c.is_ascii_digit())?;
    if digits == 0 || !rest[digits..].starts_with('.') {
        return None;
    }
    Some((selected, rest[digits + 1..].trim()))
}

/// A row's label and its note, which stands two or more spaces to its right.
fn split_columns(rest: &str) -> (&str, &str) {
    match rest.find("  ") {
        Some(i) => (rest[..i].trim(), rest[i..].trim()),
        None => (rest.trim(), ""),
    }
}

/// Claude's "Switch model?" question, when its Yes for `label` is the selected row.
pub fn claude_confirm_selected(screen: &str, label: &str) -> bool {
    let lines: Vec<&str> = screen.lines().collect();
    let Some(start) = lines.iter().rposition(|l| l.trim() == "Switch model?") else {
        return false;
    };
    let yes = format!("Yes, switch to {label}");
    lines[start..]
        .iter()
        .filter_map(|l| numbered(l.trim(), '❯'))
        .any(|(selected, text)| selected && text == yes)
}

/// Whether Claude is asking "Switch model?" at all.
pub fn claude_confirm_showing(screen: &str) -> bool {
    screen.lines().any(|l| l.trim() == "Switch model?")
}

/// Codex's reasoning step for `label`, showing.
pub fn codex_effort_showing(screen: &str, label: &str) -> bool {
    let want = format!("Select Reasoning Level for {label}");
    screen.lines().any(|l| l.trim() == want)
}

/// OpenCode's picker, showing: the line after its title is the search.
pub fn opencode_picker_showing(screen: &str) -> bool {
    opencode_title(screen).is_some()
}

fn opencode_title(screen: &str) -> Option<usize> {
    screen.lines().collect::<Vec<_>>().iter().rposition(|l| {
        let t = l.trim();
        t.starts_with("Select model") && t.ends_with("esc")
    })
}

/// The rows OpenCode's picker leaves under its search line after a filter was typed:
/// each row's name (and the provider to its right). `●` marks the current model.
pub fn opencode_filtered(screen: &str) -> Vec<String> {
    let lines: Vec<&str> = screen.lines().collect();
    let Some(title) = opencode_title(screen) else {
        return Vec::new();
    };
    // The first line after the title is the search; the rows follow it.
    lines[title + 1..]
        .iter()
        .map(|l| l.trim())
        .filter(|l| !l.is_empty())
        .skip(1)
        .take_while(|l| !l.starts_with("Connect provider"))
        .map(|l| {
            split_columns(l.trim_start_matches('●').trim())
                .0
                .to_string()
        })
        .collect()
}

/// `opencode models --verbose`: `provider/model` lines, each followed by its JSON
/// (with the `name` the picker shows).
pub fn opencode_models(verbose: &str) -> Vec<ModelRow> {
    let mut rows = Vec::new();
    let mut lines = verbose.lines().peekable();
    while let Some(line) = lines.next() {
        let id = line.trim();
        if id.is_empty() || id.starts_with('{') || !id.contains('/') || id.contains(' ') {
            continue;
        }
        let mut json = String::new();
        while let Some(next) = lines.peek() {
            if json.is_empty() && !next.trim_start().starts_with('{') {
                break;
            }
            json.push_str(lines.next().unwrap_or_default());
            json.push('\n');
            if serde_json::from_str::<serde_json::Value>(&json).is_ok() {
                break;
            }
        }
        let meta: serde_json::Value = serde_json::from_str(&json).unwrap_or_default();
        let name = meta["name"].as_str().unwrap_or(id).to_string();
        rows.push(ModelRow {
            id: id.to_string(),
            label: name,
            note: meta["providerID"].as_str().unwrap_or_default().to_string(),
            current: false,
        });
    }
    rows
}

#[cfg(test)]
mod tests {
    use super::*;

    fn screen(rel: &str) -> String {
        let p = format!("{}/../../../fixtures/{rel}", env!("CARGO_MANIFEST_DIR"));
        std::fs::read_to_string(p).unwrap()
    }

    #[test]
    fn claude_picker_rows_with_current_and_selected() {
        let p = parse_picker(
            AgentKind::Claude,
            &screen("claude/model-picker/01-picker.txt"),
        )
        .unwrap();
        let labels: Vec<&str> = p.rows.iter().map(|r| r.label.as_str()).collect();
        assert_eq!(
            labels,
            [
                "Default (recommended)",
                "Opus 5.5",
                "Fable 5.2",
                "Sonnet 5.5",
                "Haiku 5.5"
            ]
        );
        assert_eq!(p.selected, Some(1));
        assert!(p.rows[1].current && !p.rows[0].current);
        assert_eq!(p.rows[3].note, "Most efficient for simpler tasks");
        let moved = parse_picker(
            AgentKind::Claude,
            &screen("claude/model-picker/02-moved.txt"),
        )
        .unwrap();
        assert_eq!(moved.selected, Some(3));
    }

    #[test]
    fn claude_asks_before_switching_a_conversation() {
        let s = screen("claude/model-picker/03-confirm.txt");
        assert!(claude_confirm_showing(&s));
        assert!(claude_confirm_selected(&s, "Sonnet 5.5"));
        assert!(!claude_confirm_selected(&s, "Haiku 5.5"));
        let done = screen("claude/model-picker/04-switched.txt");
        assert!(parse_picker(AgentKind::Claude, &done).is_none() || !claude_confirm_showing(&done));
    }

    #[test]
    fn codex_picker_rows_then_its_reasoning_step() {
        let p = parse_picker(AgentKind::Codex, &screen("codex/model-picker/01-model.txt")).unwrap();
        assert_eq!(p.rows.len(), 8);
        assert_eq!(p.rows[0].label, "GPT-6.2-Sol");
        assert_eq!(p.rows[1].label, "GPT-6.2-Astra");
        assert!(p.rows[1].current);
        assert_eq!(p.selected, Some(1));
        assert!(codex_effort_showing(
            &screen("codex/model-picker/03-effort-other.txt"),
            "GPT-6.2-Sol"
        ));
        // The footer's "Select model" is no picker.
        assert!(parse_picker(
            AgentKind::Codex,
            &screen("codex/model-picker/04-switched.txt")
        )
        .is_none());
    }

    #[test]
    fn opencode_filtered_picker_leaves_one_row() {
        let s = screen("opencode/model-picker/02-filtered.txt");
        assert!(opencode_picker_showing(&s));
        assert_eq!(opencode_filtered(&s), ["qwen/qwen3.8-27b (40k, local)"]);
        assert!(opencode_picker_showing(&screen(
            "opencode/model-picker/01-picker.txt"
        )));
        assert!(!opencode_picker_showing(&screen(
            "opencode/model-picker/03-switched.txt"
        )));
    }

    #[test]
    fn opencode_models_reads_ids_and_names() {
        let rows = opencode_models(&screen("opencode/model-picker/models-verbose.txt"));
        assert_eq!(rows.len(), 13);
        assert_eq!(
            (rows[0].id.as_str(), rows[0].label.as_str()),
            ("opencode/big-pickle", "Big Pickle")
        );
        let local = rows
            .iter()
            .find(|r| r.id == "local/qwen/qwen3.8-27b")
            .unwrap();
        assert_eq!(local.note, "local");
    }
}
