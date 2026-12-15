//! tmux as a backend: pane addresses, the list formats and what tmux prints for them.
//! A pane becomes a terminal record with the address `tmux-<n>` (pane id `%n`).
// Used from plan 04 on; the last of these items is used by plan 21, which removes this line.
#![allow(dead_code)]

use agents::AgentKind;
use std::collections::HashMap;

/// One line per pane: only numbers, so nothing a program can set lands in a field.
pub const LIST_FORMAT: &str = "#{pane_id} #{pane_pid} #{pane_dead} #{pid} #{start_time}";
/// One line per pane: the pane id first, then the title (tmux never puts a newline in it).
pub const TITLE_FORMAT: &str = "#{pane_id} #{pane_title}";

/// A tmux server's identity: its pid and when it started (epoch seconds). Pane ids start
/// again at `%0` when the server restarts; these two change with it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Server {
    pub pid: i32,
    pub start: u64,
}

impl Server {
    /// `<pid>-<start>`, as the `tmux-server` label carries it.
    pub fn label(&self) -> String {
        format!("{}-{}", self.pid, self.start)
    }
}

/// One line of `list-panes -a -F LIST_FORMAT`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PaneRow {
    pub pane: u32,
    pub pane_pid: i32,
    pub dead: bool,
    pub server: Server,
}

/// `1`–`9` ASCII digits with no leading zero (a lone `0` is fine), as a number.
fn number(s: &str) -> Option<u32> {
    let ok = !s.is_empty()
        && s.len() <= 9
        && s.bytes().all(|b| b.is_ascii_digit())
        && (s == "0" || !s.starts_with('0'));
    if ok {
        s.parse().ok()
    } else {
        None
    }
}

/// The pane number of an address: `tmux-7` → `7`. Anything else (an hc address) → `None`.
pub fn pane_of(address: &str) -> Option<u32> {
    number(address.strip_prefix("tmux-")?)
}

/// The address of a tmux pane id: `%7` → `tmux-7`.
pub fn address_of(pane_id: &str) -> Option<String> {
    let n = number(pane_id.strip_prefix('%')?)?;
    Some(format!("tmux-{n}"))
}

/// The pane number of a pane id: `%7` → `7`.
fn pane_number(pane_id: &str) -> Option<u32> {
    number(pane_id.strip_prefix('%')?)
}

fn parse_row(line: &str) -> Option<PaneRow> {
    let f: Vec<&str> = line.split(' ').collect();
    if f.len() != 5 {
        return None;
    }
    let pane = pane_number(f[0])?;
    let pane_pid: i32 = f[1].parse().ok().filter(|p| *p > 0)?;
    let dead = match f[2] {
        "0" => false,
        "1" => true,
        _ => return None,
    };
    let pid: i32 = f[3].parse().ok().filter(|p| *p > 0)?;
    let start: u64 = f[4].parse().ok()?;
    Some(PaneRow {
        pane,
        pane_pid,
        dead,
        server: Server { pid, start },
    })
}

/// The rows of `list-panes -a -F LIST_FORMAT`, in tmux's order. A line that is not exactly
/// five well-formed fields is left out. A pane listed again (a window linked into several
/// sessions) is kept once, where it first appears.
pub fn parse_rows(text: &str) -> Vec<PaneRow> {
    let mut out: Vec<PaneRow> = Vec::new();
    for row in text.lines().filter_map(parse_row) {
        if !out.iter().any(|r| r.pane == row.pane) {
            out.push(row);
        }
    }
    out
}

/// The titles of `list-panes -a -F TITLE_FORMAT` for the panes in `panes`: each line is
/// `%<n> <title>`. A line whose pane is not in `panes` is left out; the first line of a
/// pane wins.
pub fn parse_titles(text: &str, panes: &[u32]) -> HashMap<u32, String> {
    let mut out = HashMap::new();
    for line in text.lines() {
        let (id, title) = line.split_once(' ').unwrap_or((line, ""));
        let Some(pane) = pane_number(id) else {
            continue;
        };
        if panes.contains(&pane) {
            out.entry(pane).or_insert_with(|| title.to_string());
        }
    }
    out
}

/// The byte that stops an agent's turn in a tmux pane: Esc for an agent, Ctrl-C for a
/// shell or an unknown program.
pub fn stop_key(kind: AgentKind) -> &'static [u8] {
    match kind {
        AgentKind::Shell | AgentKind::Other => b"\x03",
        _ => b"\x1b",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pane_of_reads_only_tmux_addresses() {
        let cases: [(&str, Option<u32>); 12] = [
            ("tmux-0", Some(0)),
            ("tmux-7", Some(7)),
            ("tmux-123456789", Some(123456789)),
            ("tmux-1234567890", None),
            ("tmux-07", None),
            ("tmux-", None),
            ("tmux--1", None),
            ("tmux-+1", None),
            ("tmux-7 ", None),
            ("tmux-٣", None),
            ("t2p", None),
            ("TMUX-7", None),
        ];
        for (address, want) in cases {
            assert_eq!(pane_of(address), want, "{address:?}");
        }
    }

    #[test]
    fn address_of_turns_a_pane_id_into_an_address() {
        assert_eq!(address_of("%7").as_deref(), Some("tmux-7"));
        assert_eq!(address_of("%0").as_deref(), Some("tmux-0"));
        assert_eq!(address_of("7"), None);
        assert_eq!(address_of("%07"), None);
        assert_eq!(address_of("%"), None);
        assert_eq!(address_of("@7"), None);
        assert_eq!(pane_of(&address_of("%42").unwrap()), Some(42));
    }

    /// Captured from tmux 3.5a: `%0` is listed twice, its window is linked into two sessions.
    const ROWS: &str = "%0 1299949 0 1299948 1797340742
%1 1299951 0 1299948 1797340742
%2 1299955 1 1299948 1797340742
%0 1299949 0 1299948 1797340742
";

    #[test]
    fn rows_are_parsed_once_per_pane_in_order() {
        let server = Server {
            pid: 1299948,
            start: 1797340742,
        };
        assert_eq!(
            parse_rows(ROWS),
            [
                PaneRow {
                    pane: 0,
                    pane_pid: 1299949,
                    dead: false,
                    server
                },
                PaneRow {
                    pane: 1,
                    pane_pid: 1299951,
                    dead: false,
                    server
                },
                PaneRow {
                    pane: 2,
                    pane_pid: 1299955,
                    dead: true,
                    server
                },
            ]
        );
        assert_eq!(server.label(), "1299948-1797340742");
    }

    #[test]
    fn a_malformed_row_is_left_out() {
        let text = "%3 10 0 9 100 extra
%4 10 2 9 100
%5 0 0 9 100
%6 10 0 -9 100
%7 10 0 9
7 10 0 9 100
%8  10 0 9 100

%9 10 0 9 100
";
        let rows = parse_rows(text);
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0].pane, 9);
    }

    #[test]
    fn titles_come_after_the_pane_id_and_unknown_panes_are_left_out() {
        // `%0` has an empty title; `%2`'s title holds a space, a pane id and Unicode.
        let text = "%0 \n%1 DESKTOP-ArcPC\n%2 hé %9 x\n%0 later\n%5 not asked\nnoise\n";
        let titles = parse_titles(text, &[0, 1, 2, 9]);
        assert_eq!(titles.len(), 3);
        assert_eq!(titles[&0], "");
        assert_eq!(titles[&1], "DESKTOP-ArcPC");
        assert_eq!(titles[&2], "hé %9 x");
        assert_eq!(parse_titles("%1", &[1])[&1], "");
    }

    #[test]
    fn the_stop_key_is_esc_for_agents_and_ctrl_c_for_shells() {
        assert_eq!(stop_key(AgentKind::Claude), b"\x1b");
        assert_eq!(stop_key(AgentKind::Codex), b"\x1b");
        assert_eq!(stop_key(AgentKind::Opencode), b"\x1b");
        assert_eq!(stop_key(AgentKind::Shell), b"\x03");
        assert_eq!(stop_key(AgentKind::Other), b"\x03");
    }
}
