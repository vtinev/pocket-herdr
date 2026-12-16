//! tmux as a backend: pane addresses, the list formats and what tmux prints for them.
//! A pane becomes a terminal record with the address `tmux-<n>` (pane id `%n`).

use agents::proc::Proc;
use agents::{Agent, AgentKind};
use hc::types::{Foreground, Terminal};
use std::collections::HashMap;
use std::ffi::OsString;
use std::path::Path;
use std::process::Stdio;
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncReadExt};

/// One line per pane: only numbers, so nothing a program can set lands in a field.
pub const LIST_FORMAT: &str = "#{pane_id} #{pane_pid} #{pane_dead} #{pid} #{start_time}";
/// One line per pane: the pane id, `window.pane`, then `session:title` (tmux never puts a
/// newline in either, nor a `:` in a session name).
pub const TITLE_FORMAT: &str =
    "#{pane_id} #{window_index}.#{pane_index} #{session_name}:#{pane_title}";
/// A pane's server and process, with the pane id to prove tmux found it: for a pane that
/// is gone `display-message` still answers (exit 0), with the pane's fields empty.
pub const IDENTITY_FORMAT: &str = "#{pid} #{start_time} #{pane_id} #{pane_pid}";
/// The identity, then what a viewer needs besides the text: the pane's size and cursor.
pub const SHAPE_FORMAT: &str =
    "#{pid} #{start_time} #{pane_id} #{pane_pid} #{pane_width} #{pane_height} #{cursor_x} #{cursor_y}";

/// A pane's size and where its cursor is (0-based).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Shape {
    pub cols: u16,
    pub rows: u16,
    pub x: u16,
    pub y: u16,
}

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

/// A pane's name as tmux's status line gives it, and its title.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PaneNames {
    /// `session:window.pane`, when the line held one.
    pub place: Option<String>,
    pub title: String,
}

/// The names of `list-panes -a -F TITLE_FORMAT` for the panes in `panes`: each line is
/// `%<n> <window>.<pane> <session>:<title>`. A line whose pane is not in `panes` is left
/// out; the first line of a pane wins. A line without the place keeps all of its rest
/// as the title.
pub fn parse_titles(text: &str, panes: &[u32]) -> HashMap<u32, PaneNames> {
    let mut out = HashMap::new();
    for line in text.lines() {
        let (id, rest) = line.split_once(' ').unwrap_or((line, ""));
        let Some(pane) = pane_number(id) else {
            continue;
        };
        if !panes.contains(&pane) {
            continue;
        }
        let names = rest
            .split_once(' ')
            .and_then(|(wp, rest)| {
                let (w, p) = wp.split_once('.')?;
                number(w)?;
                number(p)?;
                let (session, title) = rest.split_once(':')?;
                (!session.is_empty()).then(|| PaneNames {
                    place: Some(format!("{session}:{wp}")),
                    title: title.to_string(),
                })
            })
            .unwrap_or_else(|| PaneNames {
                place: None,
                title: rest.to_string(),
            });
        out.entry(pane).or_insert(names);
    }
    out
}

/// One line of `display-message -p IDENTITY_FORMAT` asked of pane `pane`: its server and
/// its process. `NoPane` when the line names no pane or another one.
fn parse_identity(text: &str, pane: u32) -> Result<(Server, i32), TmuxError> {
    let line = text.lines().next().unwrap_or("");
    let unreadable = || {
        let shown: String = line.chars().take(STDERR_LINE).collect();
        TmuxError::Failed(format!("unreadable pane identity: {shown}"))
    };
    let f: Vec<&str> = line.split(' ').collect();
    if f.len() != 4 {
        return Err(unreadable());
    }
    if pane_number(f[2]) != Some(pane) {
        return Err(TmuxError::NoPane);
    }
    let pid: i32 = f[0]
        .parse()
        .ok()
        .filter(|p| *p > 0)
        .ok_or_else(unreadable)?;
    let start: u64 = f[1].parse().map_err(|_| unreadable())?;
    let pane_pid: i32 = f[3]
        .parse()
        .ok()
        .filter(|p| *p > 0)
        .ok_or_else(unreadable)?;
    Ok((Server { pid, start }, pane_pid))
}

/// One line of `display-message -p SHAPE_FORMAT` asked of pane `pane`: the identity
/// first (`NoPane` as in [`parse_identity`]), then four numbers, the size above 0.
fn parse_shape(text: &str, pane: u32) -> Result<(Server, i32, Shape), TmuxError> {
    let line = text.lines().next().unwrap_or("");
    let f: Vec<&str> = line.splitn(5, ' ').collect();
    let (server, pane_pid) = parse_identity(&f[..f.len().min(4)].join(" "), pane)?;
    let n: Vec<u16> = f
        .get(4)
        .map(|rest| rest.split(' ').filter_map(|x| x.parse().ok()).collect())
        .unwrap_or_default();
    match n[..] {
        [cols, rows, x, y] if cols > 0 && rows > 0 => {
            Ok((server, pane_pid, Shape { cols, rows, x, y }))
        }
        _ => {
            let shown: String = line.chars().take(STDERR_LINE).collect();
            Err(TmuxError::Failed(format!("unreadable pane shape: {shown}")))
        }
    }
}

/// Who a listed pane is: its number, and the server and process its record names (the
/// `tmux-server` and `tmux-pane-pid` labels).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PaneId {
    pub pane: u32,
    pub server: String,
    pub pane_pid: String,
}

impl PaneId {
    /// The identity a tmux pane's record names; `None` for any other record.
    pub fn of(t: &Terminal) -> Option<PaneId> {
        Some(PaneId {
            pane: pane_of(&t.address)?,
            server: t.labels.get("tmux-server")?.clone(),
            pane_pid: t.labels.get("tmux-pane-pid")?.clone(),
        })
    }
}

/// The terminal record of a pane, so everything built on herdr-core's records works on
/// it. What runs in the pane, where and since when come from `/proc`, never from tmux's text.
pub fn terminal(row: &PaneRow, title: Option<&str>, place: Option<&str>, proc: &Proc) -> Terminal {
    let pid = row.pane_pid;
    let cwd = |pid: i32| {
        proc.cwd(pid)
            .map(|p| p.to_string_lossy().into_owned())
            .unwrap_or_default()
    };
    let foreground = proc.foreground(pid).map(|fg| Foreground {
        pid: fg,
        name: proc.comm(fg).unwrap_or_default(),
        argv: proc.cmdline(fg),
        cwd: cwd(fg),
    });
    let mut labels = HashMap::from([
        ("pocket-backend".to_string(), "tmux".to_string()),
        ("tmux-server".to_string(), row.server.label()),
        ("tmux-pane-pid".to_string(), pid.to_string()),
    ]);
    if let Some(place) = place {
        labels.insert("tmux-place".to_string(), place.to_string());
    }
    Terminal {
        address: format!("tmux-{}", row.pane),
        argv: proc.cmdline(pid),
        cwd: cwd(pid),
        created_ms: proc.started_ms(pid).unwrap_or(0),
        name: None,
        title: title.filter(|t| !t.is_empty()).map(str::to_string),
        labels,
        state: if row.dead { "finished" } else { "live" }.to_string(),
        status: None,
        status_ms: None,
        foreground,
        exit_code: None,
        finished_ms: None,
    }
}

/// The machine's host name: tmux titles a pane with it until a program sets another.
fn host_name() -> Option<String> {
    let name = std::fs::read_to_string("/proc/sys/kernel/hostname").ok()?;
    let name = name.trim();
    (!name.is_empty()).then(|| name.to_string())
}

/// The byte that stops an agent's turn in a tmux pane: Esc for an agent, Ctrl-C for a
/// shell or an unknown program.
pub fn stop_key(kind: AgentKind) -> &'static [u8] {
    match kind {
        AgentKind::Shell | AgentKind::Other => b"\x03",
        _ => b"\x1b",
    }
}

/// What an agent in a tmux pane can do: everything an agent can.
pub const GRANTS: &[&str] = &[
    "screen",
    "history",
    "keys",
    "send",
    "answer",
    "interrupt",
    "end",
    "model",
];

/// Marks the agent of a tmux pane: its backend and what it can do ([`GRANTS`]).
/// `launch` belongs to the machine, not to an agent.
pub fn mark(agent: &mut Agent) {
    agent.backend = Some("tmux".into());
    agent.capabilities = Some(GRANTS.iter().map(|g| g.to_string()).collect());
}

/// The bytes a named key types, as herdr-core presses it: its names (`down`, `enter`,
/// `space` ...), `shift+left` (Codex opens a parked question with it), or one printable
/// character (a digit hotkey) as itself. Anything else is no key.
pub fn key_bytes(key: &str) -> Option<Vec<u8>> {
    if let Some(bytes) = hc::key_bytes(key) {
        return Some(bytes.to_vec());
    }
    match key {
        "shift+left" => return Some(b"\x1b[1;2D".to_vec()),
        "shift+tab" => return Some(b"\x1b[Z".to_vec()),
        "backspace" => return Some(vec![0x7f]),
        _ => {}
    }
    if let Some(c) = key.strip_prefix("ctrl+") {
        let c = c.as_bytes();
        return (c.len() == 1 && c[0].is_ascii_lowercase()).then(|| vec![c[0] & 0x1f]);
    }
    if let Some(c) = key.strip_prefix("alt+") {
        let c = c.as_bytes();
        return (c.len() == 1 && c[0].is_ascii_graphic()).then(|| vec![0x1b, c[0]]);
    }
    let mut chars = key.chars();
    match (chars.next(), chars.next()) {
        (Some(c), None) if !c.is_control() => Some(c.to_string().into_bytes()),
        _ => None,
    }
}

/// How long one tmux command may take; `POCKET_TMUX_TIMEOUT_MS` changes it (tests).
pub const TMUX_TIMEOUT: Duration = Duration::from_secs(3);
/// The most stdout one tmux command may print (a long scrollback read).
pub const MAX_OUTPUT: usize = 4 * 1024 * 1024;
/// The most bytes typed by one `send-keys` call.
const TYPE_CHUNK: usize = 1024;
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
#[derive(Clone)]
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

    /// Every pane of the server as a terminal record, in tmux's order, each pane once. No
    /// server is no panes. A title equal to the host name (tmux's default) is no title.
    pub async fn list(&self, proc: &Proc) -> Result<Vec<Terminal>, TmuxError> {
        let rows = match self.run(&["list-panes", "-a", "-F", LIST_FORMAT]).await {
            Ok(text) => parse_rows(&text),
            Err(TmuxError::NoServer) => return Ok(Vec::new()),
            Err(e) => return Err(e),
        };
        if rows.is_empty() {
            return Ok(Vec::new());
        }
        let panes: Vec<u32> = rows.iter().map(|r| r.pane).collect();
        let titles = match self.run(&["list-panes", "-a", "-F", TITLE_FORMAT]).await {
            Ok(text) => parse_titles(&text, &panes),
            // The server stopped between the two questions: its panes are gone.
            Err(TmuxError::NoServer) => return Ok(Vec::new()),
            Err(e) => return Err(e),
        };
        let host = host_name();
        Ok(rows
            .iter()
            .map(|r| {
                let names = titles.get(&r.pane);
                let title = names
                    .map(|n| n.title.as_str())
                    .filter(|t| Some(*t) != host.as_deref());
                terminal(r, title, names.and_then(|n| n.place.as_deref()), proc)
            })
            .collect())
    }

    /// The text of pane `pane`: its visible screen, with the last `lines` of history above
    /// it when `lines` > 0; colours and attributes as escape sequences when `escapes`.
    pub async fn capture(&self, pane: u32, lines: u64, escapes: bool) -> Result<String, TmuxError> {
        let target = format!("%{pane}");
        let start = format!("-{lines}");
        let mut args = vec!["capture-pane", "-p", "-t", target.as_str()];
        if escapes {
            args.push("-e");
        }
        if lines > 0 {
            args.extend(["-S", start.as_str()]);
        }
        self.run(&args).await
    }

    /// The server and the process of pane `pane` now.
    pub async fn identity(&self, pane: u32) -> Result<(Server, i32), TmuxError> {
        let target = format!("%{pane}");
        let text = self
            .run(&["display-message", "-p", "-t", &target, IDENTITY_FORMAT])
            .await?;
        parse_identity(&text, pane)
    }

    /// `Ok` while pane `id.pane` is still the one its record names: the same server (not
    /// restarted) and the same process (not respawned). Else `NoPane`.
    pub async fn check(&self, id: &PaneId) -> Result<(), TmuxError> {
        let (server, pane_pid) = self.identity(id.pane).await?;
        if server.label() == id.server && pane_pid.to_string() == id.pane_pid {
            Ok(())
        } else {
            Err(TmuxError::NoPane)
        }
    }

    /// [`Tmux::capture`] of the pane `id` names, checked after the capture: text of a pane
    /// replaced meanwhile is never shown as this one's (`NoPane`).
    pub async fn read(&self, id: &PaneId, lines: u64, escapes: bool) -> Result<String, TmuxError> {
        let text = self.capture(id.pane, lines, escapes).await?;
        self.check(id).await?;
        Ok(text)
    }

    /// The size and cursor of the pane `id` names; `NoPane` when it is not that pane now.
    pub async fn shape(&self, id: &PaneId) -> Result<Shape, TmuxError> {
        let target = format!("%{}", id.pane);
        let text = self
            .run(&["display-message", "-p", "-t", &target, SHAPE_FORMAT])
            .await?;
        let (server, pane_pid, shape) = parse_shape(&text, id.pane)?;
        if server.label() == id.server && pane_pid.to_string() == id.pane_pid {
            Ok(shape)
        } else {
            Err(TmuxError::NoPane)
        }
    }

    /// Types `bytes` into pane `pane` exactly as they are: `send-keys -H` with one hex
    /// argument per byte, at most [`TYPE_CHUNK`] bytes per call, so no key name and nothing
    /// else is interpreted. A failure says whether some bytes may have landed: any call
    /// after the first, or one that timed out.
    pub async fn type_bytes(&self, pane: u32, bytes: &[u8]) -> Result<(), (TmuxError, bool)> {
        let target = format!("%{pane}");
        for (n, chunk) in bytes.chunks(TYPE_CHUNK).enumerate() {
            let hex: Vec<String> = chunk.iter().map(|b| format!("{b:02x}")).collect();
            let mut args = vec!["send-keys", "-t", target.as_str(), "-H"];
            args.extend(hex.iter().map(String::as_str));
            if let Err(e) = self.run(&args).await {
                let landed = n > 0 || e == TmuxError::Timeout;
                return Err((e, landed));
            }
        }
        Ok(())
    }

    /// Closes pane `pane` and what runs in it: that pane only, never its window, its
    /// session or the server (tmux closes a window when its last pane goes).
    pub async fn kill(&self, pane: u32) -> Result<(), TmuxError> {
        let target = format!("%{pane}");
        self.run(&["kill-pane", "-t", &target]).await.map(|_| ())
    }

    /// Starts `argv` in `cwd` in a new window of session `pocket`, behind its current one
    /// (`-d`: no client's window or focus changes); the new pane's address. No server or
    /// no session `pocket`: a new detached session `pocket` holds it. tmux hands a
    /// one-item command to a shell, so one item is started as `env <program>`. An empty
    /// `argv` is tmux's own shell.
    pub async fn launch(&self, cwd: &Path, argv: &[String]) -> Result<String, TmuxError> {
        // tmux expands formats (`#(cmd)`) in `-c`: every `#` is doubled to stay a letter.
        let cwd = cwd.to_string_lossy().replace('#', "##");
        let mut command: Vec<&str> = Vec::new();
        if !argv.is_empty() {
            command.push("--");
            if argv.len() == 1 {
                command.push("env");
            }
            command.extend(argv.iter().map(String::as_str));
        }
        let pane = "#{pane_id}";
        let head = [
            "new-window",
            "-d",
            "-P",
            "-F",
            pane,
            "-t",
            "=pocket:",
            "-c",
            &cwd,
        ];
        let window = [&head[..], &command].concat();
        let out = match self.run(&window).await {
            Err(TmuxError::NoServer) => self.new_session(&cwd, &command, &window).await,
            Err(TmuxError::Failed(e)) if e.starts_with("can't find session") => {
                self.new_session(&cwd, &command, &window).await
            }
            other => other,
        }?;
        let line = out.trim();
        address_of(line).ok_or_else(|| {
            TmuxError::Failed(format!(
                "tmux gave no pane id: {}",
                line.chars().take(STDERR_LINE).collect::<String>()
            ))
        })
    }

    /// Session `pocket`, detached, with the command as its first window. When another
    /// launch made it meanwhile, the command goes in a new window of it after all.
    async fn new_session(
        &self,
        cwd: &str,
        command: &[&str],
        window: &[&str],
    ) -> Result<String, TmuxError> {
        let head = [
            "new-session",
            "-d",
            "-s",
            "pocket",
            "-P",
            "-F",
            "#{pane_id}",
            "-c",
            cwd,
        ];
        let session = [&head[..], command].concat();
        match self.run(&session).await {
            Err(TmuxError::Failed(e)) if e.starts_with("duplicate session") => {
                self.run(window).await
            }
            other => other,
        }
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
        // `%0` has an empty title; `%2`'s title holds a space, a colon, a pane id and
        // Unicode; `%3`'s session a space.
        let text = "%0 0.0 1:\n%1 2.1 work:DESKTOP-ArcPC\n%2 0.3 a:hé: %9 x\n%3 1.0 my s:t\n%0 0.0 1:later\n%5 0.0 x:not asked\nnoise\n";
        let titles = parse_titles(text, &[0, 1, 2, 3, 9]);
        assert_eq!(titles.len(), 4);
        let names = |place: &str, title: &str| PaneNames {
            place: Some(place.into()),
            title: title.into(),
        };
        assert_eq!(titles[&0], names("1:0.0", ""));
        assert_eq!(titles[&1], names("work:2.1", "DESKTOP-ArcPC"));
        assert_eq!(titles[&2], names("a:0.3", "hé: %9 x"));
        assert_eq!(titles[&3], names("my s:1.0", "t"));
        // No place (an older line, or one that is not numbers): all of the rest is the title.
        let bare = |title: &str| PaneNames {
            place: None,
            title: title.into(),
        };
        assert_eq!(parse_titles("%1", &[1])[&1], bare(""));
        assert_eq!(
            parse_titles("%1 hello there", &[1])[&1],
            bare("hello there")
        );
        assert_eq!(parse_titles("%1 0.x s:t", &[1])[&1], bare("0.x s:t"));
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

    #[test]
    fn the_identity_line_must_name_the_pane_asked_for() {
        let server = Server { pid: 9, start: 100 };
        assert_eq!(parse_identity("9 100 %3 55\n", 3), Ok((server, 55)));
        // A pane that is gone: tmux still answers, with the pane's fields empty.
        assert_eq!(parse_identity("9 100  \n", 3), Err(TmuxError::NoPane));
        assert_eq!(parse_identity("9 100 %4 55\n", 3), Err(TmuxError::NoPane));
        assert_eq!(
            parse_identity("x 100 %3 55\n", 3),
            Err(TmuxError::Failed(
                "unreadable pane identity: x 100 %3 55".into()
            ))
        );
        assert_eq!(
            parse_identity("", 3),
            Err(TmuxError::Failed("unreadable pane identity: ".into()))
        );
    }

    #[test]
    fn a_pane_id_comes_from_a_tmux_record_only() {
        let dir = tempfile::tempdir().unwrap();
        let t = terminal(&row(3, 55, false), None, None, &Proc::at(dir.path()));
        assert_eq!(
            PaneId::of(&t),
            Some(PaneId {
                pane: 3,
                server: "9-100".into(),
                pane_pid: "55".into()
            })
        );
        let mut hc = t.clone();
        hc.address = "t3".into();
        assert_eq!(PaneId::of(&hc), None);
        let mut unlabelled = t;
        unlabelled.labels.remove("tmux-server");
        assert_eq!(PaneId::of(&unlabelled), None);
    }

    #[tokio::test]
    async fn a_read_captures_then_checks_the_pane_is_still_the_listed_one() {
        let dir = tempfile::tempdir().unwrap();
        let log = dir.path().join("calls");
        let t = tmux(
            dir.path(),
            &format!(
                "printf '%s ' \"$@\" >> '{}'; echo >> '{}'
case \"$1\" in
  capture-pane) echo 'screen text' ;;
  display-message) cat '{}' ;;
esac",
                log.display(),
                log.display(),
                dir.path().join("identity").display()
            ),
        );
        let id = PaneId {
            pane: 3,
            server: "9-100".into(),
            pane_pid: "55".into(),
        };
        std::fs::write(dir.path().join("identity"), "9 100 %3 55\n").unwrap();
        assert_eq!(t.read(&id, 0, false).await, Ok("screen text\n".into()));
        assert_eq!(t.read(&id, 120, true).await, Ok("screen text\n".into()));
        assert_eq!(
            calls(dir.path()),
            [
                "capture-pane -p -t %3 ".to_string(),
                format!("display-message -p -t %3 {IDENTITY_FORMAT} "),
                "capture-pane -p -t %3 -e -S -120 ".to_string(),
                format!("display-message -p -t %3 {IDENTITY_FORMAT} "),
            ]
        );
        // Respawned (another process) or another server: not the listed pane.
        for other in [
            "9 100 %3 56\n",
            "8 100 %3 55\n",
            "9 101 %3 55\n",
            "9 100  \n",
        ] {
            std::fs::write(dir.path().join("identity"), other).unwrap();
            assert_eq!(
                t.read(&id, 0, false).await,
                Err(TmuxError::NoPane),
                "{other}"
            );
        }
    }

    #[test]
    fn the_shape_line_names_the_pane_then_its_size_and_cursor() {
        let server = Server { pid: 9, start: 100 };
        let shape = Shape {
            cols: 80,
            rows: 24,
            x: 3,
            y: 5,
        };
        assert_eq!(
            parse_shape("9 100 %3 55 80 24 3 5\n", 3),
            Ok((server, 55, shape))
        );
        // A pane that is gone: every pane field is empty.
        assert_eq!(parse_shape("9 100      \n", 3), Err(TmuxError::NoPane));
        assert_eq!(
            parse_shape("9 100 %4 55 80 24 3 5\n", 3),
            Err(TmuxError::NoPane)
        );
        assert_eq!(
            parse_shape("9 100 %3 55 80 0 3 5\n", 3),
            Err(TmuxError::Failed(
                "unreadable pane shape: 9 100 %3 55 80 0 3 5".into()
            ))
        );
        assert_eq!(
            parse_shape("9 100 %3 55 80 24\n", 3),
            Err(TmuxError::Failed(
                "unreadable pane shape: 9 100 %3 55 80 24".into()
            ))
        );
    }

    #[test]
    fn named_keys_are_the_bytes_herdr_core_would_press() {
        let cases: [(&str, Option<&[u8]>); 12] = [
            ("down", Some(b"\x1b[B")),
            ("up", Some(b"\x1b[A")),
            ("enter", Some(b"\r")),
            ("space", Some(b" ")),
            ("esc", Some(b"\x1b")),
            ("tab", Some(b"\t")),
            ("shift+left", Some(b"\x1b[1;2D")),
            ("1", Some(b"1")),
            ("é", Some("é".as_bytes())),
            ("", None),
            ("12", None),
            ("\x03", None),
        ];
        for (key, want) in cases {
            assert_eq!(key_bytes(key).as_deref(), want, "{key:?}");
        }
    }

    /// A fake tmux that logs each call's arguments (one line each) to `dir/calls` and runs
    /// `then` after logging; `$n` is the number of this call, from 1.
    fn typist(dir: &std::path::Path, then: &str) -> Tmux {
        let log = dir.join("calls");
        tmux(
            dir,
            &format!(
                "printf '%s ' \"$@\" >> '{l}'; echo >> '{l}'\nn=$(wc -l < '{l}')\n{then}",
                l = log.display()
            ),
        )
    }

    #[tokio::test]
    async fn bytes_are_typed_as_hex_in_chunks_of_1024() {
        let dir = tempfile::tempdir().unwrap();
        let t = typist(dir.path(), "exit 0");
        assert_eq!(t.type_bytes(3, b"\x1b-n;").await, Ok(()));
        assert_eq!(calls(dir.path()), ["send-keys -t %3 -H 1b 2d 6e 3b "]);
        // Nothing to type: tmux is not asked.
        assert_eq!(t.type_bytes(3, b"").await, Ok(()));
        assert_eq!(calls(dir.path()).len(), 1);

        let bytes: Vec<u8> = (0..2500u32).map(|i| (i % 256) as u8).collect();
        assert_eq!(t.type_bytes(3, &bytes).await, Ok(()));
        let all = calls(dir.path());
        let sizes: Vec<usize> = all[1..]
            .iter()
            .map(|c| c.split_whitespace().count() - 4)
            .collect();
        assert_eq!(sizes, [1024, 1024, 452]);
        assert!(
            all[1].starts_with("send-keys -t %3 -H 00 01 02 "),
            "{}",
            all[1]
        );
    }

    #[tokio::test]
    async fn a_failure_says_whether_bytes_may_have_landed() {
        let dir = tempfile::tempdir().unwrap();
        let bytes = vec![b'x'; 1500];
        // The first call fails: nothing was typed.
        let t = typist(dir.path(), "echo \"can't find pane: %3\" >&2; exit 1");
        assert_eq!(
            t.type_bytes(3, &bytes).await,
            Err((TmuxError::NoPane, false))
        );
        // The second call fails: the first 1024 bytes went in.
        let dir = tempfile::tempdir().unwrap();
        let t = typist(
            dir.path(),
            "[ \"$n\" -lt 2 ] || { echo 'lost server' >&2; exit 1; }",
        );
        assert_eq!(
            t.type_bytes(3, &bytes).await,
            Err((TmuxError::Failed("lost server".into()), true))
        );
        // No answer in time: the bytes may have gone in.
        let dir = tempfile::tempdir().unwrap();
        let t = Tmux::from_vars(Some(fake(dir.path(), "exec sleep 600")), Some("200".into()));
        assert_eq!(t.type_bytes(3, b"x").await, Err((TmuxError::Timeout, true)));
    }

    #[tokio::test]
    async fn kill_names_only_the_pane() {
        let dir = tempfile::tempdir().unwrap();
        let t = typist(dir.path(), "exit 0");
        assert_eq!(t.kill(7).await, Ok(()));
        assert_eq!(calls(dir.path()), ["kill-pane -t %7 "]);
        let t = typist(dir.path(), "echo \"can't find pane: %7\" >&2; exit 1");
        assert_eq!(t.kill(7).await, Err(TmuxError::NoPane));
    }

    #[tokio::test]
    async fn launch_makes_the_pocket_session_only_when_it_is_missing() {
        let dir = tempfile::tempdir().unwrap();
        // 1: no session `pocket`; 2: another launch made it meanwhile; 3: the window.
        let t = typist(
            dir.path(),
            "case $n in\n1) echo \"can't find session: pocket\" >&2; exit 1;;\n2) echo 'duplicate session: pocket' >&2; exit 1;;\n*) echo %5;;\nesac",
        );
        let one = vec!["claude".to_string()];
        let r = t.launch(std::path::Path::new("/w"), &one).await;
        assert_eq!(r.as_deref(), Ok("tmux-5"));
        assert_eq!(
            calls(dir.path()),
            [
                "new-window -d -P -F #{pane_id} -t =pocket: -c /w -- env claude ",
                "new-session -d -s pocket -P -F #{pane_id} -c /w -- env claude ",
                "new-window -d -P -F #{pane_id} -t =pocket: -c /w -- env claude ",
            ]
        );
    }

    #[tokio::test]
    async fn launch_passes_argv_after_a_double_dash_and_a_shell_as_nothing() {
        let dir = tempfile::tempdir().unwrap();
        let t = typist(dir.path(), "echo %12");
        let argv: Vec<String> = ["sh", "-lic", "exec \"$0\"", "codex"]
            .map(String::from)
            .to_vec();
        let r = t.launch(std::path::Path::new("/w x"), &argv).await;
        assert_eq!(r.as_deref(), Ok("tmux-12"));
        let r = t.launch(std::path::Path::new("/w"), &[]).await;
        assert_eq!(r.as_deref(), Ok("tmux-12"));
        assert_eq!(
            calls(dir.path()),
            [
                "new-window -d -P -F #{pane_id} -t =pocket: -c /w x -- sh -lic exec \"$0\" codex ",
                "new-window -d -P -F #{pane_id} -t =pocket: -c /w ",
            ]
        );
        // No pane id printed: a failure, not an address.
        let dir = tempfile::tempdir().unwrap();
        let t = typist(dir.path(), "echo nonsense");
        let r = t.launch(std::path::Path::new("/w"), &[]).await;
        assert!(matches!(r, Err(TmuxError::Failed(_))), "{r:?}");
    }

    /// A program for a pane that puts its terminal in raw mode, then writes every byte it
    /// reads to the file named by its argument (created once raw mode is on).
    const RECORDER: &str = "import os, sys, tty\ntty.setraw(0)\nout = open(sys.argv[1], 'wb', buffering=0)\nwhile True:\n    b = os.read(0, 4096)\n    if not b:\n        break\n    out.write(b)\n";

    #[tokio::test]
    async fn real_typed_bytes_arrive_exactly() {
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("w");
        let file = private.dir.path().join("typed");
        let file_arg = file.to_string_lossy().into_owned();
        private.run(&[
            "new-session",
            "-d",
            "-s",
            "a",
            "-c",
            &cwd,
            "--",
            "python3",
            "-c",
            RECORDER,
            &file_arg,
        ]);
        until(|| file.exists());
        // Bracketed paste around a leading dash, quotes, a semicolon, `$( )` and UTF-8,
        // then Ctrl-U, DEL, Ctrl-C and Enter; then every byte value four times over.
        let mut want: Vec<u8> =
            b"\x1b[200~-n 'q' \"d\";$(x) \xc3\xa9\xe6\xbc\xa2\n2\x1b[201~\x15\x7f\x03\r".to_vec();
        want.extend((0..1024u32).map(|i| (i % 256) as u8));
        private.tmux.type_bytes(0, &want).await.unwrap();
        until(|| std::fs::read(&file).is_ok_and(|got| got.len() >= want.len()));
        assert_eq!(std::fs::read(&file).unwrap(), want);
    }

    /// A fake `/proc` entry for `pid`: its `stat` (process group `tpgid` in front of its
    /// terminal, started `ticks` after boot), `comm`, `cmdline` and `cwd` link.
    fn fake_proc(
        root: &std::path::Path,
        pid: i32,
        tpgid: i32,
        ticks: u64,
        argv: &[&str],
        cwd: &str,
    ) {
        let dir = root.join(pid.to_string());
        std::fs::create_dir_all(&dir).unwrap();
        let name = argv[0].rsplit('/').next().unwrap();
        std::fs::write(
            dir.join("stat"),
            format!("{pid} ({name}) S 1 {pid} {pid} 34816 {tpgid} 4194560 0 0 0 0 0 0 0 0 20 0 1 0 {ticks} 0 0\n"),
        )
        .unwrap();
        std::fs::write(dir.join("comm"), format!("{name}\n")).unwrap();
        let cmdline: String = argv.iter().map(|a| format!("{a}\0")).collect();
        std::fs::write(dir.join("cmdline"), cmdline).unwrap();
        std::os::unix::fs::symlink(cwd, dir.join("cwd")).unwrap();
    }

    fn row(pane: u32, pane_pid: i32, dead: bool) -> PaneRow {
        PaneRow {
            pane,
            pane_pid,
            dead,
            server: Server { pid: 9, start: 100 },
        }
    }

    #[test]
    fn a_pane_becomes_a_terminal_record_from_proc() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path();
        std::fs::write(root.join("stat"), "cpu 1 2 3\nbtime 1000\n").unwrap();
        // The pane runs a login zsh (pid 100); in front of it runs Claude (pid 200).
        fake_proc(root, 100, 200, 500, &["-zsh"], "/w/a");
        fake_proc(
            root,
            200,
            200,
            700,
            &["claude", "--resume", "x"],
            "/w/a/sub",
        );
        let t = terminal(
            &row(3, 100, false),
            Some("hé 漢"),
            Some("my s:1.0"),
            &Proc::at(root),
        );
        assert_eq!(t.address, "tmux-3");
        assert_eq!(t.argv, ["-zsh"]);
        assert_eq!(t.cwd, "/w/a");
        assert_eq!(t.created_ms, 1_005_000);
        assert_eq!(t.title.as_deref(), Some("hé 漢"));
        assert_eq!(t.name, None);
        assert_eq!(t.state, "live");
        assert_eq!(t.status, None);
        assert_eq!(
            t.labels,
            HashMap::from([
                ("pocket-backend".to_string(), "tmux".to_string()),
                ("tmux-server".to_string(), "9-100".to_string()),
                ("tmux-pane-pid".to_string(), "100".to_string()),
                ("tmux-place".to_string(), "my s:1.0".to_string()),
            ])
        );
        assert_eq!(
            t.foreground,
            Some(Foreground {
                pid: 200,
                name: "claude".into(),
                argv: vec!["claude".into(), "--resume".into(), "x".into()],
                cwd: "/w/a/sub".into(),
            })
        );
        // The same code as for herdr-core's records tells the agent.
        let agent = agents::agent_from_terminal(&t).unwrap();
        assert_eq!(agent.kind, AgentKind::Claude);
        assert_eq!(agent.title, "hé 漢");
    }

    #[test]
    fn a_pane_without_proc_or_title_is_still_a_record() {
        let dir = tempfile::tempdir().unwrap();
        let t = terminal(&row(0, 4242, true), Some(""), None, &Proc::at(dir.path()));
        assert_eq!(t.address, "tmux-0");
        assert!(t.argv.is_empty());
        assert_eq!((t.cwd.as_str(), t.created_ms), ("", 0));
        assert_eq!(t.title, None);
        assert_eq!(t.foreground, None);
        // A dead pane is finished: no agent is shown for it.
        assert_eq!(t.state, "finished");
        assert!(agents::agent_from_terminal(&t).is_none());
    }

    /// A fake tmux that logs its arguments to `dir/calls` and answers `list-panes` with
    /// `rows` for the list format and `titles` for the title format.
    fn lister(dir: &std::path::Path, rows: &str, titles: &str) -> Tmux {
        let log = dir.join("calls");
        tmux(
            dir,
            &format!(
                "printf '%s|' \"$@\" >> '{}'; echo >> '{}'
case \"$4\" in
  '{LIST_FORMAT}') {rows} ;;
  '{TITLE_FORMAT}') {titles} ;;
  *) echo \"unexpected: $*\" >&2; exit 1 ;;
esac",
                log.display(),
                log.display()
            ),
        )
    }

    fn calls(dir: &std::path::Path) -> Vec<String> {
        std::fs::read_to_string(dir.join("calls"))
            .unwrap_or_default()
            .lines()
            .map(str::to_string)
            .collect()
    }

    #[tokio::test]
    async fn list_asks_the_numbers_then_the_titles() {
        let dir = tempfile::tempdir().unwrap();
        let host = host_name().unwrap_or_default();
        let t = lister(
            dir.path(),
            "printf '%%4 10 0 9 100\\n%%5 11 0 9 100\\n%%4 10 0 9 100\\n'",
            &format!("printf '%%4 {host}\\n%%5 build: x;y\\n'"),
        );
        let list = t.list(&Proc::at(dir.path())).await.unwrap();
        let got: Vec<(&str, Option<&str>)> = list
            .iter()
            .map(|t| (t.address.as_str(), t.title.as_deref()))
            .collect();
        // tmux's default title, the host name, is no title.
        assert_eq!(got, [("tmux-4", None), ("tmux-5", Some("build: x;y"))]);
        assert_eq!(
            calls(dir.path()),
            [
                format!("list-panes|-a|-F|{LIST_FORMAT}|"),
                format!("list-panes|-a|-F|{TITLE_FORMAT}|"),
            ]
        );
    }

    #[tokio::test]
    async fn no_server_is_no_panes() {
        let dir = tempfile::tempdir().unwrap();
        let none = "echo 'no server running on /tmp/tmux-1000/default' >&2; exit 1";
        let t = lister(dir.path(), none, "exit 0");
        assert_eq!(t.list(&Proc::at(dir.path())).await, Ok(vec![]));
        assert_eq!(calls(dir.path()).len(), 1);
        // The server stopped between the two questions: its panes are gone too.
        let t = lister(dir.path(), "echo '%1 10 0 9 100'", none);
        assert_eq!(t.list(&Proc::at(dir.path())).await, Ok(vec![]));
        // No pane at all: the titles are not asked.
        let t = lister(dir.path(), "exit 0", "exit 1");
        assert_eq!(t.list(&Proc::at(dir.path())).await, Ok(vec![]));
    }

    #[tokio::test]
    async fn a_failing_tmux_is_an_error_not_an_empty_list() {
        let dir = tempfile::tempdir().unwrap();
        let t = lister(
            dir.path(),
            "echo 'server exited unexpectedly' >&2; exit 1",
            "exit 0",
        );
        assert_eq!(
            t.list(&Proc::at(dir.path())).await,
            Err(TmuxError::Failed("server exited unexpectedly".into()))
        );
    }

    /// The real tmux on `PATH`, or `None` when real tmux tests are not asked for
    /// (`POCKET_TEST_TMUX=1`). Asked for and missing is a failure.
    fn real_tmux() -> Option<std::path::PathBuf> {
        if std::env::var("POCKET_TEST_TMUX").as_deref() != Ok("1") {
            return None;
        }
        let path = std::env::var_os("PATH").unwrap_or_default();
        let found = std::env::split_paths(&path)
            .map(|d| d.join("tmux"))
            .find(|p| p.is_file());
        assert!(
            found.is_some(),
            "POCKET_TEST_TMUX=1 but tmux is not on PATH"
        );
        found
    }

    /// A tmux server of the test's own: every command goes through a wrapper that sets a
    /// private `TMUX_TMPDIR` (and drops `TMUX`, which would name the person's server).
    /// Dropping it kills that server only.
    struct Private {
        dir: tempfile::TempDir,
        tmux: Tmux,
    }

    impl Private {
        fn start() -> Option<Private> {
            let real = real_tmux()?;
            let dir = tempfile::tempdir().unwrap();
            let sockets = dir.path().join("sockets");
            std::fs::create_dir(&sockets).unwrap();
            let program = fake(
                dir.path(),
                &format!(
                    "unset TMUX\nTMUX_TMPDIR='{}' exec '{}' -f /dev/null \"$@\"",
                    sockets.display(),
                    real.display()
                ),
            );
            Some(Private {
                dir,
                tmux: Tmux::from_vars(Some(program), None),
            })
        }

        /// `tmux <args>` on the private server; its stdout. A failure fails the test.
        fn run(&self, args: &[&str]) -> String {
            let out = self.command(args);
            assert!(out.status.success(), "tmux {args:?}: {out:?}");
            String::from_utf8(out.stdout).unwrap()
        }

        fn command(&self, args: &[&str]) -> std::process::Output {
            std::process::Command::new(&self.tmux.program)
                .args(args)
                .output()
                .unwrap()
        }

        /// A folder of the test's own, its real path (as `/proc` gives it).
        fn folder(&self, name: &str) -> String {
            let path = self.dir.path().join(name);
            std::fs::create_dir_all(&path).unwrap();
            path.canonicalize().unwrap().to_string_lossy().into_owned()
        }

        /// Waits until the pane `pane` (`%n`) runs `program`: tmux starts the pane's
        /// process before it answers, but the process may not have exec'd yet.
        fn wait_for(&self, pane: &str, program: &str) -> i32 {
            let pid: i32 = self
                .run(&["display-message", "-p", "-t", pane, "#{pane_pid}"])
                .trim()
                .parse()
                .unwrap();
            until(|| Proc::system().cmdline(pid).first().map(String::as_str) == Some(program));
            pid
        }
    }

    impl Drop for Private {
        fn drop(&mut self) {
            let _ = self.command(&["kill-server"]);
        }
    }

    /// Polls `done` until it holds; fails after 20 s.
    fn until(done: impl Fn() -> bool) {
        let start = std::time::Instant::now();
        while !done() {
            assert!(
                start.elapsed() < Duration::from_secs(20),
                "condition not met in 20 s"
            );
            std::thread::sleep(Duration::from_millis(10));
        }
    }

    #[tokio::test]
    async fn real_no_server_is_no_panes() {
        let Some(private) = Private::start() else {
            return;
        };
        assert_eq!(private.tmux.list(&Proc::system()).await, Ok(vec![]));
        // Listing never starts a server.
        assert!(!private.command(&["list-sessions"]).status.success());
    }

    #[tokio::test]
    async fn real_two_panes_in_one_folder_stay_distinct() {
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("same");
        private.run(&[
            "new-session",
            "-d",
            "-s",
            "a",
            "-c",
            &cwd,
            "--",
            "sleep",
            "100001",
        ]);
        private.run(&[
            "split-window",
            "-t",
            "=a:",
            "-c",
            &cwd,
            "--",
            "sleep",
            "100002",
        ]);
        let first = private.wait_for("%0", "sleep");
        let second = private.wait_for("%1", "sleep");
        let list = private.tmux.list(&Proc::system()).await.unwrap();
        assert_eq!(list.len(), 2, "{list:?}");
        assert_eq!(
            (list[0].address.as_str(), list[1].address.as_str()),
            ("tmux-0", "tmux-1")
        );
        assert_eq!(
            (list[0].cwd.as_str(), list[1].cwd.as_str()),
            (cwd.as_str(), cwd.as_str())
        );
        assert_eq!(list[0].argv, ["sleep", "100001"]);
        assert_eq!(list[1].argv, ["sleep", "100002"]);
        assert_eq!(list[0].foreground.as_ref().unwrap().pid, first);
        assert_eq!(list[1].foreground.as_ref().unwrap().pid, second);
        assert_eq!(list[0].labels["tmux-pane-pid"], first.to_string());
        assert_eq!(list[1].labels["tmux-pane-pid"], second.to_string());
        assert_eq!(list[0].labels["tmux-server"], list[1].labels["tmux-server"]);
        // tmux's default title is the host name: no title.
        assert_eq!(list[0].title, None);
        assert!(list[0].created_ms > 0);
    }

    #[tokio::test]
    async fn real_a_linked_window_lists_its_pane_once() {
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("w");
        private.run(&[
            "new-session",
            "-d",
            "-s",
            "a",
            "-c",
            &cwd,
            "--",
            "sleep",
            "100003",
        ]);
        private.run(&[
            "new-session",
            "-d",
            "-s",
            "b",
            "-c",
            &cwd,
            "--",
            "sleep",
            "100004",
        ]);
        private.run(&["link-window", "-s", "=a:0", "-t", "=b:5"]);
        // tmux itself lists the linked pane twice.
        let raw = private.run(&["list-panes", "-a", "-F", "#{pane_id}"]);
        assert_eq!(raw.lines().count(), 3, "{raw}");
        let list = private.tmux.list(&Proc::system()).await.unwrap();
        let addresses: Vec<&str> = list.iter().map(|t| t.address.as_str()).collect();
        assert_eq!(addresses, ["tmux-0", "tmux-1"]);
    }

    #[tokio::test]
    async fn real_titles_keep_unicode_and_never_split_a_record() {
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("w");
        private.run(&[
            "new-session",
            "-d",
            "-s",
            "a",
            "-c",
            &cwd,
            "--",
            "sleep",
            "100005",
        ]);
        private.run(&[
            "split-window",
            "-t",
            "=a:",
            "-c",
            &cwd,
            "--",
            "sleep",
            "100006",
        ]);
        private.run(&["select-pane", "-t", "%0", "-T", "hé 漢 ✓ $(x);'q'"]);
        private.run(&["select-pane", "-t", "%1", "-T", "one\n%7 0 0 1 1\ttwo"]);
        let list = private.tmux.list(&Proc::system()).await.unwrap();
        assert_eq!(list.len(), 2, "{list:?}");
        assert_eq!(list[0].title.as_deref(), Some("hé 漢 ✓ $(x);'q'"));
        let second = list[1].title.clone().unwrap_or_default();
        assert!(
            !second.contains('\n') && !second.contains('\t'),
            "{second:?}"
        );
        assert_eq!(list[1].address, "tmux-1");
    }

    #[tokio::test]
    async fn real_a_removed_pane_leaves_the_list() {
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("w");
        private.run(&[
            "new-session",
            "-d",
            "-s",
            "a",
            "-c",
            &cwd,
            "--",
            "sleep",
            "100007",
        ]);
        private.run(&[
            "split-window",
            "-t",
            "=a:",
            "-c",
            &cwd,
            "--",
            "sleep",
            "100008",
        ]);
        assert_eq!(private.tmux.list(&Proc::system()).await.unwrap().len(), 2);
        private.run(&["kill-pane", "-t", "%1"]);
        let list = private.tmux.list(&Proc::system()).await.unwrap();
        let addresses: Vec<&str> = list.iter().map(|t| t.address.as_str()).collect();
        assert_eq!(addresses, ["tmux-0"]);
    }

    #[tokio::test]
    async fn real_a_restarted_server_has_a_new_identity() {
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("w");
        private.run(&[
            "new-session",
            "-d",
            "-s",
            "a",
            "-c",
            &cwd,
            "--",
            "sleep",
            "100009",
        ]);
        let before = private.tmux.list(&Proc::system()).await.unwrap();
        private.run(&["kill-server"]);
        until(|| !private.command(&["list-sessions"]).status.success());
        private.run(&[
            "new-session",
            "-d",
            "-s",
            "a",
            "-c",
            &cwd,
            "--",
            "sleep",
            "100010",
        ]);
        let after = private.tmux.list(&Proc::system()).await.unwrap();
        // Pane ids start again: the same address, another server and another process.
        assert_eq!(
            (before[0].address.as_str(), after[0].address.as_str()),
            ("tmux-0", "tmux-0")
        );
        assert_ne!(
            before[0].labels["tmux-server"],
            after[0].labels["tmux-server"]
        );
        assert_ne!(
            before[0].labels["tmux-pane-pid"],
            after[0].labels["tmux-pane-pid"]
        );
    }

    #[tokio::test]
    async fn real_launch_runs_its_argv_as_given_in_a_window_behind() {
        use std::os::unix::fs::PermissionsExt;
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("w");
        // A program whose file name a shell would split, substitute and end at `;`. It
        // writes its arguments and folder to `argv.<count>`, then waits.
        let bin = private.folder("b");
        let program = format!("{bin}/it's a $(touch x);y");
        std::fs::write(
            &program,
            "#!/bin/sh\nprintf '%s\\n' \"$@\" \"$(pwd)\" > \"$(dirname \"$0\")/argv.$#\"\nexec sleep 100020\n",
        )
        .unwrap();
        std::fs::set_permissions(&program, std::fs::Permissions::from_mode(0o755)).unwrap();
        let cwd_path = std::path::Path::new(&cwd);

        // No server yet: the first launch starts one, with session `pocket` around it.
        let first = private
            .tmux
            .launch(cwd_path, std::slice::from_ref(&program))
            .await;
        assert_eq!(first.as_deref(), Ok("tmux-0"));
        let argv = [program.as_str(), "a b", "$(c)", "-x", "'"].map(String::from);
        let second = private.tmux.launch(cwd_path, &argv).await;
        assert_eq!(second.as_deref(), Ok("tmux-1"));

        let read = |n: usize| std::fs::read_to_string(format!("{bin}/argv.{n}"));
        until(|| {
            read(0).is_ok_and(|s| s.ends_with('\n')) && read(4).is_ok_and(|s| s.ends_with('\n'))
        });
        assert_eq!(read(0).unwrap(), format!("{cwd}\n"));
        assert_eq!(read(4).unwrap(), format!("a b\n$(c)\n-x\n'\n{cwd}\n"));
        assert!(!cwd_path.join("x").exists() && !std::path::Path::new(&bin).join("x").exists());
        // The first window stays the current one.
        let windows = private.run(&[
            "list-windows",
            "-t",
            "=pocket",
            "-F",
            "#{window_index} #{window_active}",
        ]);
        assert_eq!(windows, "0 1\n1 0\n");
    }
}
