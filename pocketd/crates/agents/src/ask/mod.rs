//! Reading a permission prompt off an agent's screen, so the phone can answer it safely.

mod agy;
mod claude;
mod codex;
mod risk;

pub use risk::classify;

use crate::{AgentKind, Ask, AskKind, Choice, Risk};
use sha2::{Digest, Sha256};
use std::collections::HashMap;

/// A prompt found on screen, and the keys that pick each of its choices.
#[derive(Debug, Clone, PartialEq)]
pub struct ParsedPrompt {
    pub ask: Ask,
    /// choice id -> the key names for hc `terminal.keys`.
    pub keys_for: HashMap<String, Vec<String>>,
    /// For a prompt driven by a moving cursor: the choice id under it now.
    pub cursor_on: Option<String>,
    /// For a multi-select question: its boxes and the cursor, for the answer to walk.
    pub multi: Option<MultiState>,
    /// Keys that open the picker for this question first: it is only announced on screen now.
    pub opener: Option<Vec<String>>,
    /// More questions of the same call follow this one.
    pub follows: bool,
}

/// A multi-select screen as read: the state of each row's box (the "Type something else" row
/// included, so the arrows add up) and where the cursor is. Rows are numbered from 1, and the
/// Submit row after the last one is `rows.len() + 1`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MultiState {
    pub rows: Vec<bool>,
    pub cursor: usize,
    /// A Submit row after the last option (Claude); without one Enter submits from any row.
    pub has_submit: bool,
}

impl MultiState {
    pub fn submit_row(&self) -> usize {
        self.rows.len() + 1
    }
}

/// The prompt an agent is waiting on, from its screen text. `None` when there is none.
pub fn parse_prompt(kind: AgentKind, screen: &str) -> Option<ParsedPrompt> {
    let all: Vec<&str> = screen.lines().collect();
    let end = all.iter().rposition(|l| !l.trim().is_empty())? + 1;
    // Codex pins its composer to the bottom and prints the transcript from the top, with the
    // question it announces far above the strip that mentions it: it needs the whole screen.
    let window = if kind == AgentKind::Codex {
        200
    } else {
        WINDOW
    };
    let lines = &all[end.saturating_sub(window)..end];
    let parsed = match kind {
        AgentKind::Claude => claude::parse(lines)?,
        AgentKind::Codex => codex::parse(lines)?,
        AgentKind::Agy => agy::parse(lines)?,
        _ => return None,
    };
    let risk = parsed
        .risk
        .unwrap_or_else(|| parsed.command.as_deref().map_or(Risk::Normal, classify));
    let mut keys_for = HashMap::new();
    let mut choices = Vec::new();
    for c in parsed.choices {
        choices.push(Choice {
            // A question is not an approval: no choice of it is the one to allow.
            primary: parsed.kind == AskKind::Permission && is_first_yes(&choices, &c.label),
            id: c.id.clone(),
            label: c.label,
            detail: c.detail,
            unavailable: c.unavailable,
            checked: c.checked,
        });
        if !c.keys.is_empty() {
            keys_for.insert(c.id, c.keys);
        }
    }
    Some(ParsedPrompt {
        ask: Ask {
            id: ask_id(&parsed.box_lines),
            kind: parsed.kind,
            subject: parsed.subject,
            command: parsed.command,
            choices,
            risk,
            multi: parsed.multi.is_some(),
            tabs: parsed.tabs,
            tab: parsed.tab,
        },
        keys_for,
        cursor_on: parsed.cursor_on,
        multi: parsed.multi,
        opener: parsed.opener,
        follows: parsed.follows,
    })
}

/// How much of the screen's bottom can hold the prompt.
const WINDOW: usize = 40;

/// What a per-agent parser found.
pub(crate) struct Parsed {
    pub subject: String,
    pub command: Option<String>,
    pub kind: AskKind,
    pub choices: Vec<ParsedChoice>,
    /// The prompt's own lines, for its identity.
    pub box_lines: Vec<String>,
    /// Set when the prompt itself decides how risky it is, not a command.
    pub risk: Option<Risk>,
    /// Choice id under the cursor, for a prompt that Enter confirms.
    pub cursor_on: Option<String>,
    pub multi: Option<MultiState>,
    pub tabs: Vec<String>,
    pub tab: Option<String>,
    /// Keys that open the picker when the question is only announced (codex's strip).
    pub opener: Option<Vec<String>>,
    /// More questions of the same call follow this one on the screen.
    pub follows: bool,
}

/// One choice a per-agent parser found: its keys are the hc key names that pick it (none when
/// the phone cannot answer it, with `unavailable` saying why).
pub(crate) struct ParsedChoice {
    pub id: String,
    pub label: String,
    pub keys: Vec<String>,
    pub detail: Option<String>,
    pub unavailable: Option<String>,
    pub checked: bool,
}

impl ParsedChoice {
    pub fn new(id: String, label: String, keys: Vec<String>) -> Self {
        ParsedChoice {
            id,
            label,
            keys,
            detail: None,
            unavailable: None,
            checked: false,
        }
    }
}

pub(crate) struct Opt {
    pub number: u32,
    pub label: String,
    /// The cursor is on this row.
    pub on: bool,
}

/// The row the cursor is on, numbered from 1; `None` unless exactly one row has it.
pub(crate) fn cursor_row(options: &[Opt]) -> Option<usize> {
    let mut on = options.iter().filter(|o| o.on);
    let row = on.next()?.number as usize;
    on.next().is_none().then_some(row)
}

/// The keys that move a cursor from row `cursor` to row `number` and then press Enter.
pub(crate) fn keys_to(cursor: usize, number: usize) -> Vec<String> {
    let (dir, n) = if number >= cursor {
        ("down", number - cursor)
    } else {
        ("up", cursor - number)
    };
    let mut keys = vec![dir.to_string(); n];
    keys.push("enter".to_string());
    keys
}

/// A screen row with its runs of spaces made one.
fn norm(line: &str) -> String {
    line.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// The first "Yes" (Codex's trust: "Trust and continue") is the primary choice.
fn is_first_yes(done: &[Choice], label: &str) -> bool {
    (label.starts_with("Yes") || label.starts_with("Trust ")) && !done.iter().any(|c| c.primary)
}

pub(crate) const CURSORS: [char; 3] = ['❯', '›', '>'];

/// `❯ 1. Yes` -> (cursor is here, 1, "Yes").
pub(crate) fn parse_option(line: &str) -> Option<(bool, u32, String)> {
    let t = line.trim_start();
    let (cursor, t) = match t.chars().next() {
        Some(c) if CURSORS.contains(&c) => (true, t[c.len_utf8()..].trim_start()),
        _ => (false, t),
    };
    let digits: String = t.chars().take_while(char::is_ascii_digit).collect();
    let rest = t[digits.len()..].strip_prefix(". ")?;
    Some((cursor, digits.parse().ok()?, rest.trim().to_string()))
}

/// The last run of numbered options (1, 2, ...) with the cursor on one of them: the
/// cursor is what tells a live prompt from a numbered list the agent printed.
/// Returns the first and last line index and the options.
pub(crate) fn find_options(lines: &[&str]) -> Option<(usize, usize, Vec<Opt>)> {
    let mut found = None;
    let mut i = 0;
    while i < lines.len() {
        match parse_option(lines[i]) {
            Some((_, 1, _)) => {
                let (mut j, mut cursor, mut options) = (i, false, Vec::new());
                while let Some((c, n, label)) = lines.get(j).and_then(|l| parse_option(l)) {
                    if n as usize != options.len() + 1 {
                        break;
                    }
                    cursor |= c;
                    options.push(Opt {
                        number: n,
                        label,
                        on: c,
                    });
                    j += 1;
                }
                if cursor && options.len() >= 2 {
                    found = Some((i, j - 1, options));
                }
                i = j.max(i + 1);
            }
            _ => i += 1,
        }
    }
    found
}

/// The closest non-empty line above `index`.
pub(crate) fn nearest_above(lines: &[&str], index: usize) -> Option<String> {
    lines[..index]
        .iter()
        .rev()
        .map(|l| l.trim())
        .find(|l| !l.is_empty())
        .map(str::to_string)
}

/// First 16 hex of the sha256 of the prompt's text with whitespace collapsed, the cursor
/// marker removed and spinner or timer lines dropped: the same prompt redrawn is the same id.
fn ask_id(box_lines: &[String]) -> String {
    let text: Vec<String> = box_lines
        .iter()
        .map(|l| {
            l.trim()
                .trim_start_matches(CURSORS)
                .split_whitespace()
                .collect::<Vec<_>>()
                .join(" ")
        })
        .filter(|l| !l.is_empty() && !is_activity(l))
        .collect();
    let digest = Sha256::digest(text.join("\n").as_bytes());
    digest.iter().take(8).map(|b| format!("{b:02x}")).collect()
}

fn is_activity(line: &str) -> bool {
    line.contains("esc to interrupt") || line.starts_with(['✻', '✶', '✳', '✢', '✽', '·'])
}

/// The first paragraph after row `head` and before row `end`: its rows trimmed and joined with
/// nothing between them, because a path too long for the terminal wraps onto the next rows.
fn paragraph_after(lines: &[&str], head: usize, end: usize) -> Option<String> {
    let rest = &lines[head + 1..end];
    let start = rest.iter().position(|l| !l.trim().is_empty())?;
    Some(
        rest[start..]
            .iter()
            .take_while(|l| !l.trim().is_empty())
            .map(|l| l.trim())
            .collect(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{AskKind, Risk};

    fn screen(rel: &str) -> String {
        std::fs::read_to_string(format!(
            "{}/../../../fixtures/{rel}",
            env!("CARGO_MANIFEST_DIR")
        ))
        .unwrap()
    }

    #[test]
    fn claude_bash_permission_parses_command_and_choices() {
        let p = parse_prompt(
            AgentKind::Claude,
            &screen("claude/bash-permission/screens/05-blocked.txt"),
        )
        .unwrap();
        assert_eq!(p.ask.kind, AskKind::Permission);
        assert_eq!(p.ask.subject, "Do you want to proceed?");
        assert_eq!(p.ask.command.as_deref(), Some("touch marker.txt && ls -la"));
        assert_eq!(p.ask.risk, Risk::Normal);
        let choices: Vec<_> = p
            .ask
            .choices
            .iter()
            .map(|c| (c.id.as_str(), c.primary))
            .collect();
        assert_eq!(
            choices,
            [("1", true), ("2", false), ("3", false), ("4", false)]
        );
        assert_eq!(p.ask.choices[0].label, "Yes");
        assert_eq!(p.ask.choices[3].label, "No");
        // Arrows from the cursor then Enter, never a digit that selects at once.
        assert_eq!(p.cursor_on.as_deref(), Some("1"));
        assert_eq!(p.keys_for["1"], ["enter"]);
        assert_eq!(p.keys_for["4"], ["down", "down", "down", "enter"]);
        assert_eq!(p.ask.id.len(), 16);
        let moved = parse_prompt(
            AgentKind::Claude,
            &screen("claude/bash-permission/screens/05-blocked.txt")
                .replace("❯ 1. Yes", "  1. Yes")
                .replace("   4. No", " ❯ 4. No"),
        )
        .unwrap();
        assert_eq!(moved.ask.id, p.ask.id);
        assert_eq!(moved.cursor_on.as_deref(), Some("4"));
        assert_eq!(moved.keys_for["1"], ["up", "up", "up", "enter"]);
    }

    #[test]
    fn claude_file_edit_prompt_names_the_file() {
        let p = parse_prompt(
            AgentKind::Claude,
            &screen("claude/edit-and-todo/screens/05-blocked.txt"),
        )
        .unwrap();
        assert_eq!(p.ask.command.as_deref(), Some("hello.txt"));
        assert_eq!(p.ask.choices.len(), 3);
        assert_eq!(p.ask.choices[2].label, "No");
    }

    #[test]
    fn codex_exec_approval_parses_command_and_choices() {
        let p = parse_prompt(
            AgentKind::Codex,
            &screen("codex/exec-approval/screens/04-blocked.txt"),
        )
        .unwrap();
        assert_eq!(
            p.ask.subject,
            "Would you like to run the following command?"
        );
        assert_eq!(p.ask.command.as_deref(), Some("touch marker.txt && ls -la"));
        let choices: Vec<_> = p
            .ask
            .choices
            .iter()
            .map(|c| (c.id.as_str(), c.primary))
            .collect();
        assert_eq!(choices, [("1", true), ("2", false), ("3", false)]);
        assert_eq!(p.ask.choices[0].label, "Yes, proceed");
        assert_eq!(p.keys_for["1"], ["enter"]);
        assert_eq!(p.keys_for["2"], ["down", "enter"]);
        assert_eq!(p.keys_for["3"], ["esc"]);
    }

    #[test]
    fn codex_patch_approval_names_the_destination() {
        let p = parse_prompt(
            AgentKind::Codex,
            &screen("codex/apply-patch/screens/04-blocked.txt"),
        )
        .unwrap();
        assert_eq!(p.ask.command.as_deref(), Some("/work/hello.txt"));
        assert_eq!(p.keys_for["2"], ["down", "enter"]);
    }

    #[test]
    fn same_prompt_same_id_across_redraws() {
        let a = screen("claude/bash-permission/screens/05-blocked.txt");
        // The cursor moves to another option and a timer ticks: the prompt is the same.
        let b = a
            .replace("❯ 1. Yes", "  1. Yes")
            .replace("   4. No", " ❯ 4. No")
            // Nothing follows an approval's footer: a timer shows inside the box instead.
            .replace(
                " Bash command",
                " ✻ Thinking… (12s · esc to interrupt)\n Bash command",
            );
        assert_eq!(
            parse_prompt(AgentKind::Claude, &a).unwrap().ask.id,
            parse_prompt(AgentKind::Claude, &b).unwrap().ask.id
        );
    }

    #[test]
    fn a_different_command_is_a_different_id() {
        let a = screen("claude/bash-permission/screens/05-blocked.txt");
        let b = a.replace("touch marker.txt && ls -la", "rm -rf /");
        let (pa, pb) = (
            parse_prompt(AgentKind::Claude, &a).unwrap(),
            parse_prompt(AgentKind::Claude, &b).unwrap(),
        );
        assert_ne!(pa.ask.id, pb.ask.id);
        assert_eq!(pb.ask.risk, Risk::High);
    }

    #[test]
    fn screens_without_a_prompt_have_none() {
        for rel in [
            "claude/bash-permission/screens/04-working.txt",
            "claude/plain-turn/screens/05-done.txt",
            "codex/exec-approval/screens/05-working.txt",
            "codex/plain-turn/screens/04-done.txt",
        ] {
            let kind = if rel.starts_with("codex") {
                AgentKind::Codex
            } else {
                AgentKind::Claude
            };
            assert_eq!(parse_prompt(kind, &screen(rel)), None, "{rel}");
        }
    }

    #[test]
    fn the_folder_trust_screen_is_a_choice_with_its_folder() {
        let p = parse_prompt(
            AgentKind::Claude,
            &screen("claude/bash-permission/screens/02-blocked.txt"),
        )
        .unwrap();
        assert_eq!(p.ask.subject, "/work");
        assert_eq!(p.ask.risk, Risk::High);
        let choices: Vec<_> = p
            .ask
            .choices
            .iter()
            .map(|c| (c.id.as_str(), c.label.as_str()))
            .collect();
        assert_eq!(
            choices,
            [("1", "No, exit"), ("2", "Yes, I trust this folder")]
        );
        // "No, exit" is Esc whatever the cursor does; Yes is one row down, then Enter.
        assert_eq!(p.keys_for["1"], ["esc"]);
        assert_eq!(p.keys_for["2"], ["down", "enter"]);
        assert_eq!(p.cursor_on.as_deref(), Some("1"));
    }

    #[test]
    fn the_trust_screen_with_its_newer_heading_is_the_same_choice() {
        let p = parse_prompt(
            AgentKind::Claude,
            &screen("claude/trust-folder-heading/screens/01-blocked.txt"),
        )
        .unwrap();
        assert_eq!(p.ask.subject, "/tmp/0phtrust/ov1");
        assert_eq!(p.ask.risk, Risk::High);
        assert_eq!(p.keys_for["1"], ["esc"]);
        assert_eq!(p.keys_for["2"], ["down", "enter"]);
        assert_eq!(p.cursor_on.as_deref(), Some("1"));
    }

    #[test]
    fn trust_text_inside_tool_output_is_not_a_trust_prompt() {
        let trust = screen("claude/bash-permission/screens/02-blocked.txt");
        let indented: String = trust.lines().map(|l| format!("    {l}\n")).collect();
        let text = format!(
            "● Bash(cat trust.txt)\n  ⎿  {}\n──────────\n❯ \n──────────\n  ? for shortcuts\n",
            indented.trim_start()
        );
        assert_eq!(parse_prompt(AgentKind::Claude, &text), None);
        // Printed above a real prompt, it is not the prompt either.
        let with_real = format!(
            "{indented}\n{}",
            screen("claude/bash-permission/screens/05-blocked.txt")
        );
        let p = parse_prompt(AgentKind::Claude, &with_real).unwrap();
        assert_eq!(p.ask.subject, "Do you want to proceed?");
    }

    #[test]
    fn a_numbered_message_in_the_transcript_is_not_an_approval() {
        // The person's own message, echoed with Claude's `❯`, then the idle input.
        let text = "● Done.\n\n❯ 1. run the tests\n  2. fix lint\n\n● On it.\n\n────────────\n❯ \n────────────\n  ? for shortcuts\n";
        assert_eq!(parse_prompt(AgentKind::Claude, text), None);
    }

    #[test]
    fn an_approval_quoted_in_tool_output_is_not_an_approval() {
        let quoted: String = screen("claude/bash-permission/screens/05-blocked.txt")
            .lines()
            .map(|l| format!("     {l}\n"))
            .collect();
        let text = format!(
            "● Bash(cat 05-blocked.txt)\n  ⎿{quoted}\n────────────\n❯ \n────────────\n  ? for shortcuts\n"
        );
        assert_eq!(parse_prompt(AgentKind::Claude, &text), None);
        // The real ones still parse.
        for f in ["bash-permission", "edit-and-todo"] {
            let p = parse_prompt(
                AgentKind::Claude,
                &screen(&format!("claude/{f}/screens/05-blocked.txt")),
            );
            assert_eq!(p.map(|p| p.ask.kind), Some(AskKind::Permission), "{f}");
        }
    }

    #[test]
    fn the_trust_screen_with_a_lower_case_footer_is_still_trust() {
        let p = parse_prompt(
            AgentKind::Claude,
            &screen("claude/bash-permission/screens/08-trust-lowercase-footer.txt"),
        )
        .expect("trust prompt");
        assert_eq!(p.ask.subject, "/work/demo");
        assert_eq!(p.ask.risk, Risk::High);
        assert_eq!(p.keys_for["1"], ["esc"]);
        assert_eq!(p.keys_for["2"], ["down", "enter"]);
    }

    #[test]
    fn a_long_trust_path_is_read_whole() {
        let p = parse_prompt(
            AgentKind::Claude,
            &screen("claude/trust-long-path/screens/01-blocked.txt"),
        )
        .expect("trust prompt");
        assert_eq!(p.ask.subject, "/tmp/pocket-trust/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb/cccccccccccccccccccccccccccccccccccccccccccccccccc/dddddddddddddddddddddddddddddddddddddddddddddddddd");
        assert_eq!(p.ask.risk, Risk::High);
    }

    #[test]
    fn agy_long_trust_path_is_read_whole() {
        let p = agy_prompt("trust-long-path/screens/01-first-option");
        assert_eq!(p.ask.subject, "/tmp/pocket-trust/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb/cccccccccccccccccccccccccccccccccccccccccccccccccc/dddddddddddddddddddddddddddddddddddddddddddddddddd");
        assert_eq!(p.ask.risk, Risk::High);
    }

    #[test]
    fn a_paragraph_joins_its_rows_and_stops_at_a_blank_row() {
        let lines = ["head:", "", "  /a/b", "  /c", "", "next"];
        assert_eq!(
            paragraph_after(&lines, 0, lines.len()).as_deref(),
            Some("/a/b/c")
        );
        let one = ["head:", "", " /work/demo", "", "text"];
        assert_eq!(
            paragraph_after(&one, 0, one.len()).as_deref(),
            Some("/work/demo")
        );
        let none = ["head:", "", ""];
        assert_eq!(paragraph_after(&none, 0, none.len()), None);
    }

    #[test]
    fn the_trust_keys_follow_the_cursor() {
        let moved = screen("claude/bash-permission/screens/02-blocked.txt")
            .replace("❯ No, exit", "  No, exit")
            .replace("  Yes, I trust this folder", "❯ Yes, I trust this folder");
        let p = parse_prompt(AgentKind::Claude, &moved).unwrap();
        assert_eq!(p.keys_for["1"], ["esc"]);
        assert_eq!(p.keys_for["2"], ["enter"]);
        assert_eq!(p.cursor_on.as_deref(), Some("2"));
        let before = screen("claude/bash-permission/screens/02-blocked.txt");
        assert_eq!(
            p.ask.id,
            parse_prompt(AgentKind::Claude, &before).unwrap().ask.id
        );
    }

    const ASK: &str = "claude/ask-question/screens/01-ask.txt";

    #[test]
    fn an_ask_user_question_is_a_choice_with_its_options() {
        let p = parse_prompt(AgentKind::Claude, &screen(ASK)).unwrap();
        assert_eq!(p.ask.kind, AskKind::Question);
        assert_eq!(p.ask.subject, "Which colour should the test banner be?");
        assert_eq!(p.ask.risk, Risk::Normal);
        let labels: Vec<_> = p.ask.choices.iter().map(|c| c.label.as_str()).collect();
        assert_eq!(labels, ["Red", "Green", "Blue"]);
        assert!(p.ask.choices.iter().all(|c| !c.primary));
        assert!(p.ask.choices.iter().all(|c| c.unavailable.is_none()));
        assert_eq!(p.ask.id.len(), 16);
        assert_eq!(p.cursor_on.as_deref(), Some("1"));
    }

    #[test]
    fn a_long_question_loses_the_bar_claude_draws_beside_it() {
        // Claude 2.1.347 draws a long question with a quote bar down its left side.
        let text = screen("claude/ask-question/screens/20-long-question-bar.txt");
        let p = parse_prompt(AgentKind::Claude, &text).unwrap();
        assert!(!p.ask.subject.contains('│'), "{}", p.ask.subject);
        assert!(p
            .ask
            .subject
            .starts_with("Where should the new test file go"));
        assert!(p
            .ask
            .subject
            .ends_with("Which location do you want the new test file to live in?"));
        assert!(!p.ask.subject.contains("  "), "{}", p.ask.subject);
        assert_eq!(p.ask.choices.len(), 4);
        assert_eq!(p.cursor_on.as_deref(), Some("1"));
    }

    #[test]
    fn the_description_is_the_choice_detail() {
        let p = parse_prompt(AgentKind::Claude, &screen(ASK)).unwrap();
        assert_eq!(
            p.ask.choices[1].detail.as_deref(),
            Some("Calm and positive, signals success.")
        );
    }

    #[test]
    fn type_something_else_is_not_offered() {
        let p = parse_prompt(AgentKind::Claude, &screen(ASK)).unwrap();
        assert!(p.ask.choices.iter().all(|c| !c.label.contains("something")));
        assert!(!p.keys_for.contains_key("4"));
    }

    #[test]
    fn the_keys_are_relative_to_the_cursor_and_the_id_ignores_it() {
        let first = parse_prompt(AgentKind::Claude, &screen(ASK)).unwrap();
        assert_eq!(first.keys_for["1"], ["enter"]);
        assert_eq!(first.keys_for["3"], ["down", "down", "enter"]);
        let moved = parse_prompt(
            AgentKind::Claude,
            &screen("claude/ask-question/screens/02-ask-cursor-on-2.txt"),
        )
        .unwrap();
        assert_eq!(moved.cursor_on.as_deref(), Some("2"));
        assert_eq!(moved.keys_for["1"], ["up", "enter"]);
        assert_eq!(moved.keys_for["2"], ["enter"]);
        assert_eq!(moved.keys_for["3"], ["down", "enter"]);
        // The options differ in wording between captures, so compare the same screen moved.
        let same = screen(ASK)
            .replace("❯ 1. Red", "  1. Red")
            .replace("    2. Green", "  ❯ 2. Green");
        assert_eq!(
            parse_prompt(AgentKind::Claude, &same).unwrap().ask.id,
            first.ask.id
        );
    }

    #[test]
    fn a_question_text_inside_tool_output_is_not_a_prompt() {
        let ask = screen(ASK);
        let indented: String = ask.lines().map(|l| format!("    {l}\n")).collect();
        let text = format!(
            "● Bash(cat ask.txt)\n  ⎿  {}\n──────────\n❯ \n──────────\n  ? for shortcuts\n",
            indented.trim_start()
        );
        assert_eq!(parse_prompt(AgentKind::Claude, &text), None);
        // A footer that is not the last line is not a prompt either.
        assert_eq!(
            parse_prompt(AgentKind::Claude, &format!("{ask}\n● and then more\n")),
            None
        );
    }

    fn q(name: &str) -> ParsedPrompt {
        parse_prompt(
            AgentKind::Claude,
            &screen(&format!("claude/ask-question/screens/{name}.txt")),
        )
        .unwrap_or_else(|| panic!("{name} is a prompt"))
    }

    #[test]
    fn a_multi_select_question_lists_checkboxes_with_their_state() {
        let p = q("08-multi-ticked-1-and-3");
        assert_eq!(p.ask.kind, AskKind::Question);
        assert!(p.ask.multi);
        assert_eq!(
            p.ask.subject,
            "Which toppings do you want on the test pizza?"
        );
        let rows: Vec<_> = p
            .ask
            .choices
            .iter()
            .map(|c| (c.label.as_str(), c.checked))
            .collect();
        assert_eq!(
            rows,
            [("Cheese", true), ("Olives", false), ("Mushrooms", true)]
        );
        assert!(p.ask.choices.iter().all(|c| c.unavailable.is_none()));
        // Four rows (the type-it-yourself row counts for the arrows), the cursor on the third.
        assert_eq!(
            p.multi,
            Some(MultiState {
                rows: vec![true, false, true, false],
                cursor: 3,
                has_submit: true
            })
        );
        assert!(p.keys_for.is_empty(), "answered with the set, not one key");
        // The cursor on Submit, the ticks and the footer are not part of the identity.
        let on_submit = q("09-multi-cursor-on-submit");
        assert_eq!(on_submit.multi.unwrap().cursor, 5);
        assert_eq!(on_submit.ask.id, p.ask.id);
        assert_eq!(q("07-multi-row1-ticked").ask.id, p.ask.id);
        // The first capture (older footer wording) is the same screen unticked.
        let old = q("03-ask-multi-select");
        assert!(old.ask.multi && old.ask.choices.iter().all(|c| !c.checked));
    }

    #[test]
    fn a_tabbed_question_answers_the_current_tab_and_moves_on() {
        let first = q("04-ask-two-questions");
        assert_eq!(first.ask.tabs, ["Colour", "Size", "Submit"]);
        assert_eq!(first.ask.tab.as_deref(), Some("Colour"));
        assert_eq!(first.ask.subject, "Which colour should the banner be?");
        assert!(first.ask.choices.iter().all(|c| c.unavailable.is_none()));
        assert_eq!(first.keys_for["2"], ["down", "enter"]);
        let second = q("11-tabs-second-question");
        assert_eq!(second.ask.tab.as_deref(), Some("Size"));
        assert_eq!(second.ask.subject, "Which size should the banner be?");
        assert_ne!(second.ask.id, first.ask.id);
    }

    #[test]
    fn the_review_tab_offers_submit() {
        let p = q("12-tabs-review");
        assert_eq!(p.ask.tab.as_deref(), Some("Submit"));
        let labels: Vec<_> = p.ask.choices.iter().map(|c| c.label.as_str()).collect();
        assert_eq!(labels, ["Submit answers", "Cancel"]);
        assert!(p.ask.command.as_deref().unwrap().contains("Colour:  Green"));
        assert_eq!(p.keys_for["1"], ["enter"]);
    }

    #[test]
    fn a_multi_select_tab_is_answered_with_its_set_and_next() {
        let p = q("15-tabs-multi-page");
        assert_eq!(p.ask.tabs, ["Drink", "Toppings", "Submit"]);
        assert_eq!(p.ask.tab.as_deref(), Some("Toppings"));
        assert_eq!(p.ask.subject, "Which toppings do you want?");
        assert!(p.ask.multi);
        let labels: Vec<_> = p.ask.choices.iter().map(|c| c.label.as_str()).collect();
        assert_eq!(labels, ["Cheese", "Ham", "Olives"]);
        assert!(p.ask.choices.iter().all(|c| c.unavailable.is_none()));
        // "Next" stands where Submit does: Enter on it moves to the next tab.
        assert_eq!(
            p.multi,
            Some(MultiState {
                rows: vec![false; 4],
                cursor: 1,
                has_submit: true
            })
        );
        // A tick marks the tab done at once (✔), and the cursor on Next swaps the footer:
        // neither is a different question.
        let ticked = q("16-tabs-multi-ticked-1-and-3");
        assert_eq!(ticked.ask.id, p.ask.id);
        assert_eq!(ticked.ask.tab.as_deref(), Some("Toppings"));
        assert_eq!(
            ticked.multi.as_ref().map(|m| (m.rows.clone(), m.cursor)),
            Some((vec![true, false, true, false], 3))
        );
        let on_next = q("17-tabs-multi-cursor-on-next");
        assert_eq!(on_next.ask.id, p.ask.id);
        assert_eq!(on_next.multi.unwrap().cursor, 5);
        // The first tab is another question.
        let first = q("14-tabs-multi-first-tab");
        assert_eq!(first.ask.tab.as_deref(), Some("Drink"));
        assert_ne!(first.ask.id, p.ask.id);
        let review = q("18-tabs-multi-review");
        assert_eq!(review.ask.tab.as_deref(), Some("Submit"));
        assert!(review
            .ask
            .command
            .as_deref()
            .unwrap()
            .contains("Toppings:  Cheese, Olives"));
    }

    #[test]
    fn next_is_only_a_row_of_a_tabbed_multi_select() {
        // Without tabs a multi-select ends with Submit; "Next" there is not the prompt.
        let untabbed = screen("claude/ask-question/screens/09-multi-cursor-on-submit.txt")
            .replace("Submit\n", "Next\n");
        assert_eq!(parse_prompt(AgentKind::Claude, &untabbed), None);
    }

    #[test]
    fn the_screens_after_submitting_are_no_prompt() {
        for name in [
            "10-multi-submitted",
            "13-tabs-submitted",
            "19-tabs-multi-submitted",
        ] {
            let text = screen(&format!("claude/ask-question/screens/{name}.txt"));
            assert_eq!(parse_prompt(AgentKind::Claude, &text), None, "{name}");
        }
    }

    #[test]
    fn the_screen_after_answering_is_no_prompt() {
        assert_eq!(
            parse_prompt(
                AgentKind::Claude,
                &screen("claude/ask-question/screens/05-answered.txt")
            ),
            None
        );
    }

    #[test]
    fn a_question_without_descriptions_is_still_a_question_not_an_approval() {
        let bare: String = screen(ASK)
            .lines()
            .filter(|l| !l.starts_with("       "))
            .map(|l| format!("{l}\n"))
            .collect();
        let p = parse_prompt(AgentKind::Claude, &bare).unwrap();
        assert_eq!(p.ask.kind, AskKind::Question);
        assert!(p
            .ask
            .choices
            .iter()
            .all(|c| !c.primary && c.detail.is_none()));
    }

    #[test]
    fn a_wrapped_question_is_still_a_question() {
        let split = screen(ASK).replace(
            "  Which colour should the test banner be?",
            "  Which colour should the test\n  banner be?",
        );
        let bare: String = split
            .lines()
            .filter(|l| !l.starts_with("       "))
            .map(|l| format!("{l}\n"))
            .collect();
        for text in [split.as_str(), bare.as_str()] {
            let p = parse_prompt(AgentKind::Claude, text).unwrap();
            assert_eq!(p.ask.kind, AskKind::Question);
            assert_eq!(p.ask.subject, "Which colour should the test banner be?");
            let labels: Vec<_> = p.ask.choices.iter().map(|c| c.label.as_str()).collect();
            assert_eq!(labels, ["Red", "Green", "Blue"]);
        }
    }

    #[test]
    fn a_question_footer_never_makes_an_approval() {
        // Whatever stops the question parser, its footer must not fall to the approval parser.
        let broken = screen(ASK).replace("    2. Green", "    7. Green");
        assert_eq!(parse_prompt(AgentKind::Claude, &broken), None);
    }

    fn agy(name: &str) -> String {
        screen(&format!("agy/prompts/{name}.txt"))
    }

    fn agy_prompt(name: &str) -> ParsedPrompt {
        parse_prompt(AgentKind::Agy, &agy(name)).unwrap_or_else(|| panic!("{name} is a prompt"))
    }

    #[test]
    fn agy_shell_permission_has_its_command_and_four_choices() {
        let p = agy_prompt("shell-command/screens/01-first-option");
        assert_eq!(p.ask.kind, AskKind::Permission);
        assert_eq!(p.ask.subject, "Run this command?");
        assert_eq!(p.ask.command.as_deref(), Some("touch marker2.txt && ls"));
        assert_eq!(p.ask.risk, Risk::Normal);
        let labels: Vec<_> = p.ask.choices.iter().map(|c| c.label.as_str()).collect();
        assert_eq!(labels.len(), 4);
        assert_eq!(labels[0], "Yes, run command");
        assert!(labels[1].starts_with("Yes, and always allow in this conversation"));
        assert!(labels[2].ends_with("(Persist to settings.json)"));
        assert_eq!(labels[3], "No, cancel");
        assert_eq!(
            p.ask.choices.iter().map(|c| c.primary).collect::<Vec<_>>(),
            [true, false, false, false]
        );
        // Cursor moves then Enter, never a digit that selects at once.
        assert_eq!(p.cursor_on.as_deref(), Some("1"));
        assert_eq!(p.keys_for["1"], ["enter"]);
        assert_eq!(p.keys_for["4"], ["down", "down", "down", "enter"]);
        let moved = agy_prompt("shell-command/screens/02-moved-down");
        assert_eq!(moved.cursor_on.as_deref(), Some("2"));
        assert_eq!(moved.keys_for["1"], ["up", "enter"]);
        assert_eq!(moved.ask.id, p.ask.id, "the cursor is not part of the id");
    }

    #[test]
    fn agy_risky_command_is_high_risk() {
        let risky = agy("shell-command/screens/01-first-option")
            .replace("touch marker2.txt && ls", "rm -rf /work/demo");
        let p = parse_prompt(AgentKind::Agy, &risky).unwrap();
        assert_eq!(p.ask.risk, Risk::High);
    }

    #[test]
    fn agy_trust_is_high_risk_and_moves_then_enters() {
        let p = agy_prompt("trust-folder/screens/01-first-option");
        assert_eq!(p.ask.subject, "/work/demo");
        assert_eq!(p.ask.risk, Risk::High);
        let labels: Vec<_> = p.ask.choices.iter().map(|c| c.label.as_str()).collect();
        assert_eq!(labels, ["Yes, I trust this folder", "No, exit"]);
        assert_eq!(p.keys_for["1"], ["enter"]);
        assert_eq!(p.keys_for["2"], ["down", "enter"]);
        let moved = agy_prompt("trust-folder/screens/02-moved-down");
        assert_eq!(moved.keys_for["1"], ["up", "enter"]);
        assert_eq!(moved.ask.id, p.ask.id);
    }

    #[test]
    fn agy_question_is_a_choice_without_write_in() {
        let p = agy_prompt("question-single/screens/01-first-option");
        assert_eq!(p.ask.kind, AskKind::Question);
        assert_eq!(p.ask.subject, "Which colour should the test banner be?");
        let labels: Vec<_> = p.ask.choices.iter().map(|c| c.label.as_str()).collect();
        assert_eq!(labels, ["Red", "Green", "Blue"]);
        assert!(p.ask.choices.iter().all(|c| !c.primary));
        assert_eq!(p.keys_for["3"], ["down", "down", "enter"]);
        assert!(!p.keys_for.contains_key("4"), "Write-in is for the desk");
        let moved = agy_prompt("question-single/screens/02-moved-down");
        assert_eq!(moved.keys_for["1"], ["up", "enter"]);
        assert_eq!(moved.ask.id, p.ask.id);
    }

    #[test]
    fn agy_multi_select_has_boxes_and_submits_from_any_row() {
        let first = agy_prompt("question-multi/screens/01-first-option");
        assert!(first.ask.multi);
        assert_eq!(first.ask.subject, "Which toppings would you like?");
        let labels: Vec<_> = first.ask.choices.iter().map(|c| c.label.as_str()).collect();
        assert_eq!(labels, ["cheese", "ham", "olives"]);
        assert_eq!(
            first.multi,
            Some(MultiState {
                rows: vec![false; 4],
                cursor: 1,
                has_submit: false
            })
        );
        let ticked = agy_prompt("question-multi/screens/03-cheese-toggled");
        assert_eq!(
            ticked
                .ask
                .choices
                .iter()
                .map(|c| c.checked)
                .collect::<Vec<_>>(),
            [true, false, false]
        );
        assert_eq!(ticked.ask.id, first.ask.id, "ticks are not part of the id");
        let moved = agy_prompt("question-multi/screens/02-moved-down");
        assert_eq!(moved.multi.unwrap().cursor, 2);
    }

    #[test]
    fn agy_prompts_inside_tool_output_are_not_prompts() {
        for name in [
            "shell-command/screens/01-first-option",
            "question-single/screens/01-first-option",
            "trust-folder/screens/01-first-option",
            "file-write/screens/01-first-option",
            "question-two/screens/01-first-question",
        ] {
            let text = agy(name);
            let indented: String = text.lines().map(|l| format!("    {l}\n")).collect();
            let quoted =
                format!("● Ran (cat prompt.txt)\n  Output:\n{indented}\n> \n? for shortcuts\n");
            assert_eq!(parse_prompt(AgentKind::Agy, &quoted), None, "{name}");
        }
    }

    #[test]
    fn agy_screens_after_answering_are_no_prompt() {
        for name in [
            "shell-command/screens/03-after-yes",
            "shell-command/screens/04-after-digit-4-declined",
            "question-single/screens/03-after-answer",
            "question-multi/screens/04-after-submit",
            "trust-folder/screens/03-after-yes",
            "plan-text-only/screens/01-reply-to-approve",
            "file-write/screens/03-after-yes",
            "file-write/screens/05-after-no",
            "question-two/screens/07-after-submit",
        ] {
            assert_eq!(parse_prompt(AgentKind::Agy, &agy(name)), None, "{name}");
        }
    }

    fn codex(name: &str) -> String {
        screen(&format!("codex/prompts/{name}.txt"))
    }

    fn codex_prompt(name: &str) -> ParsedPrompt {
        parse_prompt(AgentKind::Codex, &codex(name)).unwrap_or_else(|| panic!("{name} is a prompt"))
    }

    #[test]
    fn codex_captured_approvals_parse() {
        let exec = codex_prompt("exec-approval-shell/screens/01-first-option");
        assert_eq!(exec.ask.kind, AskKind::Permission);
        assert_eq!(exec.ask.command.as_deref(), Some("touch marker.txt && ls"));
        assert_eq!(exec.ask.choices.len(), 3);
        // The letters select at once (captured): arrows then Enter, Esc for No.
        assert_eq!(exec.cursor_on.as_deref(), Some("1"));
        assert_eq!(exec.keys_for["1"], ["enter"]);
        assert_eq!(exec.keys_for["2"], ["down", "enter"]);
        assert_eq!(exec.keys_for["3"], ["esc"]);
        let moved = codex_prompt("exec-approval-shell/screens/02-moved-down");
        assert_eq!(moved.ask.id, exec.ask.id);
        assert_eq!(moved.cursor_on.as_deref(), Some("2"));
        assert_eq!(moved.keys_for["1"], ["up", "enter"]);
        let patch = codex_prompt("patch-approval/screens/01-first-option");
        assert_eq!(patch.ask.command.as_deref(), Some("/work/demo/notes.txt"));
        assert_eq!(patch.keys_for["2"], ["down", "enter"]);
        for name in [
            "exec-approval-shell/screens/03-after-yes",
            "exec-approval-shell/screens/04-after-digit-3",
            "patch-approval/screens/03-after-y-hotkey",
        ] {
            assert_eq!(parse_prompt(AgentKind::Codex, &codex(name)), None, "{name}");
        }
    }

    #[test]
    fn a_codex_question_announced_in_the_strip_is_shown_and_opens_the_picker() {
        let strip = codex_prompt("question-single/screens/01-queued-banner");
        assert_eq!(strip.ask.kind, AskKind::Question);
        assert_eq!(strip.ask.subject, "Which colour should the test banner be?");
        let labels: Vec<_> = strip.ask.choices.iter().map(|c| c.label.as_str()).collect();
        assert_eq!(labels, ["Red", "Green", "Blue"]);
        assert_eq!(strip.opener, Some(vec!["shift+left".to_string()]));
        assert!(strip.ask.choices.iter().all(|c| !c.primary));
        // The same question once the picker is open: the same id, no opener, no Other.
        let picker = codex_prompt("question-single/screens/02-first-option");
        assert_eq!(picker.opener, None);
        assert_eq!(picker.ask.id, strip.ask.id);
        let labels: Vec<_> = picker
            .ask
            .choices
            .iter()
            .map(|c| c.label.as_str())
            .collect();
        assert_eq!(labels, ["Red", "Green", "Blue"]);
        assert_eq!(picker.cursor_on.as_deref(), Some("1"));
        assert_eq!(picker.keys_for["3"], ["down", "down", "enter"]);
        assert!(!picker.keys_for.contains_key("4"));
        let moved = codex_prompt("question-single/screens/03-moved-down");
        assert_eq!(moved.keys_for["1"], ["up", "enter"]);
        assert_eq!(moved.ask.id, strip.ask.id);
        assert_eq!(
            parse_prompt(
                AgentKind::Codex,
                &codex("question-single/screens/04-after-answer")
            ),
            None
        );
    }

    #[test]
    fn codex_asks_several_questions_one_after_another() {
        let strip = codex_prompt("question-multi-as-three/screens/01-queued-banner");
        assert_eq!(strip.ask.subject, "Include cheese?");
        assert!(strip.opener.is_some());
        let first = codex_prompt("question-multi-as-three/screens/02-first-question");
        assert_eq!(first.ask.subject, "Include cheese?");
        assert_eq!(first.ask.id, strip.ask.id);
        assert!(first.follows, "two more questions follow");
        let second = codex_prompt("question-multi-as-three/screens/03-second-question");
        assert_eq!(second.ask.subject, "Include ham?");
        assert!(second.follows);
        assert_ne!(second.ask.id, first.ask.id);
        let third = codex_prompt("question-multi-as-three/screens/04-third-question");
        assert!(!third.follows, "the last one");
    }

    #[test]
    fn codex_prompts_inside_tool_output_are_not_prompts() {
        for name in [
            "question-single/screens/02-first-option",
            "question-single/screens/01-queued-banner",
            "exec-approval-shell/screens/01-first-option",
            "trust-folder/screens/01-first-option",
        ] {
            let indented: String = codex(name).lines().map(|l| format!("    {l}\n")).collect();
            let quoted = format!(
                "• Ran cat prompt.txt\n  └ {}\n\n› Ask Codex to do anything\n  ? for shortcuts\n",
                indented.trim_start()
            );
            assert_eq!(parse_prompt(AgentKind::Codex, &quoted), None, "{name}");
        }
    }

    #[test]
    fn codex_trust_is_high_risk_names_its_folder_and_moves_then_enters() {
        let p = codex_prompt("trust-folder/screens/01-first-option");
        assert_eq!(p.ask.kind, AskKind::Permission);
        assert_eq!(p.ask.subject, "/work/demo");
        assert_eq!(p.ask.risk, Risk::High);
        let choices: Vec<_> = p
            .ask
            .choices
            .iter()
            .map(|c| (c.label.as_str(), c.primary))
            .collect();
        assert_eq!(
            choices,
            [
                ("Trust and continue", true),
                ("Back to Agent Command Center", false)
            ]
        );
        assert_eq!(p.cursor_on.as_deref(), Some("1"));
        assert_eq!(p.keys_for["1"], ["enter"]);
        assert_eq!(p.keys_for["2"], ["down", "enter"]);
        let moved = codex_prompt("trust-folder/screens/02-moved-down");
        assert_eq!(moved.cursor_on.as_deref(), Some("2"));
        assert_eq!(moved.keys_for["1"], ["up", "enter"]);
        assert_eq!(moved.ask.id, p.ask.id, "the cursor is not part of the id");
        assert_eq!(
            parse_prompt(
                AgentKind::Codex,
                &codex("trust-folder/screens/03-after-trust")
            ),
            None
        );
    }

    #[test]
    fn agy_file_write_names_the_file_and_moves_then_enters() {
        let p = agy_prompt("file-write/screens/01-first-option");
        assert_eq!(p.ask.kind, AskKind::Permission);
        assert_eq!(p.ask.subject, "Allow creation of this file?");
        assert_eq!(p.ask.command.as_deref(), Some("/work/demo/hello.txt"));
        assert_eq!(p.ask.risk, Risk::Normal);
        let choices: Vec<_> = p
            .ask
            .choices
            .iter()
            .map(|c| (c.label.as_str(), c.primary))
            .collect();
        assert_eq!(
            choices,
            [("Yes, allow creation", true), ("No, deny creation", false)]
        );
        assert_eq!(p.keys_for["1"], ["enter"]);
        assert_eq!(p.keys_for["2"], ["down", "enter"]);
        // Off the first row the footer gains "tab Amend": still the same prompt.
        let moved = agy_prompt("file-write/screens/02-moved-down");
        assert_eq!(moved.cursor_on.as_deref(), Some("2"));
        assert_eq!(moved.keys_for["1"], ["up", "enter"]);
        assert_eq!(moved.ask.id, p.ask.id);
        // Another write to the same path with other content is another prompt.
        let second = agy_prompt("file-write/screens/04-second-write");
        assert_eq!(second.ask.command, p.ask.command);
        assert_ne!(second.ask.id, p.ask.id);
        // A write to a risky place is rated like the command.
        let risky = agy("file-write/screens/01-first-option")
            .replace("/work/demo/hello.txt", "/etc/sudoers");
        let risky = parse_prompt(AgentKind::Agy, &risky).unwrap();
        assert_eq!(risky.ask.risk, classify("/etc/sudoers"));
    }

    #[test]
    fn agy_two_questions_in_one_call_are_answered_one_after_the_other() {
        let first = agy_prompt("question-two/screens/01-first-question");
        assert_eq!(first.ask.kind, AskKind::Question);
        assert_eq!(first.ask.subject, "colour");
        let labels: Vec<_> = first.ask.choices.iter().map(|c| c.label.as_str()).collect();
        assert_eq!(labels, ["red", "green"]);
        assert!(first.ask.choices.iter().all(|c| c.unavailable.is_none()));
        assert_eq!(first.keys_for["2"], ["down", "enter"]);
        assert!(first.follows, "the second question follows");
        let moved = agy_prompt("question-two/screens/02-moved-down");
        assert_eq!(moved.ask.id, first.ask.id);
        assert_eq!(moved.keys_for["1"], ["up", "enter"]);

        let second = agy_prompt("question-two/screens/03-second-question");
        assert_eq!(second.ask.subject, "fruit");
        let labels: Vec<_> = second
            .ask
            .choices
            .iter()
            .map(|c| c.label.as_str())
            .collect();
        assert_eq!(labels, ["apple", "pear"]);
        assert!(!second.follows, "the last one submits them all");
        assert_ne!(second.ask.id, first.ask.id);
        assert_eq!(
            agy_prompt("question-two/screens/05-forward-again").ask.id,
            second.ask.id
        );
        assert_eq!(
            agy_prompt("question-two/screens/06-second-on-pear")
                .cursor_on
                .as_deref(),
            Some("2")
        );

        // Back on the first: its answer is marked, and it is still the same question.
        let back = agy_prompt("question-two/screens/04-back-to-first");
        assert_eq!(back.ask.id, first.ask.id);
        assert_eq!(back.ask.choices[0].label, "red");
    }

    #[test]
    fn agy_multi_with_the_cursor_on_write_in_is_still_the_same_prompt() {
        let on_write_in = agy_prompt("question-multi-enter/screens/05-cursor-on-writein");
        assert!(on_write_in.ask.multi);
        let m = on_write_in.multi.clone().unwrap();
        assert_eq!(m.cursor, 4);
        assert_eq!(m.rows, [true, false, false, false]);
        let open = agy_prompt("question-multi-enter/screens/01-open");
        assert_eq!(open.ask.id, on_write_in.ask.id);
        // The single-choice screen with the cursor there says "enter Write-in" too.
        let single = agy_prompt("question-single-writein/screens/01-cursor-on-writein");
        assert_eq!(single.cursor_on.as_deref(), Some("4"));
        assert_eq!(single.keys_for["1"], ["up", "up", "up", "enter"]);
        assert!(!single.keys_for.contains_key("4"));
    }

    #[test]
    fn agy_typed_write_in_text_is_never_an_option() {
        let single = agy("question-single/screens/01-first-option")
            .replace("4. Write-in...", "4. my own colour");
        let p = parse_prompt(AgentKind::Agy, &single).unwrap();
        let labels: Vec<_> = p.ask.choices.iter().map(|c| c.label.as_str()).collect();
        assert_eq!(labels, ["Red", "Green", "Blue"]);
        let multi = agy("question-multi/screens/01-first-option")
            .replace("4. Write-in...", "4. [x] my own topping");
        let p = parse_prompt(AgentKind::Agy, &multi).unwrap();
        assert_eq!(p.ask.choices.len(), 3);
        assert_eq!(p.multi.unwrap().rows, [false, false, false, true]);
    }

    #[test]
    fn agy_shows_a_long_command_whole_or_not_at_all() {
        let p = agy_prompt("shell-command-long/screens/02-very-long-command");
        let cmd = p.ask.command.unwrap();
        assert!(cmd.starts_with("echo seg00_"));
        assert!(
            cmd.ends_with("&& touch zzz-end2.txt"),
            "nothing is cut off the end"
        );
        // A command taller than what is read is not shown at all, never a clipped one.
        let tall = agy("shell-command/screens/01-first-option").replace(
            "Requesting permission for:\n",
            &format!(
                "Requesting permission for:\n{}",
                "   echo filler\n".repeat(60)
            ),
        );
        assert_eq!(parse_prompt(AgentKind::Agy, &tall), None);
    }

    #[test]
    fn a_quoted_codex_strip_is_not_a_prompt() {
        let strip = codex("question-single/screens/01-queued-banner");
        // Only the transcript's last lines, quoted as tool output, then the real composer.
        let tail: Vec<&str> = strip.lines().filter(|l| !l.trim().is_empty()).collect();
        let from = tail.iter().position(|l| l.starts_with("? Which")).unwrap();
        let end = tail.iter().position(|l| l.contains("shift+←")).unwrap();
        let quoted: String = tail[from..=end]
            .iter()
            .map(|l| format!("      {l}\n"))
            .collect();
        let text = format!(
            "• Ran cat strip.txt\n  └\n{quoted}\n› Ask Codex to do anything\n\n  GPT-6.2-Astra medium · /work/demo\n"
        );
        assert_eq!(parse_prompt(AgentKind::Codex, &text), None);
    }

    #[test]
    fn an_agent_bullet_is_not_a_codex_option() {
        let strip = codex("question-single/screens/01-queued-banner");
        // The agent says something between the options and "Working".
        let with = strip.replace(
            "• Working (37s",
            "• I will wait for your pick\n\n• Working (37s",
        );
        assert_eq!(parse_prompt(AgentKind::Codex, &with), None);
        // Above the question it is just transcript.
        let above = strip.replace("? Which colour", "• Note to self\n\n? Which colour");
        let p = parse_prompt(AgentKind::Codex, &above).unwrap();
        let labels: Vec<_> = p.ask.choices.iter().map(|c| c.label.as_str()).collect();
        assert_eq!(labels, ["Red", "Green", "Blue"]);
    }

    #[test]
    fn a_numbered_list_the_agent_printed_is_not_a_prompt() {
        let text = "● Here are the options:\n\n  1. First\n  2. Second\n  3. Third\n\n❯ \n";
        assert_eq!(parse_prompt(AgentKind::Claude, text), None);
    }

    #[test]
    fn kinds_without_a_parser_have_none() {
        assert_eq!(
            parse_prompt(
                AgentKind::Omp,
                &screen("claude/bash-permission/screens/05-blocked.txt")
            ),
            None
        );
    }

    #[test]
    fn a_command_wrapped_over_two_rows_is_rated_as_one_line() {
        let c = screen("claude/bash-permission/screens/05-blocked.txt").replace(
            "\n touch marker.txt && ls -la\n",
            "\n echo a && rm\n -rf build\n",
        );
        let p = parse_prompt(AgentKind::Claude, &c).unwrap();
        assert_eq!(p.ask.risk, Risk::High);
        let a = agy("shell-command/screens/01-first-option").replace(
            "\n   touch marker2.txt && ls\n",
            "\n   echo a && rm\n   -rf build\n",
        );
        let p = parse_prompt(AgentKind::Agy, &a).unwrap();
        assert_eq!(p.ask.risk, Risk::High);
    }
}
