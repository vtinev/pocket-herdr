//! Claude Code's approval box: a rule, a header, the command or file between dashed rules,
//! the question, then numbered options with a cursor on one of them.

use super::{find_options, nearest_above, parse_option, Parsed, ParsedChoice, CURSORS};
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
    if lines[footer].trim() != TRUST_FOOTER {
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
    })
}

const QUESTION_FOOTER: &str = "↑/↓ to navigate · Enter to select · Esc to cancel";
/// The footers of the question screens the phone cannot answer: toggling several options, or
/// several questions behind tabs. Both need more than arrows and Enter, so they are shown and
/// answered at the desk instead of guessing at keys.
const QUESTION_FOOTERS_AT_DESK: [&str; 2] = [
    "↑/↓ to navigate · Space to toggle · Esc to cancel",
    "↑/↓ to navigate · ←/→ to switch · Enter to select · Esc to cancel",
];
const AT_DESK: &str = "Answer it at the desk";
const TYPE_ELSE: &str = "Type something else";

/// Claude's AskUserQuestion: a rule, "Ask · <header>", the question, numbered options each
/// with a description line, then the footer as the last line of the screen. The footer being
/// last is what tells it from the same text printed in tool output.
///
/// A single question is answered with arrows then Enter, relative to the cursor the screen
/// shows now; the caller checks the cursor before Enter (`cursor_on`). "Type something else"
/// needs typing, so it is left out. A multi-select question and a several-question call show
/// the question and options but every choice is unavailable ("Answer it at the desk").
fn parse_question(lines: &[&str]) -> Option<Parsed> {
    let footer = lines.iter().rposition(|l| !l.trim().is_empty())?;
    let footer_text = lines[footer].trim();
    let at_desk = QUESTION_FOOTERS_AT_DESK.contains(&footer_text);
    if footer_text != QUESTION_FOOTER && !at_desk {
        return None;
    }
    let head = lines[..footer].iter().rposition(|l| {
        let t = l.trim();
        t.starts_with("Ask · ") || (t.starts_with("Ask  ") && t.ends_with("Submit"))
    })?;
    // The box opens with a rule just above the header.
    if !head.checked_sub(1).is_some_and(|i| is_rule(lines[i], '─')) {
        return None;
    }
    let mut question: Vec<&str> = Vec::new();
    let mut options: Vec<(u32, String, Vec<String>)> = Vec::new();
    let mut cursor = None;
    let mut ended = false;
    for line in &lines[head + 1..footer] {
        let t = line.trim();
        if t.is_empty() {
            ended |= !options.is_empty();
        } else if ended {
            // Anything after the option block but the footer is not this prompt.
            return None;
        } else if let Some((on, number, label)) = parse_option(line) {
            if number as usize != options.len() + 1 {
                return None;
            }
            if on {
                if cursor.is_some() {
                    return None;
                }
                cursor = Some(number);
            }
            options.push((number, label, Vec::new()));
        } else if t == "Submit" {
            ended = true;
        } else if let Some(last) = options.last_mut() {
            last.2.push(t.to_string());
        } else {
            // A long question wraps over several lines before the first option.
            question.push(t);
        }
    }
    if question.is_empty() {
        return None;
    }
    let question = question.join(" ");
    let cursor = cursor?;
    let mut choices = Vec::new();
    for (number, label, detail) in options {
        let label = label
            .strip_prefix("[ ] ")
            .or_else(|| label.strip_prefix("[x] "))
            .or_else(|| label.strip_prefix("[✔] "))
            .unwrap_or(&label)
            .trim()
            .to_string();
        if label == TYPE_ELSE {
            continue;
        }
        let keys = if at_desk {
            Vec::new()
        } else {
            let (dir, n) = if number >= cursor {
                ("down", number - cursor)
            } else {
                ("up", cursor - number)
            };
            let mut keys = vec![dir.to_string(); n as usize];
            keys.push("enter".to_string());
            keys
        };
        let mut choice = ParsedChoice::new(number.to_string(), label, keys);
        if !detail.is_empty() {
            choice.detail = Some(detail.join(" "));
        }
        if at_desk {
            choice.unavailable = Some(AT_DESK.to_string());
        }
        choices.push(choice);
    }
    if choices.is_empty() {
        return None;
    }
    Some(Parsed {
        kind: AskKind::Question,
        subject: question,
        command: None,
        choices,
        box_lines: lines[head..=footer].iter().map(|l| l.to_string()).collect(),
        risk: Some(Risk::Normal),
        cursor_on: Some(cursor.to_string()),
    })
}

fn parse_approval(lines: &[&str]) -> Option<Parsed> {
    // A question's footer means the question parser had its say; it is never an approval.
    let last = lines.iter().rev().find(|l| !l.trim().is_empty())?.trim();
    if last == QUESTION_FOOTER || QUESTION_FOOTERS_AT_DESK.contains(&last) {
        return None;
    }
    let (first, last, options) = find_options(lines)?;
    let start = lines[..first]
        .iter()
        .rposition(|l| is_rule(l, '─'))
        .unwrap_or(first.saturating_sub(10));
    let command = command_of(&lines[start..first]);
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
            ParsedChoice::new(o.number.to_string(), label, vec![o.number.to_string()])
        })
        .collect();
    Some(Parsed {
        kind: AskKind::Permission,
        subject: nearest_above(lines, first)?,
        command,
        choices,
        box_lines: lines[start..=last].iter().map(|l| l.to_string()).collect(),
        risk: None,
        cursor_on: None,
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
