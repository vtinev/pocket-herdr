//! Claude Code's approval box: a rule, a header, the command or file between dashed rules,
//! the question, then numbered options with a cursor on one of them.

use super::{find_options, nearest_above, Parsed, CURSORS};
use crate::Risk;

pub(super) fn parse(lines: &[&str]) -> Option<Parsed> {
    parse_approval(lines).or_else(|| parse_trust(lines))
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
        (
            "1".to_string(),
            TRUST_ROWS[0].to_string(),
            vec!["esc".to_string()],
        ),
        (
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
        subject: folder,
        command: None,
        choices,
        box_lines: lines[head..=footer].iter().map(|l| l.to_string()).collect(),
        risk: Some(Risk::High),
        cursor_on: Some((cursor + 1).to_string()),
    })
}

fn parse_approval(lines: &[&str]) -> Option<Parsed> {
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
            (o.number.to_string(), label, vec![o.number.to_string()])
        })
        .collect();
    Some(Parsed {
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
