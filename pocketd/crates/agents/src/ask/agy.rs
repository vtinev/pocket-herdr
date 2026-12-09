//! Antigravity (agy): the trust screen, a shell command's permission and its built-in
//! question tool. Each ends with a footer of keys, then a line `esc to cancel` that shares a row
//! with the status bar; the footer at the bottom of the screen is what tells a live prompt from
//! the same text printed in tool output. Every answer is cursor moves then Enter: a digit would
//! select at once, with nothing to confirm.

use super::{keys_to, parse_option, MultiState, Parsed, ParsedChoice};
use crate::{AskKind, Risk};

const TRUST_NAV: &str = "↑/↓ Navigate · enter Confirm";
const SHELL_NAV: &str = "↑/↓ Navigate · tab Amend · ctrl+g edit/expand command";
const SINGLE_NAV: &str = "↑/↓ Navigate · enter Select · esc Skip";
const MULTI_NAV: &str = "↑/↓ Navigate · space Toggle · enter Submit · esc Skip";
// With the cursor on the last row (Write-in) Enter opens a text field, and the footer says so.
const SINGLE_NAV_WRITE_IN: &str = "↑/↓ Navigate · enter Write-in · esc Skip";
const MULTI_NAV_WRITE_IN: &str = "↑/↓ Navigate · space Toggle · enter Write-in · esc Skip";
const AT_DESK: &str = "Answer it at the desk";

fn norm(line: &str) -> String {
    line.split_whitespace().collect::<Vec<_>>().join(" ")
}

pub(super) fn parse(lines: &[&str]) -> Option<Parsed> {
    let last = lines.iter().rposition(|l| !l.trim().is_empty())?;
    // The bottom row is `esc to cancel` or the status bar (a label far to the right); the keys
    // footer is the row above it.
    let esc_row = lines[last].trim_start().starts_with("esc to cancel");
    let status_row = lines[last].starts_with(' ') && lines[last].trim_start().contains(" · ");
    let footer = if esc_row || status_row {
        lines[..last].iter().rposition(|l| !l.trim().is_empty())?
    } else {
        last
    };
    let nav = norm(lines[footer]);
    match nav.as_str() {
        TRUST_NAV if !esc_row => trust(lines, footer),
        SHELL_NAV if esc_row => shell(lines, footer),
        SINGLE_NAV | SINGLE_NAV_WRITE_IN if esc_row => question(lines, footer, false),
        MULTI_NAV | MULTI_NAV_WRITE_IN if esc_row => question(lines, footer, true),
        _ => None,
    }
}

/// The numbered rows right above `footer` (blank lines allowed between): from `first` to
/// the last one, and the cursor row. Rows 1, 2, ... in order, one cursor.
struct Rows {
    first: usize,
    last: usize,
    items: Vec<(u32, String)>,
    cursor: usize,
}

fn rows_above(lines: &[&str], footer: usize) -> Option<Rows> {
    let mut end = footer.checked_sub(1)?;
    while lines[end].trim().is_empty() {
        end = end.checked_sub(1)?;
    }
    let mut start = end;
    while start > 0 && parse_option(lines[start - 1]).is_some() {
        start -= 1;
    }
    let mut items = Vec::new();
    let mut cursor = None;
    for (i, line) in lines[start..=end].iter().enumerate() {
        let (on, number, label) = parse_option(line)?;
        if number as usize != i + 1 {
            return None;
        }
        if on {
            if cursor.is_some() {
                return None;
            }
            cursor = Some(i + 1);
        }
        items.push((number, label));
    }
    (items.len() >= 2).then_some(Rows {
        first: start,
        last: end,
        items,
        cursor: cursor?,
    })
}

fn shell(lines: &[&str], footer: usize) -> Option<Parsed> {
    let rows = rows_above(lines, footer)?;
    let ask_line = lines[..rows.first]
        .iter()
        .rposition(|l| l.trim() == "Run this command?")?;
    let req = lines[..ask_line]
        .iter()
        .rposition(|l| l.trim() == "Requesting permission for:")?;
    let command = lines[req + 1..ask_line]
        .iter()
        .map(|l| l.trim())
        .filter(|l| !l.is_empty())
        .collect::<Vec<_>>()
        .join("\n");
    if command.is_empty()
        || lines[ask_line + 1..rows.first]
            .iter()
            .any(|l| !l.trim().is_empty())
    {
        return None;
    }
    let choices = rows
        .items
        .iter()
        .map(|(n, label)| {
            ParsedChoice::new(
                n.to_string(),
                label.clone(),
                keys_to(rows.cursor, *n as usize),
            )
        })
        .collect();
    Some(Parsed {
        kind: AskKind::Permission,
        subject: "Run this command?".to_string(),
        command: Some(command),
        choices,
        box_lines: lines[req..=rows.last]
            .iter()
            .map(|l| l.to_string())
            .collect(),
        risk: None,
        cursor_on: Some(rows.cursor.to_string()),
        multi: None,
        tabs: vec![],
        tab: None,
        opener: None,
        follows: false,
    })
}

/// The folder-trust screen of a fresh session: two unnumbered rows, the cursor `>` on one.
fn trust(lines: &[&str], footer: usize) -> Option<Parsed> {
    let mut second = footer.checked_sub(1)?;
    while lines[second].trim().is_empty() {
        second = second.checked_sub(1)?;
    }
    let first = second.checked_sub(1)?;
    let row = |i: usize| {
        lines[i]
            .trim_start()
            .trim_start_matches('>')
            .trim()
            .to_string()
    };
    let (a, b) = (row(first), row(second));
    if a != "Yes, I trust this folder" || b != "No, exit" {
        return None;
    }
    let head = lines[..first]
        .iter()
        .rposition(|l| l.trim() == "Accessing workspace:")?;
    let folder = lines[head + 1..first]
        .iter()
        .map(|l| l.trim())
        .find(|l| !l.is_empty())?
        .to_string();
    let cursor = [first, second]
        .iter()
        .position(|&i| lines[i].trim_start().starts_with('>'))?
        + 1;
    let choices = vec![
        ParsedChoice::new("1".into(), a, keys_to(cursor, 1)),
        ParsedChoice::new("2".into(), b, keys_to(cursor, 2)),
    ];
    Some(Parsed {
        kind: AskKind::Permission,
        subject: folder,
        command: None,
        choices,
        box_lines: lines[head..=second].iter().map(|l| l.to_string()).collect(),
        // Trusting lets the agent read, edit and run things there.
        risk: Some(Risk::High),
        cursor_on: Some(cursor.to_string()),
        multi: None,
        tabs: vec![],
        tab: None,
        opener: None,
        follows: false,
    })
}

/// The built-in question tool: "Question 1/1: <text>" and numbered options, with `[ ]`/`[x]`
/// boxes when several may be ticked. Space toggles; Enter submits from any row (there is no
/// Submit row). The last row, "Write-in...", needs typing and is left to the desk.
fn question(lines: &[&str], footer: usize, multi: bool) -> Option<Parsed> {
    let rows = rows_above(lines, footer)?;
    let head = lines[..rows.first]
        .iter()
        .rposition(|l| l.trim_start().starts_with("Question "))?;
    let title = lines[head].trim();
    let (counter, text) = title["Question ".len()..].split_once(": ")?;
    // Several questions in one call were never captured: shown, answered at the desk.
    let at_desk = counter != "1/1";
    if lines[head + 1..rows.first]
        .iter()
        .any(|l| !l.trim().is_empty())
    {
        return None;
    }
    let mut boxes = Vec::new();
    let mut labels = Vec::new();
    for (_, label) in &rows.items {
        let (state, label) = match label
            .strip_prefix("[ ] ")
            .map(|l| (Some(false), l))
            .or_else(|| label.strip_prefix("[x] ").map(|l| (Some(true), l)))
        {
            Some(x) => x,
            None => (None, label.as_str()),
        };
        boxes.push(state);
        labels.push(label.trim().to_string());
    }
    // The last row is always the write-in one, whatever it reads (typed text replaces its
    // label): never offered, never ticked by the phone.
    let offered = labels.len() - 1;
    // Multi has a box on every offered row; single has none on any row.
    let ok = if multi {
        boxes[..offered].iter().all(Option::is_some)
    } else {
        boxes.iter().all(Option::is_none)
    };
    if !ok || offered == 0 {
        return None;
    }
    let choices = (0..offered)
        .map(|i| {
            let n = i + 1;
            let keys = if multi || at_desk {
                Vec::new()
            } else {
                keys_to(rows.cursor, n)
            };
            let mut c = ParsedChoice::new(n.to_string(), labels[i].clone(), keys);
            c.checked = boxes[i] == Some(true);
            if at_desk {
                c.unavailable = Some(AT_DESK.to_string());
            }
            c
        })
        .collect();
    let state = (multi && !at_desk).then(|| MultiState {
        rows: boxes.iter().map(|b| *b == Some(true)).collect(),
        cursor: rows.cursor,
        has_submit: false,
    });
    // The ticks and the cursor change as the person answers; the question does not.
    let box_lines = lines[head..=rows.last]
        .iter()
        .map(|l| l.replace("[x]", "[ ]"))
        .collect();
    Some(Parsed {
        kind: AskKind::Question,
        subject: text.trim().to_string(),
        command: None,
        choices,
        box_lines,
        risk: Some(Risk::Normal),
        cursor_on: Some(rows.cursor.to_string()),
        multi: state,
        tabs: vec![],
        tab: None,
        opener: None,
        follows: false,
    })
}
