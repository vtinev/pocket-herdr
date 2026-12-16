//! Antigravity (agy): the trust screen, a shell command's or a file write's permission and its
//! built-in question tool. Each ends with a footer of keys, then a line `esc to cancel` that shares a row
//! with the status bar; the footer at the bottom of the screen is what tells a live prompt from
//! the same text printed in tool output. Every answer is cursor moves then Enter: a digit would
//! select at once, with nothing to confirm.

use super::{keys_to, norm, parse_option, MultiState, Parsed, ParsedChoice};
use crate::{AskKind, Risk};

const TRUST_NAV: &str = "↑/↓ Navigate · enter Confirm";
const SHELL_NAV: &str = "↑/↓ Navigate · tab Amend · ctrl+g edit/expand command";
// A file write: the cursor off the first row adds "tab Amend".
const WRITE_NAV: &str = "↑/↓ Navigate · f full diff";
const WRITE_NAV_AMEND: &str = "↑/↓ Navigate · tab Amend · f full diff";
const AT_DESK: &str = "Answer it at the desk";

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
        WRITE_NAV | WRITE_NAV_AMEND if esc_row => file_write(lines, footer),
        _ if esc_row => question(lines, footer, question_footer(&nav)?),
        _ => None,
    }
}

/// The question tool's footer, a closed set of key hints: `↑/↓ Navigate`, then `space Toggle`
/// (multi-select), `← Back` / `→ Next` (several questions in one call), one `enter ...`, then
/// `esc Skip`. Whether it is a multi-select.
fn question_footer(nav: &str) -> Option<bool> {
    let parts: Vec<&str> = nav.split(" · ").collect();
    let [first, middle @ .., last] = parts.as_slice() else {
        return None;
    };
    const MIDDLE: [&str; 7] = [
        "space Toggle",
        "← Back",
        "→ Next",
        "enter Select",
        "enter Submit",
        "enter Submit All",
        // With the cursor on the last row (Write-in) Enter opens a text field.
        "enter Write-in",
    ];
    let enters = middle.iter().filter(|p| p.starts_with("enter ")).count();
    (*first == "↑/↓ Navigate"
        && *last == "esc Skip"
        && enters == 1
        && middle.iter().all(|p| MIDDLE.contains(p)))
    .then(|| middle.contains(&"space Toggle"))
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
    let risk = Some(super::risk::classify_rows(&command));
    Some(Parsed {
        kind: AskKind::Permission,
        subject: "Run this command?".to_string(),
        command: Some(command),
        choices,
        box_lines: lines[req..=rows.last]
            .iter()
            .map(|l| l.to_string())
            .collect(),
        risk,
        cursor_on: Some(rows.cursor.to_string()),
        multi: None,
        tabs: vec![],
        tab: None,
        opener: None,
        follows: false,
    })
}

/// A file write in the default mode (captured: a new file): a title (`Create file`) over a rule,
/// the path with its line counts, the diff, "Allow creation of this file?" and numbered rows.
/// The path is the command, as for Claude's and Codex's edits; a diff too tall for the read
/// window pushes the title off it and gets no card.
fn file_write(lines: &[&str], footer: usize) -> Option<Parsed> {
    let rows = rows_above(lines, footer)?;
    let ask_line = rows.first.checked_sub(1)?;
    let ask = lines[ask_line].trim();
    if !(ask.starts_with("Allow ") && ask.ends_with(" this file?"))
        || lines[ask_line].starts_with(' ')
    {
        return None;
    }
    let rule = lines[..ask_line]
        .iter()
        .rposition(|l| l.starts_with("────"))?;
    let title = rule.checked_sub(1)?;
    // The title and the path are flush left; the same words in tool output are indented.
    if lines[title].trim().is_empty() || lines[title].starts_with(' ') {
        return None;
    }
    let path_row = (rule + 1..ask_line).find(|&i| !lines[i].trim().is_empty())?;
    let path = lines[path_row].split("  ").next()?.trim();
    if !path.starts_with('/') || lines[path_row].starts_with(' ') {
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
        subject: ask.to_string(),
        command: Some(path.to_string()),
        choices,
        box_lines: lines[title..=rows.last]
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
    let folder = super::paragraph_after(lines, head, first)?;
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
    let (k, n) = counter.split_once('/')?;
    let (k, n): (u32, u32) = (k.parse().ok()?, n.parse().ok()?);
    if k == 0 || k > n {
        return None;
    }
    // Several questions in one call come one at a time: Enter on a row answers this one and
    // shows the next (the last one's Enter submits them all). A multi-select among them was
    // never captured: shown, answered at the desk.
    let at_desk = multi && n > 1;
    if lines[head + 1..rows.first]
        .iter()
        .any(|l| !l.trim().is_empty())
    {
        return None;
    }
    let mut boxes = Vec::new();
    let mut labels = Vec::new();
    for (_, label) in &rows.items {
        // Back on an answered question, its answer is marked `✓`.
        let label = label.strip_prefix("✓ ").unwrap_or(label);
        let (state, label) = match label
            .strip_prefix("[ ] ")
            .map(|l| (Some(false), l))
            .or_else(|| label.strip_prefix("[x] ").map(|l| (Some(true), l)))
        {
            Some(x) => x,
            None => (None, label),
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
        .map(|l| l.replace("[x]", "[ ]").replace("✓ ", ""))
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
        follows: k < n && !at_desk,
    })
}
