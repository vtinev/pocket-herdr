//! Codex's approval prompt: a "Would you like to ..." question, details (`$ command` or
//! `Destination: path`), then options whose last word is a key in parentheses; its question
//! tool; and its folder-trust screen.

use super::{cursor_row, keys_to, nearest_above, norm, parse_option, Parsed, ParsedChoice};
use crate::{AskKind, Risk};

pub(super) fn parse(lines: &[&str]) -> Option<Parsed> {
    question_picker(lines)
        .or_else(|| question_strip(lines))
        .or_else(|| approval(lines))
        .or_else(|| trust(lines))
}

const TRUST_FOOTER: &str = "enter continue · esc back · ^c quit";

/// The folder-trust screen of a session in a folder not trusted yet (nor under a trusted one):
/// "Folder access", the folder, "Trust this folder? ...", then `› 1. Trust and continue` /
/// `2. Back to Agent Command Center` and its footer as the last line. Arrows then Enter, as
/// for Claude's and agy's trust; never a digit.
fn trust(lines: &[&str]) -> Option<Parsed> {
    let footer = lines.iter().rposition(|l| !l.trim().is_empty())?;
    if norm(lines[footer]) != TRUST_FOOTER {
        return None;
    }
    let mut last = footer.checked_sub(1)?;
    while lines[last].trim().is_empty() {
        last = last.checked_sub(1)?;
    }
    let mut first = last;
    while first > 0 && parse_option(lines[first - 1]).is_some() {
        first -= 1;
    }
    let mut items = Vec::new();
    let mut cursor = None;
    for (i, line) in lines[first..=last].iter().enumerate() {
        let (on, number, label) = parse_option(line)?;
        if number as usize != i + 1 || (on && cursor.is_some()) {
            return None;
        }
        if on {
            cursor = Some(i + 1);
        }
        items.push(label);
    }
    let cursor = cursor?;
    if items.len() < 2 || !items[0].starts_with("Trust") {
        return None;
    }
    let head = lines[..first]
        .iter()
        .rposition(|l| l.trim() == "Folder access")?;
    lines[head..first]
        .iter()
        .find(|l| l.trim_start().starts_with("Trust this folder?"))?;
    let folder = super::paragraph_after(lines, head, first)?;
    let choices = items
        .into_iter()
        .enumerate()
        .map(|(i, label)| ParsedChoice::new((i + 1).to_string(), label, keys_to(cursor, i + 1)))
        .collect();
    Some(Parsed {
        kind: AskKind::Permission,
        subject: folder,
        command: None,
        choices,
        box_lines: lines[head..=last].iter().map(|l| l.to_string()).collect(),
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

const APPROVAL_FOOTER: &str = "Press enter to confirm or esc to cancel";

fn approval(lines: &[&str]) -> Option<Parsed> {
    // The footer is the last line of a live prompt; the same text in tool output has more after.
    let bottom = lines.iter().rev().find(|l| !l.trim().is_empty())?;
    if bottom.trim() != APPROVAL_FOOTER {
        return None;
    }
    let (first, last, options) = super::find_options(lines)?;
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
    let cursor = cursor_row(&options)?;
    let choices = options
        .into_iter()
        .map(|o| {
            let (label, key) = split_shortcut(&o.label).unwrap_or((o.label.as_str(), ""));
            // Esc cancels wherever the cursor is; every other row is reached with arrows and
            // confirmed with Enter. The letter shortcuts select at once (captured), so they
            // are not used.
            let keys = if key == "esc" {
                vec!["esc".to_string()]
            } else {
                keys_to(cursor, o.number as usize)
            };
            ParsedChoice::new(o.number.to_string(), label.trim().to_string(), keys)
        })
        .collect();
    Some(Parsed {
        kind: AskKind::Permission,
        subject,
        command,
        choices,
        box_lines: lines[start..=last].iter().map(|l| l.to_string()).collect(),
        risk: None,
        cursor_on: Some(cursor.to_string()),
        multi: None,
        tabs: vec![],
        tab: None,
        opener: None,
        follows: false,
    })
}

const OTHER: &str = "Other";
const PICKER_FOOTER: &str = "enter submit ^] skip";
const STRIP_HINT: &str = "shift+← to answer";

/// A question as the person answers it: labels in order, "Other" (typing) left out. The id
/// is made of the question and these only, so the announced question and its open picker are
/// the same prompt.
fn build_question(
    question: &str,
    labels: &[String],
    cursor: Option<usize>,
    opener: Option<Vec<String>>,
    follows: bool,
) -> Option<Parsed> {
    // Rows keep their screen number; only a trailing "Other" (typing) is left out.
    let n = match labels.last() {
        Some(l) if l == OTHER => labels.len() - 1,
        _ => labels.len(),
    };
    let offered = &labels[..n];
    if offered.is_empty() || question.is_empty() {
        return None;
    }
    let choices = offered
        .iter()
        .enumerate()
        .map(|(i, label)| {
            let keys = match (cursor, &opener) {
                (Some(c), None) => keys_to(c, i + 1),
                // Announced only: opening the picker comes first, the keys after it.
                _ => vec!["enter".to_string()],
            };
            ParsedChoice::new((i + 1).to_string(), label.clone(), keys)
        })
        .collect();
    let mut box_lines = vec![question.to_string()];
    box_lines.extend(
        offered
            .iter()
            .enumerate()
            .map(|(i, l)| format!("{}. {l}", i + 1)),
    );
    Some(Parsed {
        kind: AskKind::Question,
        subject: question.to_string(),
        command: None,
        choices,
        box_lines,
        risk: Some(Risk::Normal),
        cursor_on: cursor.map(|c| c.to_string()),
        multi: None,
        tabs: vec![],
        tab: None,
        opener,
        follows,
    })
}

/// The open question picker: the question, numbered rows with the cursor on one, and a footer
/// `enter submit  ^] skip ...` as the bottom line. "1 of 3" above counts a call's questions.
fn question_picker(lines: &[&str]) -> Option<Parsed> {
    let footer = lines.iter().rposition(|l| !l.trim().is_empty())?;
    if !norm(lines[footer]).starts_with(PICKER_FOOTER) {
        return None;
    }
    let mut end = footer.checked_sub(1)?;
    while lines[end].trim().is_empty() {
        end = end.checked_sub(1)?;
    }
    let mut start = end;
    while start > 0 && parse_option(lines[start - 1]).is_some() {
        start -= 1;
    }
    let mut labels = Vec::new();
    let mut cursor = None;
    for (i, line) in lines[start..=end].iter().enumerate() {
        let (on, number, label) = parse_option(line)?;
        if number as usize != i + 1 || (on && cursor.is_some()) {
            return None;
        }
        if on {
            cursor = Some(i + 1);
        }
        labels.push(label);
    }
    let question = nearest_above(lines, start)?;
    // "1 of 3" above the question: this one is followed by others unless it is the last.
    let follows = lines[..start]
        .iter()
        .rev()
        .map(|l| l.trim())
        .find(|l| !l.is_empty() && *l != question)
        .and_then(counter)
        .is_some_and(|(k, n)| k < n);
    build_question(&question, &labels, Some(cursor?), None, follows)
}

/// "1 of 3" -> (1, 3).
fn counter(line: &str) -> Option<(u32, u32)> {
    let (k, n) = line.split_once(" of ")?;
    Some((k.parse().ok()?, n.parse().ok()?))
}

/// A question announced but not open yet: the bottom of the screen says "Queued follow-up
/// inputs", "? N question(s)" and "shift+← to answer" above the composer, and the question with
/// its bullet answers was printed above "Working". The first printed one opens first.
fn question_strip(lines: &[&str]) -> Option<Parsed> {
    let nonblank: Vec<usize> = (0..lines.len())
        .filter(|&i| !lines[i].trim().is_empty())
        .collect();
    let hint = *nonblank
        .iter()
        .rev()
        .take(5)
        .find(|&&i| norm(lines[i]) == STRIP_HINT)?;
    let at = nonblank.iter().position(|&i| i == hint)?;
    let (count, queued) = (
        *nonblank.get(at.checked_sub(1)?)?,
        *nonblank.get(at.checked_sub(2)?)?,
    );
    // The strip is drawn with exact indents; the same words quoted in tool output sit deeper.
    let n = norm(lines[count]);
    let exact = lines[hint].starts_with("    shift+")
        && !lines[hint].starts_with("     ")
        && lines[count].starts_with("  ? ")
        && !lines[count].starts_with("   ")
        && lines[queued].starts_with("• Queued");
    if !exact
        || !(n.ends_with(" question") || n.ends_with(" questions"))
        || norm(lines[queued]) != "• Queued follow-up inputs"
    {
        return None;
    }
    // Only the composer follows the hint, and it is the last `›` line on the screen.
    let composer = *nonblank.get(at + 1)?;
    if !lines[composer].starts_with('›') || lines[composer + 1..].iter().any(|l| l.starts_with('›'))
    {
        return None;
    }
    let working = *nonblank
        .get(at.checked_sub(3)?)
        .filter(|&&i| lines[i].starts_with("• Working"))?;
    // Blocks of `? title` (flush left) followed by `  • answer` bullets (two spaces), walking
    // up from "Working". Anything else, an agent's own bullet included, ends the walk.
    let mut blocks: Vec<(String, Vec<String>)> = Vec::new();
    let mut answers: Vec<String> = Vec::new();
    for i in (0..working).rev() {
        let line = lines[i];
        if line.trim().is_empty() {
            continue;
        }
        if let Some(a) = line.strip_prefix("  • ").filter(|a| !a.starts_with(' ')) {
            answers.insert(0, a.trim_end().to_string());
        } else if let Some(q) = line.strip_prefix("? ").filter(|q| !q.starts_with(' ')) {
            blocks.insert(0, (q.trim_end().to_string(), std::mem::take(&mut answers)));
        } else {
            break;
        }
    }
    // Options with no question above them are not ours.
    if !answers.is_empty() {
        return None;
    }
    let (question, labels) = blocks.into_iter().find(|(_, a)| !a.is_empty())?;
    build_question(
        &question,
        &labels,
        None,
        Some(vec!["shift+left".to_string()]),
        false,
    )
}

/// "Yes, proceed (y)" -> ("Yes, proceed", "y").
fn split_shortcut(label: &str) -> Option<(&str, &str)> {
    let inner = label.trim_end().strip_suffix(')')?;
    let open = inner.rfind(" (")?;
    let key = &inner[open + 2..];
    (!key.is_empty() && key.len() <= 6 && !key.contains(' ')).then_some((&inner[..open], key))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rows_keep_their_screen_numbers_when_other_is_in_the_middle() {
        let labels: Vec<String> = ["Red", "Other", "Blue", "Other"].map(String::from).to_vec();
        let p = build_question("Colour?", &labels, Some(1), None, false).unwrap();
        let blue = p.choices.iter().find(|c| c.label == "Blue").unwrap();
        assert_eq!(blue.id, "3");
        assert_eq!(blue.keys, ["down", "down", "enter"]);
        assert!(p.choices.iter().all(|c| c.id != "4"));
    }
}
