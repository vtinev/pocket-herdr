//! Claude Code's approval box: a rule, a header, the command or file between dashed rules,
//! the question, then numbered options with a cursor on one of them.

use super::{find_options, nearest_above, Parsed};

pub(super) fn parse(lines: &[&str]) -> Option<Parsed> {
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
