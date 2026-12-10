/// Tool output shown on the phone is cut to its last 4 KiB.
pub const TOOL_OUTPUT_TAIL: usize = 4096;

/// The last `max` bytes of `s`, cut on a char boundary, and whether anything was cut.
pub fn tail_bytes(s: &str, max: usize) -> (String, bool) {
    if s.len() <= max {
        return (s.to_string(), false);
    }
    let mut start = s.len() - max;
    while !s.is_char_boundary(start) {
        start += 1;
    }
    (s[start..].to_string(), true)
}

/// Epoch milliseconds of an ISO 8601 UTC timestamp like `2026-12-09T11:33:52.205Z`.
pub fn parse_iso_ms(s: &str) -> Option<u64> {
    let (date, time) = s.trim_end_matches('Z').split_once('T')?;
    let mut d = date.split('-').map(|p| p.parse::<i64>().ok());
    let (y, m, day) = (d.next()??, d.next()??, d.next()??);
    let (hms, frac) = time.split_once('.').unwrap_or((time, ""));
    let mut t = hms.split(':').map(|p| p.parse::<i64>().ok());
    let (hh, mm, ss) = (t.next()??, t.next()??, t.next()??);
    let millis: i64 = if frac.is_empty() {
        0
    } else {
        format!("{:0<3}", &frac[..frac.len().min(3)]).parse().ok()?
    };
    // Days since 1970-01-01 (Howard Hinnant's civil-from-days, inverted).
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let doy = (153 * (if m > 2 { m - 3 } else { m + 9 }) + 2) / 5 + day - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146_097 + doe - 719_468;
    let ms = ((days * 24 + hh) * 60 + mm) * 60 * 1000 + ss * 1000 + millis;
    u64::try_from(ms).ok()
}

/// The text inside Claude Code's wrapper for a long paste
/// (`<pasted_content id="…">\n…\n</pasted_content id="…">`), or `s` trimmed.
pub fn unwrap_pasted(s: &str) -> &str {
    let t = s.trim();
    let Some(rest) = t.strip_prefix("<pasted_content") else {
        return t;
    };
    let Some(open_end) = rest.find('>') else {
        return t;
    };
    let body = &rest[open_end + 1..];
    match body.rfind("</pasted_content") {
        Some(close) => body[..close].trim(),
        None => t,
    }
}

/// Whether `logged` (a user message from an agent's log) is the message `sent`: the
/// same words, ignoring spacing, Claude's paste wrapper, and photo paths, which an
/// agent may turn into `[Image #n]`.
pub fn same_message(sent: &str, logged: &str) -> bool {
    fn words(s: &str) -> Vec<&str> {
        let photo = |w: &str| {
            let l = w.to_ascii_lowercase();
            (w.starts_with('/') || w.starts_with('~'))
                && [".png", ".jpg", ".jpeg", ".gif", ".webp"]
                    .iter()
                    .any(|e| l.ends_with(e))
        };
        let s = unwrap_pasted(s);
        // `[Image #1]` is two words once split on spaces.
        let mut out = Vec::new();
        let mut it = s.split_whitespace().peekable();
        while let Some(w) = it.next() {
            if w == "[Image"
                && it
                    .peek()
                    .is_some_and(|n| n.starts_with('#') && n.ends_with(']'))
            {
                it.next();
                continue;
            }
            if !photo(w) {
                out.push(w);
            }
        }
        out
    }
    let sent = words(sent);
    !sent.is_empty() && sent == words(logged)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn same_message_ignores_the_paste_wrapper_and_spacing() {
        let logged = "\n\n<pasted_content id=\"b394\">\nReply  with\njust: ok \n</pasted_content id=\"b394\">\n";
        assert!(same_message("Reply with just: ok", logged));
        assert!(same_message("a\n\nb", "a b"));
        assert!(!same_message("yes", "no"));
        assert!(!same_message("yes", "yes please"));
    }

    #[test]
    fn same_message_ignores_photo_paths_and_their_chips() {
        assert!(same_message(
            "look at this /home/u/files/t5b/scaled_1.jpg /tmp/b.PNG",
            "look at this [Image #1] [Image #2]"
        ));
        assert!(same_message("look /a/b.jpeg", "look /a/b.jpeg"));
        assert!(!same_message("/a/b.jpg", "something else"));
    }

    #[test]
    fn unwrap_pasted_keeps_only_the_text() {
        let logged =
            "\n\n<pasted_content id=\"b394\">\nhello\nthere\n</pasted_content id=\"b394\">\n";
        assert_eq!(unwrap_pasted(logged), "hello\nthere");
        assert_eq!(unwrap_pasted("plain"), "plain");
    }

    #[test]
    fn tail_keeps_the_end_and_flags_the_cut() {
        let (t, cut) = tail_bytes("abcdef", 3);
        assert_eq!((t.as_str(), cut), ("def", true));
        let (t, cut) = tail_bytes("abc", 3);
        assert_eq!((t.as_str(), cut), ("abc", false));
    }

    #[test]
    fn tail_never_splits_a_char() {
        let s = "aé€b"; // 1 + 2 + 3 + 1 bytes
        let (t, cut) = tail_bytes(s, 5);
        assert!(cut);
        assert!(t.len() <= 5);
        assert!(s.ends_with(&t));
    }

    #[test]
    fn iso_timestamps_parse_to_epoch_ms() {
        assert_eq!(parse_iso_ms("1970-01-01T00:00:00.000Z"), Some(0));
        assert_eq!(
            parse_iso_ms("2026-12-09T11:33:52.205Z"),
            Some(1796816032205)
        );
        assert_eq!(parse_iso_ms("2026-12-09T11:33:52Z"), Some(1796816032000));
        assert_eq!(parse_iso_ms("not a time"), None);
    }
}
