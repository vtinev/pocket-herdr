//! Claude Code's approval box: a rule, a header, the command or file between dashed rules,
//! the question, then numbered options with a cursor on one of them.

use super::{find_options, nearest_above, Parsed, CURSORS};
use crate::Risk;

pub(super) fn parse(lines: &[&str]) -> Option<Parsed> {
    parse_approval(lines).or_else(|| parse_trust(lines))
}

const TRUST_ROWS: [&str; 2] = ["No, exit", "Yes, I trust this folder"];

/// The folder-trust screen of a fresh session: no numbers, the cursor on one of two rows and
/// Enter confirming it. Each choice's keys move the cursor from where it is now to its row,
/// then press Enter; pocketd parses again just before answering, so "where it is now" is current.
/// Trusting lets the agent read, edit and run things there, so the ask is always high risk.
fn parse_trust(lines: &[&str]) -> Option<Parsed> {
    let head = lines
        .iter()
        .rposition(|l| l.trim() == "Accessing workspace:")?;
    let folder = lines[head + 1..]
        .iter()
        .map(|l| l.trim())
        .find(|l| !l.is_empty())?
        .to_string();
    let mut rows = Vec::new();
    for want in TRUST_ROWS {
        let at = lines[head..].iter().rposition(|l| {
            let t = l.trim_start();
            t.trim_start_matches(CURSORS).trim() == want
        })? + head;
        rows.push(at);
    }
    let cursor = rows
        .iter()
        .position(|&i| lines[i].trim_start().starts_with(CURSORS))?;
    let choices = TRUST_ROWS
        .iter()
        .enumerate()
        .map(|(row, label)| {
            let mut keys: Vec<String> = Vec::new();
            let step = if row > cursor { "down" } else { "up" };
            keys.extend(std::iter::repeat_n(step.to_string(), row.abs_diff(cursor)));
            keys.push("enter".to_string());
            ((row + 1).to_string(), label.to_string(), keys)
        })
        .collect();
    let last = *rows.iter().max()?;
    Some(Parsed {
        subject: folder,
        command: None,
        choices,
        box_lines: lines[head..=last].iter().map(|l| l.to_string()).collect(),
        risk: Some(Risk::High),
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
