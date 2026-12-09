//! Codex's approval prompt: a "Would you like to ..." question, details (`$ command` or
//! `Destination: path`), then options whose last word is a key in parentheses.

use super::{find_options, nearest_above, Parsed, ParsedChoice};
use crate::AskKind;

pub(super) fn parse(lines: &[&str]) -> Option<Parsed> {
    let (first, last, options) = find_options(lines)?;
    let question = lines[..first]
        .iter()
        .rposition(|l| l.trim().starts_with("Would you like"));
    let start = question.unwrap_or(first.saturating_sub(10));
    let subject = match question {
        Some(i) => lines[i].trim().to_string(),
        None => nearest_above(lines, first)?,
    };
    let command = lines[start..first].iter().find_map(|l| {
        let t = l.trim();
        t.strip_prefix("$ ")
            .or_else(|| t.strip_prefix("Destination: "))
            .map(|c| c.trim().to_string())
    });
    let choices = options
        .into_iter()
        .map(|o| {
            let (label, key) = split_shortcut(&o.label).unwrap_or((o.label.as_str(), ""));
            let key = if key.is_empty() {
                o.number.to_string()
            } else {
                key.to_string()
            };
            ParsedChoice::new(o.number.to_string(), label.trim().to_string(), vec![key])
        })
        .collect();
    Some(Parsed {
        kind: AskKind::Permission,
        subject,
        command,
        choices,
        box_lines: lines[start..=last].iter().map(|l| l.to_string()).collect(),
        risk: None,
        cursor_on: None,
        multi: None,
        tabs: vec![],
        tab: None,
    })
}

/// "Yes, proceed (y)" -> ("Yes, proceed", "y").
fn split_shortcut(label: &str) -> Option<(&str, &str)> {
    let inner = label.trim_end().strip_suffix(')')?;
    let open = inner.rfind(" (")?;
    let key = &inner[open + 2..];
    (!key.is_empty() && key.len() <= 6 && !key.contains(' ')).then_some((&inner[..open], key))
}
