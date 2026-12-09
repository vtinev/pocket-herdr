//! What a working agent shows on screen that its log does not have yet.

use crate::AgentKind;

/// The most of the live part that is sent: what it is doing now, not the whole turn.
pub const LIVE_LINES: usize = 12;

/// Whether the agent's screen is worth reading while it works: its log lags.
pub fn has_live(kind: AgentKind) -> bool {
    matches!(kind, AgentKind::Agy)
}

/// The live part of a working agent's screen, or `None` when the agent has none or
/// shows nothing yet.
pub fn live_text(kind: AgentKind, screen: &str) -> Option<String> {
    match kind {
        // Antigravity logs a step only once it has finished: a long one is silent there.
        AgentKind::Agy => agy(screen),
        // Keep in step with `has_live`.
        _ => None,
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

/// One screen line as text: no spinner frame or status glyph, no reply indent.
fn tidy(l: &str) -> String {
    let mut chars = l.chars();
    let line = match chars.next() {
        // A braille spinner frame changes every read: it is not news.
        Some(c) if ('\u{2800}'..='\u{28FF}').contains(&c) => chars.as_str().trim(),
        Some('▸' | '●' | '○' | '✓' | '✗' | '•') => chars.as_str().trim(),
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
    fn agents_whose_log_streams_have_no_live_part() {
        assert_eq!(
            live_text(AgentKind::Claude, &screen(&["⣷  Generating..."])),
            None
        );
    }
}
