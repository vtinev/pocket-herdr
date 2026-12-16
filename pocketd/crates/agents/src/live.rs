//! What a working agent shows on screen that its log does not have yet.

use crate::AgentKind;

/// The most of the live part that is sent: what it is doing now, not the whole turn.
pub const LIVE_LINES: usize = 12;

/// Whether the agent's screen is worth reading while it works: its log lags.
pub fn has_live(kind: AgentKind) -> bool {
    matches!(kind, AgentKind::Agy | AgentKind::Claude | AgentKind::Codex)
}

/// The live part of a working agent's screen, or `None` when the agent has none or
/// shows nothing yet.
pub fn live_text(kind: AgentKind, screen: &str) -> Option<String> {
    match kind {
        // Antigravity logs a step only once it has finished: a long one is silent there.
        AgentKind::Agy => agy(screen),
        // Their logs lag the turn: the status line (time, tokens), the step and the
        // subagents show only on the screen.
        AgentKind::Claude => claude(screen),
        AgentKind::Codex => codex(screen),
        // Keep in step with `has_live`.
        _ => None,
    }
}

/// Whether the screen shows the agent at work: its live part, or for Claude a footer that
/// offers to interrupt. Claude 2.1.348 draws no status line while it streams a long
/// answer; only its footer ("… · esc to interrupt") says it is busy.
pub fn shows_working(kind: AgentKind, screen: &str) -> bool {
    let footer = screen.lines().rfind(|l| !l.trim().is_empty()).unwrap_or("");
    match kind {
        // agy keeps its last reply above the input when done: only its footer says it is
        // busy ("esc to cancel"; "? for shortcuts" when idle, seen in agy 1.5.32).
        AgentKind::Agy => footer.starts_with("esc to cancel"),
        AgentKind::Claude => {
            live_text(kind, screen).is_some() || footer.trim_end().ends_with("esc to interrupt")
        }
        _ => live_text(kind, screen).is_some(),
    }
}

/// Antigravity: what follows the submitted prompt, above the input box (a separator, the
/// `>` line, a separator).
fn agy(screen: &str) -> Option<String> {
    let lines: Vec<&str> = screen.lines().map(str::trim_end).collect();
    let seps: Vec<usize> = (0..lines.len())
        .filter(|&i| lines[i].starts_with("────"))
        .collect();
    if seps.len() < 2 {
        return None;
    }
    let end = seps[seps.len() - 2];
    let start = if seps.len() >= 3 {
        seps[seps.len() - 3] + 1
    } else {
        0
    };
    let mut region = &lines[start..end];
    if let Some(p) = region
        .iter()
        .rposition(|l| l.starts_with("> ") || *l == ">")
    {
        region = &region[p + 1..];
        // A long prompt wraps onto lines that start at the margin; what the agent
        // shows starts with a glyph or is indented.
        let first = region
            .iter()
            .position(|l| l.is_empty() || !l.starts_with(|c: char| c.is_ascii_graphic()))
            .unwrap_or(region.len());
        region = &region[first..];
    }
    let mut out: Vec<String> = Vec::new();
    for l in region {
        if l.trim_start().starts_with("└ Tip:") {
            continue;
        }
        let line = tidy(l);
        if line.is_empty() && out.last().is_none_or(|p| p.is_empty()) {
            continue;
        }
        out.push(line);
    }
    while out.last().is_some_and(|l| l.is_empty()) {
        out.pop();
    }
    if out.is_empty() {
        return None;
    }
    let from = out.len().saturating_sub(LIVE_LINES);
    Some(out[from..].join("\n"))
}

/// A fresh spinner frame leads Claude's status line.
const CLAUDE_SPINNERS: [char; 7] = ['✻', '✶', '✳', '✢', '✽', '·', '*'];

/// The most subagent rows shown: the rest are one tap away in the chat.
const MAX_SUBAGENT_ROWS: usize = 3;

/// The most result rows (`⎿`) of the step shown: its title says what it is.
const MAX_STEP_RESULTS: usize = 2;

/// Claude: the status line above the input box (`✻ Considering… (14s · ↓ 593 tokens)`) as
/// the head, then the step it is in (its title and the result lines under it), then the
/// subagents listed under the box. `None` when no status line shows: it is idle or done.
fn claude(screen: &str) -> Option<String> {
    let lines: Vec<&str> = screen.lines().map(str::trim_end).collect();
    let seps: Vec<usize> = (0..lines.len())
        .filter(|&i| lines[i].starts_with("────"))
        .collect();
    if seps.len() < 2 {
        return None;
    }
    let (top, bottom) = (seps[seps.len() - 2], seps[seps.len() - 1]);
    // The status line is the last thing above the box: blank rows and the hint aligned to
    // the right edge (`◐ medium · /effort`) may sit between, and the screen is as tall as
    // the terminal, so the gap can be long.
    let status = (0..top)
        .rev()
        .find(|&i| !(lines[i].trim().is_empty() || lines[i].starts_with(&" ".repeat(20))))
        .filter(|&i| {
            let mut chars = lines[i].chars();
            match (chars.next(), chars.next()) {
                (Some(g), Some(' ')) if CLAUDE_SPINNERS.contains(&g) => {
                    let rest = chars.as_str();
                    // A reply that ends in `* Loading…` is not one: a status has its clock.
                    (rest.contains('…') && has_elapsed(rest)) || rest.starts_with("Waiting for")
                }
                _ => false,
            }
        })?;
    let mut out = vec![tidy(lines[status])];
    let subagents: Vec<String> = lines[bottom + 1..]
        .iter()
        .filter(|l| l.trim_start().starts_with('◯'))
        .take(MAX_SUBAGENT_ROWS)
        .map(|l| columns(&tidy(l.trim_start())))
        .collect();
    out.extend(claude_step(&lines[..status]));
    out.extend(subagents);
    Some(out.join("\n"))
}

/// Whether the text holds a clock like `(14s`, `(1m 3s` or `(1h 3m 5s`.
fn has_elapsed(text: &str) -> bool {
    text.match_indices('(').any(|(i, _)| {
        let rest = &text[i + 1..];
        let digits = rest.chars().take_while(char::is_ascii_digit).count();
        digits > 0 && rest[digits..].starts_with(['h', 'm', 's'])
    })
}

/// A list item of a reply (`3. text`, `- text`), which is never a step title.
fn is_list_item(t: &str) -> bool {
    let digits = t.chars().take_while(char::is_ascii_digit).count();
    (digits > 0 && t[digits..].starts_with(". "))
        || ["- ", "* ", "• "].iter().any(|m| t.starts_with(m))
}

/// The step the agent is in, from the screen above the status line: its title (`Listing 1
/// directory…`, `Agent(…)`) and the first result rows under it (`⎿  $ ls`). Narration, such
/// as an old numbered reply, is not a step: a title needs result rows right under it, or
/// to be a `●` tool row.
fn claude_step(above: &[&str]) -> Vec<String> {
    let Some(last) = above.iter().rposition(|l| !l.trim().is_empty()) else {
        return Vec::new();
    };
    let mut results: Vec<&str> = Vec::new();
    // Indented rows that are not under a `⎿` are wrapped text of something else.
    let mut stray = false;
    let mut i = last + 1;
    let mut title = None;
    while i > 0 {
        i -= 1;
        let l = above[i];
        let t = l.trim_start();
        if t.is_empty() {
            break;
        }
        if t.starts_with('⎿') {
            results.push(t);
            stray = false;
        } else if l.starts_with("     ") {
            stray = true;
        } else {
            title = Some(t);
            break;
        }
    }
    results.reverse();
    let title = title.filter(|t| {
        !stray
            && !is_list_item(t)
            && (!results.is_empty()
                || (t.starts_with("● ")
                    && (t.ends_with('…')
                        || t.ends_with("...")
                        || (t.contains('(') && t.ends_with(')')))))
    });
    let Some(title) = title else {
        return Vec::new();
    };
    std::iter::once(title)
        .chain(results.into_iter().take(MAX_STEP_RESULTS))
        .map(tidy)
        .filter(|l| !l.is_empty())
        .collect()
}

/// Codex: `• Working (4s • esc to interrupt)` as the head, then the step line above it.
/// `None` when it is not working.
fn codex(screen: &str) -> Option<String> {
    let lines: Vec<&str> = screen.lines().map(str::trim_end).collect();
    let status = lines
        .iter()
        .rposition(|l| l.starts_with("• Working (") && l.contains("esc to interrupt"))?;
    let head = lines[status].replace(" • esc to interrupt", "");
    let head = head.split(" · /ps to view").next().unwrap_or(&head);
    let mut out = vec![tidy(head)];
    let step: Vec<String> = lines[..status]
        .iter()
        .rev()
        .skip_while(|l| l.trim().is_empty())
        .take_while(|l| l.trim_start().starts_with('▸'))
        .map(|l| tidy(l.trim_start()))
        .collect();
    out.extend(step.into_iter().rev().take(LIVE_LINES - 1));
    Some(out.join("\n"))
}

/// A table row as one line: the gaps between its columns become separators.
fn columns(row: &str) -> String {
    let mut out = String::new();
    let mut gap = 0;
    for c in row.chars() {
        if c == ' ' {
            gap += 1;
            continue;
        }
        if gap > 0 && !out.is_empty() {
            out.push_str(if gap >= 2 { " · " } else { " " });
        }
        gap = 0;
        out.push(c);
    }
    out
}

/// One screen line as text: no spinner frame or status glyph, no reply indent.
fn tidy(l: &str) -> String {
    let mut chars = l.chars();
    let line = match chars.next() {
        // A braille spinner frame changes every read: it is not news.
        Some(c) if ('\u{2800}'..='\u{28FF}').contains(&c) => chars.as_str().trim(),
        Some('▸' | '●' | '○' | '✓' | '✗' | '•' | '◯' | '⎿') => {
            chars.as_str().trim()
        }
        Some(c) if CLAUDE_SPINNERS.contains(&c) && l[c.len_utf8()..].starts_with(' ') => {
            chars.as_str().trim()
        }
        _ => l.strip_prefix("  ").unwrap_or(l),
    };
    let line = line.trim_end_matches("(ctrl+o to expand)").trim_end();
    match line.strip_suffix("...") {
        Some(rest) => format!("{rest}…"),
        None => line.to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SEP: &str = "────────────────────────────────────────";

    fn screen(body: &[&str]) -> String {
        let mut lines = vec![
            "      ▄▀▀▄        Antigravity CLI 1.5.27",
            "     ▀▀▀▀▀▀       someone (plan)",
            SEP,
            "> <hc from=\"t1\">write the numbers one to forty as words",
        ];
        lines.extend_from_slice(body);
        lines.extend_from_slice(&[SEP, ">", SEP, "esc to cancel", ""]);
        lines.join("\n")
    }

    #[test]
    fn agy_generating_is_shown_without_the_spinner_frame() {
        let a = live_text(AgentKind::Agy, &screen(&["⣷  Generating..."]));
        let b = live_text(AgentKind::Agy, &screen(&["⣯  Generating..."]));
        assert_eq!(a.as_deref(), Some("Generating…"));
        assert_eq!(a, b, "a spinner frame is not a change");
    }

    #[test]
    fn agy_is_working_only_while_its_footer_offers_to_cancel() {
        let read = |n: &str| {
            let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
            std::fs::read_to_string(root.join("../../../fixtures/agy/live").join(n)).unwrap()
        };
        assert!(!shows_working(AgentKind::Agy, &read("01-idle-fresh.txt")));
        assert!(shows_working(
            AgentKind::Agy,
            &read("02-working-generating.txt")
        ));
        assert!(!shows_working(AgentKind::Agy, &read("03-done.txt")));
    }

    #[test]
    fn agy_reply_on_screen_is_live_before_the_log_has_it() {
        let s = screen(&[
            "▸ Thought for 9s",
            "  one",
            "  two",
            "",
            "└ Tip: Use /tasks to see background tasks and their status.",
        ]);
        assert_eq!(
            live_text(AgentKind::Agy, &s).as_deref(),
            Some("Thought for 9s\none\ntwo")
        );
    }

    #[test]
    fn agy_keeps_only_the_last_lines() {
        let words: Vec<String> = (1..=40).map(|n| format!("  n{n}")).collect();
        let mut body = vec!["▸ Thought for 2s"];
        body.extend(words.iter().map(String::as_str));
        let live = live_text(AgentKind::Agy, &screen(&body)).unwrap();
        let lines: Vec<&str> = live.lines().collect();
        assert_eq!(lines.len(), LIVE_LINES);
        assert_eq!(lines.last(), Some(&"n40"));
    }

    #[test]
    fn agy_with_the_prompt_scrolled_away_still_shows_the_reply() {
        let s = ["  n38", "  n39", "  n40", SEP, ">", SEP, "esc to cancel"].join("\n");
        assert_eq!(
            live_text(AgentKind::Agy, &s).as_deref(),
            Some("n38\nn39\nn40")
        );
    }

    #[test]
    fn nothing_after_the_prompt_is_nothing_live() {
        assert_eq!(live_text(AgentKind::Agy, &screen(&[])), None);
        assert_eq!(live_text(AgentKind::Agy, ""), None);
    }

    #[test]
    fn agents_without_a_live_part_show_nothing() {
        assert_eq!(
            live_text(AgentKind::Opencode, &screen(&["⣷  Generating..."])),
            None
        );
        assert!(!has_live(AgentKind::Omp));
    }

    /// A screen captured from a real agent (`fixtures/*/live`).
    macro_rules! captured {
        ($agent:literal, $name:literal) => {
            include_str!(concat!(
                "../../../../fixtures/",
                $agent,
                "/live/",
                $name,
                ".txt"
            ))
        };
    }

    fn claude_live(screen: &str) -> Vec<String> {
        live_text(AgentKind::Claude, screen)
            .unwrap_or_else(|| panic!("no live text in\n{screen}"))
            .lines()
            .map(String::from)
            .collect()
    }

    fn codex_live(screen: &str) -> Vec<String> {
        live_text(AgentKind::Codex, screen)
            .unwrap_or_else(|| panic!("no live text in\n{screen}"))
            .lines()
            .map(String::from)
            .collect()
    }

    #[test]
    fn a_claude_streaming_without_a_status_line_still_shows_working() {
        let streaming = captured!("claude", "09-streaming-no-status-line");
        assert_eq!(live_text(AgentKind::Claude, streaming), None);
        assert!(shows_working(AgentKind::Claude, streaming));
        assert!(shows_working(
            AgentKind::Claude,
            captured!("claude", "04-status-reading")
        ));
        assert!(!shows_working(
            AgentKind::Claude,
            captured!("claude", "08-idle-done")
        ));
        // The footer of another agent says nothing about Claude's.
        assert!(!shows_working(AgentKind::Omp, streaming));
    }

    #[test]
    fn claude_live_shows_status_with_time_and_tokens() {
        let lines = claude_live(captured!("claude", "05-status-and-subagent"));
        assert_eq!(lines[0], "Perusing… (8s · ↓ 483 tokens · thinking)");
        let lines = claude_live(captured!("claude", "01-step-ls"));
        assert_eq!(
            lines[0],
            "Transfiguring… (8s · ↓ 339 tokens · thought for 2s)"
        );
        // The spinner frame changes every read: it is not part of the text.
        assert!(lines.iter().all(|l| !l.starts_with(['·', '✻', '✽', '✶'])));
        let lines = claude_live(captured!("claude", "06-waiting-for-agent"));
        assert_eq!(lines[0], "Waiting for 1 background agent to finish");
    }

    #[test]
    fn claude_live_shows_the_current_step() {
        let lines = claude_live(captured!("claude", "01-step-ls"));
        assert_eq!(&lines[1..], ["Listing 1 directory…", "$ ls"]);
        let lines = claude_live(captured!("claude", "04-status-reading"));
        assert_eq!(
            &lines[1..],
            ["Reading 1 file, running 1 shell command…", "README.md"]
        );
        let lines = claude_live(captured!("claude", "02-step-shell-loop"));
        assert!(
            lines.contains(&"Printing six steps, three seconds apart · 8s".to_string()),
            "{lines:?}"
        );
        assert!(
            lines.contains(
                &"$ for i in 1 2 3 4 5 6; do echo step $i; sleep 3; done (9s · 3 lines)"
                    .to_string()
            ),
            "{lines:?}"
        );
        let lines = claude_live(captured!("claude", "03-step-agent"));
        assert_eq!(lines[1], "Agent(Summarise README in two sentences)");
    }

    #[test]
    fn claude_live_lists_running_subagents() {
        let lines = claude_live(captured!("claude", "05-status-and-subagent"));
        let row = lines.last().unwrap();
        assert!(
            row.starts_with("general-purpose · Read fakes and tick loop"),
            "{row}"
        );
        // The main thread's own row is not a subagent.
        assert!(lines.iter().all(|l| l != "main"), "{lines:?}");
        let lines = claude_live(captured!("claude", "07-subagent-row-changes"));
        assert!(
            lines
                .last()
                .unwrap()
                .starts_with("general-purpose · Reading home_fakes.dart"),
            "{lines:?}"
        );
    }

    #[test]
    fn claude_live_drops_the_input_box_and_footer() {
        for name in [
            captured!("claude", "01-step-ls"),
            captured!("claude", "05-status-and-subagent"),
            captured!("claude", "06-waiting-for-agent"),
        ] {
            let text = live_text(AgentKind::Claude, name).unwrap();
            for noise in [
                "❯",
                "────",
                "⏵⏵",
                "shift+tab",
                "esc to interrupt",
                "to manage",
                "/effort",
            ] {
                assert!(!text.contains(noise), "{noise:?} in\n{text}");
            }
            assert!(text.lines().count() <= LIVE_LINES);
        }
    }

    #[test]
    fn a_codex_reply_mentioning_esc_is_not_working() {
        assert_eq!(codex("• Done. Press esc to interrupt a run.\n\n› \n"), None);
    }

    #[test]
    fn codex_live_shows_status_and_step() {
        let lines = codex_live(captured!("codex", "01-listing"));
        assert_eq!(lines, ["Working (7s)", "3 tool calls · Listed files in ."]);
        let lines = codex_live(captured!("codex", "02-background-terminal"));
        assert_eq!(lines[0], "Working (13s) · 1 background terminal running");
        assert_eq!(
            lines[1],
            "4 tool calls · Running for i in 1 2 3 4 5; do echo tick $i; sleep 3; done"
        );
        let lines = codex_live(captured!("codex", "03-explored"));
        assert_eq!(&lines[1..], ["Explored files · ran 1 command"]);
        let text = lines.join("\n");
        assert!(!text.contains("esc to interrupt") && !text.contains('›'));
    }

    const SEP_LINE: &str = "────────────────────────────────────────";

    /// A Claude screen: `above` rows, the status, then the box and `below` rows.
    fn claude_screen(above: &[&str], status: &str, below: &[&str]) -> String {
        let mut lines: Vec<&str> = above.to_vec();
        lines.extend(["", status, "", SEP_LINE, "❯", SEP_LINE, "  ⏵⏵ auto mode on"]);
        lines.extend_from_slice(below);
        lines.join("\n")
    }

    #[test]
    fn an_old_numbered_reply_is_not_the_current_step() {
        let s = claude_screen(
            &[
                "● Plan:",
                "  1. Read the file…",
                "  2. Update the config",
                "     so that it works…",
            ],
            "✻ Waiting for 1 background agent to finish",
            &[],
        );
        assert_eq!(
            live_text(AgentKind::Claude, &s).as_deref(),
            Some("Waiting for 1 background agent to finish")
        );
    }

    #[test]
    fn the_step_title_survives_long_output_and_many_subagents() {
        let s = claude_screen(
            &[
                "● Listing 1 directory…",
                "  ⎿  one",
                "  ⎿  two",
                "  ⎿  three",
                "  ⎿  four",
            ],
            "✻ Considering… (3s · ↓ 5 tokens)",
            &[
                "  ● main",
                "  ◯ a  one",
                "  ◯ b  two",
                "  ◯ c  three",
                "  ◯ d  four",
            ],
        );
        let lines = claude_live(&s);
        assert_eq!(
            lines,
            [
                "Considering… (3s · ↓ 5 tokens)",
                "Listing 1 directory…",
                "one",
                "two",
                "a · one",
                "b · two",
                "c · three"
            ]
        );
    }

    #[test]
    fn a_bullet_ending_in_an_ellipsis_is_not_a_status() {
        let s = claude_screen(&["● Done. Next:"], "* Loading…", &[]);
        assert_eq!(live_text(AgentKind::Claude, &s), None);
    }

    #[test]
    fn an_hour_long_run_still_has_a_status() {
        let s = claude_screen(&[], "✻ Considering… (1h 3m 5s · ↓ 12.4k tokens)", &[]);
        assert_eq!(
            live_text(AgentKind::Claude, &s).as_deref(),
            Some("Considering… (1h 3m 5s · ↓ 12.4k tokens)")
        );
    }

    #[test]
    fn a_lone_list_item_with_an_ellipsis_is_not_a_step() {
        for item in ["  3. Check it…", "  - Check it…", "  • Check it…"] {
            let s = claude_screen(
                &["● Next:", item],
                "✻ Waiting for 1 background agent to finish",
                &[],
            );
            assert_eq!(
                live_text(AgentKind::Claude, &s).as_deref(),
                Some("Waiting for 1 background agent to finish"),
                "{item}"
            );
        }
    }

    #[test]
    fn an_idle_screen_has_no_live_text() {
        assert_eq!(
            live_text(AgentKind::Claude, captured!("claude", "08-idle-done")),
            None
        );
        assert_eq!(
            live_text(AgentKind::Codex, captured!("codex", "04-done")),
            None
        );
        assert_eq!(live_text(AgentKind::Claude, ""), None);
        assert_eq!(live_text(AgentKind::Codex, ""), None);
    }
}
