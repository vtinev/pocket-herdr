//! tmux as a backend: pane addresses, the list formats and what tmux prints for them.
//! A pane becomes a terminal record with the address `tmux-<n>` (pane id `%n`).
// Used from plan 04 on; the last of these items is used by plan 21, which removes this line.
#![allow(dead_code)]

use agents::AgentKind;
use std::collections::HashMap;
use std::ffi::OsString;
use std::process::Stdio;
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncReadExt};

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

/// How long one tmux command may take; `POCKET_TMUX_TIMEOUT_MS` changes it (tests).
pub const TMUX_TIMEOUT: Duration = Duration::from_secs(3);
/// The most stdout one tmux command may print (a long scrollback read).
pub const MAX_OUTPUT: usize = 4 * 1024 * 1024;
/// The most of stderr's first line kept for an error message, in characters.
const STDERR_LINE: usize = 200;

/// Why a tmux command gave no answer.
#[derive(Debug, Clone, PartialEq)]
pub enum TmuxError {
    /// The tmux binary is not there.
    Missing,
    /// No tmux server is running (nothing to list; never started by pocketd).
    NoServer,
    /// The pane named is gone.
    NoPane,
    /// tmux said something else went wrong: its first line of stderr.
    Failed(String),
    /// No answer within the timeout; the command was killed.
    Timeout,
}

/// Runs the tmux binary by argv, bounded in time and output. Never through a shell.
pub struct Tmux {
    program: OsString,
    timeout: Duration,
}

impl Tmux {
    /// `tmux` from `PATH`; `POCKET_TMUX` names another binary and `POCKET_TMUX_TIMEOUT_MS`
    /// another timeout (tests).
    pub fn from_env() -> Tmux {
        Tmux::from_vars(
            std::env::var_os("POCKET_TMUX"),
            std::env::var("POCKET_TMUX_TIMEOUT_MS").ok(),
        )
    }

    fn from_vars(program: Option<OsString>, timeout_ms: Option<String>) -> Tmux {
        let timeout = timeout_ms
            .and_then(|ms| ms.parse::<u64>().ok())
            .filter(|ms| *ms > 0)
            .map_or(TMUX_TIMEOUT, Duration::from_millis);
        Tmux {
            program: program
                .filter(|p| !p.is_empty())
                .unwrap_or_else(|| "tmux".into()),
            timeout,
        }
    }

    /// Run `tmux <args>` and return its stdout. stdin is closed; the process is killed
    /// when the timeout passes or stdout goes past [`MAX_OUTPUT`].
    pub async fn run(&self, args: &[&str]) -> Result<String, TmuxError> {
        let mut child = tokio::process::Command::new(&self.program)
            .args(args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true)
            .spawn()
            .map_err(|e| match e.kind() {
                std::io::ErrorKind::NotFound => TmuxError::Missing,
                _ => TmuxError::Failed(format!("cannot run tmux: {e}")),
            })?;
        let (Some(stdout), Some(stderr)) = (child.stdout.take(), child.stderr.take()) else {
            return Err(TmuxError::Failed("no pipes to tmux".into()));
        };
        let work = async {
            let (out, err) = tokio::join!(
                read_capped(stdout, MAX_OUTPUT),
                read_capped(stderr, 64 * 1024)
            );
            let out = out.ok_or_else(|| {
                TmuxError::Failed(format!("tmux printed more than {MAX_OUTPUT} bytes"))
            })?;
            let status = child
                .wait()
                .await
                .map_err(|e| TmuxError::Failed(e.to_string()))?;
            if status.success() {
                return Ok(String::from_utf8_lossy(&out).into_owned());
            }
            Err(classify(&err.unwrap_or_default(), status))
        };
        // On a timeout `work` is dropped with the child: kill_on_drop ends it.
        tokio::time::timeout(self.timeout, work)
            .await
            .unwrap_or(Err(TmuxError::Timeout))
    }
}

/// Everything `r` gives until it ends, or `None` once it gives more than `cap` bytes.
async fn read_capped(r: impl AsyncRead + Unpin, cap: usize) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    r.take(cap as u64 + 1).read_to_end(&mut out).await.ok()?;
    (out.len() <= cap).then_some(out)
}

/// What a failed tmux command's stderr means.
fn classify(stderr: &[u8], status: std::process::ExitStatus) -> TmuxError {
    let text = String::from_utf8_lossy(stderr);
    let line = text.lines().next().unwrap_or("").trim();
    if line.starts_with("no server running on") || line.starts_with("error connecting to") {
        TmuxError::NoServer
    } else if line.starts_with("can't find pane") {
        TmuxError::NoPane
    } else if line.is_empty() {
        TmuxError::Failed(format!("tmux failed ({status})"))
    } else {
        TmuxError::Failed(line.chars().take(STDERR_LINE).collect())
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

    /// An executable `tmux` in `dir` running `body` with `sh`. It is run once before it is
    /// returned, until the kernel lets it run: while another test's child still holds the
    /// file open for writing, running it fails with "Text file busy".
    fn fake(dir: &std::path::Path, body: &str) -> OsString {
        use std::os::unix::fs::PermissionsExt;
        let path = dir.join("tmux");
        let script = format!("#!/bin/sh\n[ -n \"$FAKE_PROBE\" ] && exit 0\n{body}\n");
        std::fs::write(&path, script).unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).unwrap();
        loop {
            match std::process::Command::new(&path)
                .env("FAKE_PROBE", "1")
                .status()
            {
                Err(e) if e.raw_os_error() == Some(26) => std::thread::yield_now(),
                other => break assert!(other.unwrap().success()),
            }
        }
        path.into_os_string()
    }

    fn tmux(dir: &std::path::Path, body: &str) -> Tmux {
        Tmux::from_vars(Some(fake(dir, body)), None)
    }

    #[tokio::test]
    async fn arguments_reach_tmux_one_by_one_and_stdout_comes_back() {
        let dir = tempfile::tempdir().unwrap();
        let t = tmux(dir.path(), r#"printf '%s\n' "$@""#);
        let out = t.run(&["list-panes", "-F", "#{pane_id} x;$(y)"]).await;
        assert_eq!(out, Ok("list-panes\n-F\n#{pane_id} x;$(y)\n".to_string()));
    }

    #[tokio::test]
    async fn stdin_is_closed() {
        let dir = tempfile::tempdir().unwrap();
        let t = tmux(dir.path(), "cat; echo done");
        assert_eq!(t.run(&[]).await, Ok("done\n".to_string()));
    }

    #[tokio::test]
    async fn a_missing_binary_is_missing() {
        let dir = tempfile::tempdir().unwrap();
        let t = Tmux::from_vars(Some(dir.path().join("nothing").into_os_string()), None);
        assert_eq!(t.run(&["-V"]).await, Err(TmuxError::Missing));
    }

    #[tokio::test]
    async fn stderr_says_which_error_it_is() {
        let dir = tempfile::tempdir().unwrap();
        let cases = [
            (
                "no server running on /tmp/tmux-1000/default",
                TmuxError::NoServer,
            ),
            (
                "error connecting to /tmp/tmux-1000/default (No such file or directory)",
                TmuxError::NoServer,
            ),
            ("can't find pane: %99", TmuxError::NoPane),
            (
                "unknown command: frobnicate",
                TmuxError::Failed("unknown command: frobnicate".into()),
            ),
        ];
        for (stderr, want) in cases {
            let t = tmux(
                dir.path(),
                &format!("echo \"{stderr}\" >&2; echo second >&2; exit 1"),
            );
            assert_eq!(t.run(&["x"]).await, Err(want), "{stderr}");
        }
        let t = tmux(dir.path(), "exit 3");
        assert_eq!(
            t.run(&[]).await,
            Err(TmuxError::Failed("tmux failed (exit status: 3)".into()))
        );
    }

    #[tokio::test]
    async fn a_long_stderr_line_is_cut() {
        let dir = tempfile::tempdir().unwrap();
        let t = tmux(dir.path(), "head -c 300 /dev/zero | tr '\\0' x >&2; exit 1");
        assert_eq!(t.run(&[]).await, Err(TmuxError::Failed("x".repeat(200))));
    }

    #[tokio::test]
    async fn a_tmux_that_hangs_times_out() {
        let dir = tempfile::tempdir().unwrap();
        let t = Tmux::from_vars(Some(fake(dir.path(), "exec sleep 600")), Some("200".into()));
        assert_eq!(t.run(&["list-sessions"]).await, Err(TmuxError::Timeout));
    }

    #[tokio::test]
    async fn endless_output_is_cut_off() {
        let dir = tempfile::tempdir().unwrap();
        let t = tmux(dir.path(), "exec yes xxxxxxxxxxxxxxx");
        assert_eq!(
            t.run(&[]).await,
            Err(TmuxError::Failed(format!(
                "tmux printed more than {MAX_OUTPUT} bytes"
            )))
        );
    }

    #[test]
    fn the_environment_names_the_binary_and_the_timeout() {
        let t = Tmux::from_vars(None, None);
        assert_eq!(
            (t.program.as_os_str(), t.timeout),
            ("tmux".as_ref(), TMUX_TIMEOUT)
        );
        let t = Tmux::from_vars(Some("/x/tmux".into()), Some("250".into()));
        assert_eq!(
            (t.program.as_os_str(), t.timeout),
            ("/x/tmux".as_ref(), Duration::from_millis(250))
        );
        for bad in ["", "0", "-5", "soon"] {
            assert_eq!(
                Tmux::from_vars(None, Some(bad.into())).timeout,
                TMUX_TIMEOUT
            );
        }
        assert_eq!(Tmux::from_vars(Some("".into()), None).program, "tmux");
    }
}
