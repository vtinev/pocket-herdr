//! Claude Code's approval box: a rule, a header, the command or file between dashed rules,
//! the question, then numbered options with a cursor on one of them.

use super::{
    cursor_row, find_options, keys_to, nearest_above, parse_option, MultiState, Parsed,
    ParsedChoice, CURSORS,
};
use crate::{AskKind, Risk};

pub(super) fn parse(lines: &[&str]) -> Option<Parsed> {
    // The strict footers first: a question without descriptions has consecutive numbered
    // rows and would otherwise pass for an approval.
    parse_question(lines)
        .or_else(|| parse_trust(lines))
        .or_else(|| parse_approval(lines))
}

const TRUST_ROWS: [&str; 2] = ["No, exit", "Yes, I trust this folder"];
const TRUST_FOOTER: &str = "Enter to confirm · Esc to cancel";

/// The folder-trust screen of a fresh session: no numbers, the cursor on one of two rows and
/// Enter confirming it. It is the whole bottom of the screen: the two rows on consecutive
/// lines, the footer after them and nothing below it, so that its text printed inside tool
/// output, with anything following, is not taken for it.
///
/// "No, exit" is Esc, which does not depend on where the cursor is when the key lands (hc
/// presses keys after a quiet moment). "Yes" moves the cursor then Enter; the caller checks
/// the cursor between the two, using `cursor_on`.
/// Trusting lets the agent read, edit and run things there, so the ask is always high risk.
fn parse_trust(lines: &[&str]) -> Option<Parsed> {
    let footer = lines.len().checked_sub(1)?;
    // The case of the footer's wording differs between versions.
    if !lines[footer].trim().eq_ignore_ascii_case(TRUST_FOOTER) {
        return None;
    }
    let row_text = |i: usize| lines[i].trim_start().trim_start_matches(CURSORS).trim();
    let mut second = footer.checked_sub(1)?;
    while lines[second].trim().is_empty() {
        second = second.checked_sub(1)?;
    }
    let first = second.checked_sub(1)?;
    if row_text(first) != TRUST_ROWS[0] || row_text(second) != TRUST_ROWS[1] {
        return None;
    }
    // The heading changed in Claude Code 2.1.353; both are still out there.
    let head = lines[..first]
        .iter()
        .rposition(|l| matches!(l.trim(), "Accessing workspace:" | "Trust this folder?"))?;
    let folder = super::paragraph_after(lines, head, first)?;
    let cursor = [first, second]
        .iter()
        .position(|&i| lines[i].trim_start().starts_with(CURSORS))?;
    let choices = vec![
        ParsedChoice::new(
            "1".to_string(),
            TRUST_ROWS[0].to_string(),
            vec!["esc".to_string()],
        ),
        ParsedChoice::new(
            "2".to_string(),
            TRUST_ROWS[1].to_string(),
            if cursor == 0 {
                vec!["down".to_string(), "enter".to_string()]
            } else {
                vec!["enter".to_string()]
            },
        ),
    ];
    Some(Parsed {
        kind: AskKind::Permission,
        subject: folder,
        command: None,
        choices,
        box_lines: lines[head..=footer].iter().map(|l| l.to_string()).collect(),
        risk: Some(Risk::High),
        cursor_on: Some((cursor + 1).to_string()),
        multi: None,
        tabs: vec![],
        tab: None,
        opener: None,
        follows: false,
    })
}

/// The footers of an AskUserQuestion screen, lower-cased (the wording's case differs between
/// versions): one question, a multi-select with the cursor on an option, a multi-select with
/// it on Submit (or on Next, behind tabs), and the two footers of a call with several
/// questions behind tabs: a single-choice tab and a multi-select tab.
const QUESTION_FOOTERS: [&str; 5] = [
    "↑/↓ to navigate · enter to select · esc to cancel",
    "↑/↓ to navigate · space to toggle · esc to cancel",
    CONFIRM_FOOTER,
    "↑/↓ to navigate · ←/→ to switch · enter to select · esc to cancel",
    "↑/↓ to navigate · ←/→ to switch · space to toggle · esc to cancel",
];
const CONFIRM_FOOTER: &str = "↑/↓ to navigate · enter to confirm · esc to cancel";
const SWITCH: &str = "←/→ to switch";
/// How every approval footer ends, lower-cased.
const APPROVAL_FOOTER_END: &str = "esc to cancel";
const TYPE_ELSE: &str = "Type something else";
const REVIEW_SUBMIT: &str = "Submit answers";
const TICKED: &str = "[✔] ";
const UNTICKED: &str = "[ ] ";

fn is_question_footer(line: &str) -> bool {
    QUESTION_FOOTERS.contains(&line.trim().to_lowercase().as_str())
}

/// One numbered row of the question, before it becomes a choice.
struct Row {
    number: u32,
    label: String,
    detail: Vec<String>,
    /// The box of a multi-select row; `None` for a single-select one.
    checked: Option<bool>,
}

/// Claude's AskUserQuestion: a rule, "Ask · <header>" (or a tab bar when a call asks several
/// questions), the question, numbered options each with a description line, then the footer
/// as the last line of the screen. The footer being last is what tells it from the same text
/// printed in tool output.
///
/// A single question is answered with arrows then Enter, relative to the cursor the screen
/// shows now; the caller checks the cursor before Enter (`cursor_on`). A multi-select one has
/// boxes (`[ ]`, `[✔]`) and a Submit row after the last option: it is answered with a set
/// (`multi` carries the boxes and the cursor for the walk). A tab bar shows which questions are
/// done (✔); the page is the first one not done, and when all are the review page, whose
/// "Submit answers" row sends them. "Type something else" needs typing, so it is left out.
fn parse_question(lines: &[&str]) -> Option<Parsed> {
    let footer = lines.iter().rposition(|l| !l.trim().is_empty())?;
    if !is_question_footer(lines[footer]) {
        return None;
    }
    let footer_text = lines[footer].trim().to_lowercase();
    let head = lines[..footer].iter().rposition(|l| {
        let t = l.trim();
        t.starts_with("Ask · ") || (t.starts_with("Ask  ") && t.ends_with("Submit"))
    })?;
    let header = lines[head].trim();
    let tabbed = !header.starts_with("Ask · ");
    // The footer says what the header says; only the cursor on a tab's Next row shows the
    // footer without the tab switch.
    if footer_text.contains(SWITCH) != tabbed && !(tabbed && footer_text == CONFIRM_FOOTER) {
        return None;
    }
    // The box opens with a rule just above the header.
    if !head.checked_sub(1).is_some_and(|i| is_rule(lines[i], '─')) {
        return None;
    }
    let tab_marks: Vec<&str> = if tabbed {
        header["Ask".len()..]
            .split("  ")
            .map(str::trim)
            .filter(|t| !t.is_empty())
            .collect()
    } else {
        Vec::new()
    };
    let tabs: Vec<String> = tab_marks
        .iter()
        .map(|t| t.trim_end_matches('✔').trim().to_string())
        .collect();

    let mut question: Vec<&str> = Vec::new();
    let mut rows: Vec<Row> = Vec::new();
    let mut cursor: Option<usize> = None;
    let mut submit_row = false;
    let mut ended = false;
    for line in &lines[head + 1..footer] {
        let t = line.trim();
        let bare = t.trim_start_matches(CURSORS).trim();
        if t.is_empty() {
            ended |= !rows.is_empty();
        } else if ended {
            // Anything after the option block but the footer is not this prompt.
            return None;
        } else if let Some((on, number, label)) = parse_option(line) {
            if number as usize != rows.len() + 1 {
                return None;
            }
            if on {
                if cursor.is_some() {
                    return None;
                }
                cursor = Some(number as usize);
            }
            let (checked, label) = match label
                .strip_prefix(UNTICKED)
                .map(|l| (false, l))
                .or_else(|| label.strip_prefix(TICKED).map(|l| (true, l)))
            {
                Some((c, l)) => (Some(c), l.trim().to_string()),
                None => (None, label),
            };
            rows.push(Row {
                number,
                label,
                detail: Vec::new(),
                checked,
            });
        } else if (bare == "Submit" || (tabbed && bare == "Next"))
            && rows.first().is_some_and(|r| r.checked.is_some())
        {
            if cursor.is_some() && t.starts_with(CURSORS) {
                return None;
            }
            if t.starts_with(CURSORS) {
                cursor = Some(rows.len() + 1);
            }
            submit_row = true;
            ended = true;
        } else if let Some(last) = rows.last_mut() {
            last.detail.push(t.to_string());
        } else {
            // A long question wraps over several lines before the first option, with a quote
            // bar down its left side (Claude 2.1.347): the bar is not part of the question.
            question.push(t.strip_prefix('│').map_or(t, str::trim));
        }
    }
    let cursor = cursor?;
    let first = rows.first()?;
    let multi = first.checked.is_some();
    if rows.iter().any(|r| r.checked.is_some() != multi) || multi != submit_row {
        return None;
    }
    // The review page lists the answers where a question would be.
    let review = tabbed && !multi && first.label == REVIEW_SUBMIT;
    let (subject, command) = if review {
        (
            "Review your answers".to_string(),
            Some(question.join("\n")).filter(|c| !c.is_empty()),
        )
    } else if question.is_empty() {
        return None;
    } else {
        (question.join(" "), None)
    };
    // The page is the first question not done (✔), the review page when all are. A tick marks
    // a multi-select tab done before its Next, so all done but no review is the last question.
    let tab = (!tabs.is_empty()).then(|| {
        let questions = tab_marks.len().saturating_sub(1);
        if review {
            tabs[questions].clone()
        } else {
            let open = tab_marks[..questions]
                .iter()
                .position(|t| !t.ends_with('✔'))
                .unwrap_or(questions.saturating_sub(1));
            tabs[open].clone()
        }
    });
    let state = multi.then(|| MultiState {
        rows: rows.iter().map(|r| r.checked == Some(true)).collect(),
        cursor,
        has_submit: true,
    });
    let mut choices = Vec::new();
    for row in rows {
        if row.label == TYPE_ELSE {
            continue;
        }
        let keys = if multi {
            Vec::new()
        } else {
            let number = row.number as usize;
            let (dir, n) = if number >= cursor {
                ("down", number - cursor)
            } else {
                ("up", cursor - number)
            };
            let mut keys = vec![dir.to_string(); n];
            keys.push("enter".to_string());
            keys
        };
        let mut choice = ParsedChoice::new(row.number.to_string(), row.label, keys);
        if !row.detail.is_empty() {
            choice.detail = Some(row.detail.join(" "));
        }
        choice.checked = row.checked == Some(true);
        choices.push(choice);
    }
    if choices.is_empty() {
        return None;
    }
    // The ticks, the tab marks and the footer change as the person answers; the question
    // does not.
    let box_lines = lines[head..footer]
        .iter()
        .enumerate()
        .map(|(i, l)| {
            let l = l.replace(TICKED, UNTICKED);
            if i == 0 && tabbed {
                l.replace(" ✔", "")
            } else {
                l
            }
        })
        .collect();
    Some(Parsed {
        kind: AskKind::Question,
        subject,
        command,
        choices,
        box_lines,
        risk: Some(Risk::Normal),
        cursor_on: Some(cursor.to_string()),
        multi: state,
        tabs,
        tab,
        opener: None,
        follows: false,
    })
}

/// Claude's approval box: numbered options with a cursor, then its footer ("… Esc to cancel")
/// as the last line of the screen, with nothing but blank lines between. A numbered list
/// anywhere else (the person's own message, an approval quoted in tool output) is not one.
///
/// Answered with arrows then Enter, relative to the cursor the screen shows now, never a
/// digit (a digit selects at once, wherever the cursor is); the caller checks the cursor
/// before Enter (`cursor_on`).
fn parse_approval(lines: &[&str]) -> Option<Parsed> {
    let footer = lines.iter().rposition(|l| !l.trim().is_empty())?;
    let foot = lines[footer].trim().to_lowercase();
    // A question's footer means the question parser had its say; it is never an approval.
    if is_question_footer(lines[footer]) || !foot.ends_with(APPROVAL_FOOTER_END) {
        return None;
    }
    let (first, last, options) = find_options(&lines[..footer])?;
    if lines[last + 1..footer].iter().any(|l| !l.trim().is_empty()) {
        return None;
    }
    let start = lines[..first]
        .iter()
        .rposition(|l| is_rule(l, '─'))
        .unwrap_or(first.saturating_sub(10));
    let command = command_of(&lines[start..first]);
    let cursor = cursor_row(&options)?;
    let choices = options
        .into_iter()
        .map(|o| {
            let label = o
                .label
                .split(" · ")
                .next()
                .unwrap_or(&o.label)
                .trim()
                .to_string();
            let keys = keys_to(cursor, o.number as usize);
            ParsedChoice::new(o.number.to_string(), label, keys)
        })
        .collect();
    let risk = command.as_deref().map(super::risk::classify_rows);
    Some(Parsed {
        kind: AskKind::Permission,
        subject: nearest_above(lines, first)?,
        command,
        choices,
        box_lines: lines[start..=last].iter().map(|l| l.to_string()).collect(),
        risk,
        cursor_on: Some(cursor.to_string()),
        multi: None,
        tabs: vec![],
        tab: None,
        opener: None,
        follows: false,
    })
}

fn is_rule(line: &str, c: char) -> bool {
    let t = line.trim();
    t.chars().count() >= 10 && t.chars().all(|x| x == c)
}

/// A Bash box shows the command between two dashed rules; other boxes name a file under
/// their header ("Create file", "hello.txt").
fn command_of(box_top: &[&str]) -> Option<String> {
    let mut body = box_top.iter().skip(1).filter(|l| !l.trim().is_empty());
    let header = body.next()?.trim();
    if header.contains("Bash") {
        let dashed: Vec<usize> = box_top
            .iter()
            .enumerate()
            .filter(|(_, l)| is_rule(l, '╌'))
            .map(|(i, _)| i)
            .collect();
        if let [a, b, ..] = dashed[..] {
            let cmd = box_top[a + 1..b]
                .iter()
                .map(|l| l.trim())
                .collect::<Vec<_>>()
                .join("\n");
            return Some(cmd.trim().to_string()).filter(|c| !c.is_empty());
        }
        return None;
    }
    body.next().map(|l| l.trim().to_string())
}
