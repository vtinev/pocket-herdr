//! `pocketd serve`: one phone on stdin/stdout, one herdr-core behind it.

use crate::backend::Backend;
use crate::state::AgentTable;
use crate::supervisor::client::{Client as SupervisorClient, SupervisorError};
use crate::tmux::{PaneId, Tmux, TmuxError};
use crate::wire_io::*;
use agents::agy::{AgyLocator, AgyMapper};
use agents::ask::parse_prompt;
use agents::chat::{ChatSource, Page};
use agents::claude::{session_log, session_log_path, subagent_log, ClaudeLocator, ClaudeMapper};
use agents::codex::{CodexLocator, CodexMapper};
use agents::models::{
    agy_model_set, claude_confirm_selected, claude_confirm_showing, codex_effort_showing,
    opencode_filtered, opencode_models, opencode_picker_showing, parse_picker, picker_command,
};
use agents::opencode::{OpencodeLocator, OpencodeMapper};
use agents::proc::Proc;
use agents::{
    agent_from_terminal, read_lines, same_message, AgentKind, Ask, AskKind, ChatEvent, Cursor,
    Locator, Mapper, Phase, Role,
};
use hc::types::Terminal;
use hc::{EventStream, Hc, HcError};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::sync::mpsc;

const VERSION: &str = env!("CARGO_PKG_VERSION");
/// How often an open chat looks at its log when hc says nothing.
/// How often, and how many times, the cursor is looked for after the arrow of a trust answer.
const CURSOR_READS: u32 = 5;
const CURSOR_WAIT: Duration = Duration::from_millis(400);
/// How often open chats look at their logs: new output reaches the phone this soon.
const CHAT_POLL: Duration = Duration::from_millis(250);
/// Every 8th chat poll (2 s): how soon a Codex or OpenCode `/new` reaches the chat.
const SESSION_LOOK: usize = 8;
/// Reads of a blocked agent's screen, one per poll tick, before pocketd stops looking for a
/// prompt that is still being drawn (about 5 s).
const ASK_LOOKS: u32 = 20;
/// Screen lines read for the live part: enough to reach back to the prompt.
const LIVE_READ_LINES: u64 = 120;
const DEFAULT_WINDOW: usize = 300;

enum Input {
    Line(String),
    Eof,
    Hc,
    HcClosed,
    /// A chat's live screen read, done off the session loop.
    Live {
        sub: String,
        text: Option<String>,
    },
}

struct ChatSub {
    terminal: String,
    /// The `Task`/`Agent` tool call whose subagent thread this is; `None` for the agent's own chat.
    subagent: Option<String>,
    /// `None` while the agent has no log yet (a fresh session on its trust screen): looked
    /// for on each poll tick until it exists.
    source: Option<ChatSource>,
    /// The live part of the screen last sent (`chat.live`): sent again only when it changes.
    live: Option<String>,
    /// A live read is out (off the session loop): no second one until it is back.
    live_reading: bool,
}

struct Session {
    out: Out,
    socket: PathBuf,
    home: PathBuf,
    input: mpsc::UnboundedSender<Input>,
    hc: Option<Hc>,
    /// Which terminals this link serves (`serve --backend`).
    backend: Backend,
    /// A hello succeeded: every other request is answered from now on.
    ready: bool,
    /// Sources that failed at hello (`both` only): their agents are missing, not gone.
    down: Vec<&'static str>,
    /// `down` as the phone last heard it, so a change alone is sent too.
    down_sent: Vec<&'static str>,
    /// tmux, run by argv (`POCKET_TMUX` names another binary in tests).
    tmux: Tmux,
    /// The records herdr-core gave last; kept, marked stale, when it stops answering.
    hc_terms: Vec<Terminal>,
    /// The records tmux gave last; kept, marked stale, when it stops answering.
    tmux_terms: Vec<Terminal>,
    /// The supervisor's sessions last listed (`--backend ovchar`); kept, marked stale,
    /// when it stops answering.
    sa_terms: Vec<Terminal>,
    /// Where the supervisor listens (`--backend ovchar`), or why it cannot be known.
    supervisor_dir: Result<PathBuf, String>,
    /// Pane address -> (the state its screen shows, `working` or `ask:<id>` for a prompt,
    /// when that state was first seen).
    tmux_blocked: HashMap<String, (String, u64)>,
    /// Panes the phone started: address -> (the pane's identity, `server/pane pid`, once
    /// seen; whether it is the phone's shell). They carry the labels herdr-core gives a
    /// launch, so a pane whose agent is still starting is never shown as a shell.
    tmux_launched: HashMap<String, (Option<String>, bool)>,
    table: AgentTable,
    agents_subscribed: bool,
    /// Blocked terminal -> (its status time, the prompt read then): read again only when it changes.
    asks: HashMap<String, (u64, Option<Ask>)>,
    /// How often each blocked agent's screen was read for its status time without finding
    /// a prompt: the dialog may still be drawing, so it is read again on the poll tick, up
    /// to [`ASK_LOOKS`] times.
    ask_looks: HashMap<String, (u64, u32)>,
    /// (terminal, status time) -> the prompt answered then: one answer per prompt. Another
    /// prompt under the same status (the next tab of a question) may be answered.
    answered: HashMap<(String, u64), String>,
    /// (terminal, ask id) whose arrows were sent but never seen to land: a retry first waits
    /// for the cursor to settle, or it would send the arrows again.
    unsettled: std::collections::HashSet<(String, String)>,
    subs: HashMap<String, ChatSub>,
    /// Screen streams by sub; dropping one closes its attach.
    screens: HashMap<String, crate::screen::Stream>,
    /// terminal address -> the log it was matched to.
    logs: HashMap<String, PathBuf>,
    /// terminal address -> the pid of the agent its log was matched for: another agent
    /// started there later is another conversation.
    log_pids: HashMap<String, i32>,
    /// Chat polls so far: a new Codex or OpenCode session is looked for on every
    /// `SESSION_LOOK`th, its search reads files a Claude pid lookup does not.
    polls: usize,
    next_sub: u64,
}

/// Run until the phone closes stdin (exit 0) or herdr-core goes away (exit 1).
pub async fn run(session: &str, backend: Backend) -> i32 {
    // tmux alone needs no herdr-core socket, not even a valid session name for one.
    let socket = if backend.hc() {
        match crate::backend::hc_socket(session) {
            Ok(p) => p,
            Err(e) => {
                eprintln!("pocketd: {e}");
                return 1;
            }
        }
    } else {
        PathBuf::new()
    };
    let home = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_default();
    let (tx, mut rx) = mpsc::unbounded_channel();
    spawn_stdin(tx.clone());
    let mut session = Session {
        out: Out::spawn_stdout(),
        socket,
        home,
        input: tx,
        hc: None,
        backend,
        ready: false,
        down: Vec::new(),
        down_sent: Vec::new(),
        tmux: Tmux::from_env(),
        hc_terms: Vec::new(),
        tmux_terms: Vec::new(),
        sa_terms: Vec::new(),
        supervisor_dir: crate::supervisor::runtime_dir(),
        tmux_blocked: HashMap::new(),
        tmux_launched: HashMap::new(),
        table: AgentTable::default(),
        agents_subscribed: false,
        asks: HashMap::new(),
        ask_looks: HashMap::new(),
        answered: HashMap::new(),
        unsettled: std::collections::HashSet::new(),
        subs: HashMap::new(),
        screens: HashMap::new(),
        logs: HashMap::new(),
        log_pids: HashMap::new(),
        polls: 0,
        next_sub: 1,
    };
    let activity_poll = activity_poll();
    let mut activity_seen = tokio::time::Instant::now();
    let tmux_poll = tmux_poll();
    let mut tmux_seen = tokio::time::Instant::now();
    loop {
        // While the phone watches the list, a log that moved updates its agent's time.
        if session.agents_subscribed && activity_seen.elapsed() >= activity_poll {
            activity_seen = tokio::time::Instant::now();
            session.refresh().await;
        }
        // tmux and the supervisor say nothing when a session changes: they are asked again
        // on a timer, only while the list or a chat is watched.
        let tmux = session.polled_watched();
        if tmux && tmux_seen.elapsed() >= tmux_poll {
            tmux_seen = tokio::time::Instant::now();
            session.refresh_polled().await;
        }
        // Watch the logs on a timer only while some chat is open.
        let chats = !session.subs.is_empty() || session.ask_pending();
        let next = if !chats && !session.agents_subscribed {
            rx.recv().await
        } else {
            let mut wait = activity_wait(chats, activity_seen.elapsed(), activity_poll);
            if tmux {
                wait = wait.min(tmux_poll.saturating_sub(tmux_seen.elapsed()));
            }
            match tokio::time::timeout(wait, rx.recv()).await {
                Ok(next) => next,
                Err(_) if !chats => continue,
                Err(_) => {
                    if session.ask_pending() {
                        // Refresh reads the screen again and polls the chats too.
                        session.refresh().await;
                    } else {
                        session.poll_chats().await;
                    }
                    continue;
                }
            }
        };
        match next {
            Some(Input::Line(line)) => session.handle(&line).await,
            Some(Input::Hc) => session.refresh().await,
            Some(Input::Live { sub, text }) => session.live_read(&sub, text),
            Some(Input::HcClosed) => {
                eprintln!("pocketd: herdr-core closed the connection");
                // With tmux too the link goes on; herdr-core's agents stay, stale.
                if !session.backend.tmux() {
                    return 1;
                }
                session.hc_closed().await;
            }
            Some(Input::Eof) | None => return 0,
        }
    }
}

fn spawn_stdin(tx: mpsc::UnboundedSender<Input>) {
    tokio::spawn(async move {
        let mut lines = BufReader::new(tokio::io::stdin()).lines();
        while let Ok(Some(line)) = lines.next_line().await {
            if !line.trim().is_empty() && tx.send(Input::Line(line)).is_err() {
                return;
            }
        }
        let _ = tx.send(Input::Eof);
    });
}

fn forward_events(mut events: EventStream, tx: mpsc::UnboundedSender<Input>) {
    tokio::spawn(async move {
        while let Some(event) = events.recv().await {
            // Heartbeats only prove the link is alive.
            if event.method != "heartbeat" && tx.send(Input::Hc).is_err() {
                return;
            }
        }
        let _ = tx.send(Input::HcClosed);
    });
}

fn hc_error(e: &HcError) -> RpcError {
    match e {
        // hc may still carry it out after the bound: never "not done".
        HcError::Timeout(_) => unsure("herdr-core did not answer in time - look again"),
        HcError::NotRunning(p) => RpcError::new(HC_NOT_RUNNING, e.to_string())
            .with_data(json!({"socket": p.to_string_lossy()})),
        HcError::Api {
            code,
            message,
            kind,
        } => RpcError::new(HC_ERROR, message.clone())
            .with_data(json!({"hc_code": code, "kind": kind})),
        other => {
            RpcError::new(HC_ERROR, other.to_string()).with_data(json!({"fatal": other.fatal()}))
        }
    }
}

/// Where in a send a guard runs: before a key, before the line, before its Enter.
#[derive(Clone, Copy, PartialEq)]
enum Stage {
    Keys,
    Line,
    Enter,
}

/// How many non-blank rows below the last one showing `tail`, if any does.
fn tail_row(screen: &str, tail: &str) -> Option<usize> {
    let rows: Vec<&str> = screen.lines().filter(|l| !l.trim().is_empty()).collect();
    if tail.is_empty() {
        return None;
    }
    let at = rows.iter().rposition(|l| l.contains(tail))?;
    Some(rows.len() - 1 - at)
}

/// How often a sent line is looked for after its Enter, and for how long: about 5 s in
/// the agent's log (a slow agent takes a moment), 750 ms on screen when there is no log.
const CONFIRM_TICK: Duration = Duration::from_millis(150);
const LOG_CONFIRM_TICKS: usize = 33;
const SCREEN_CONFIRM_TICKS: usize = 5;
/// How often the agents' log times are looked at while the phone watches the list: 60 s,
/// or `POCKET_ACTIVITY_MS` (tests).
fn activity_poll() -> Duration {
    let ms = std::env::var("POCKET_ACTIVITY_MS")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(60_000);
    Duration::from_millis(ms)
}

/// How often tmux is asked for its panes while they are watched.
const TMUX_POLL: Duration = Duration::from_secs(2);

/// [`TMUX_POLL`], or `POCKET_TMUX_POLL_MS` (tests).
fn tmux_poll() -> Duration {
    std::env::var("POCKET_TMUX_POLL_MS")
        .ok()
        .and_then(|v| v.parse().ok())
        .filter(|ms| *ms > 0)
        .map_or(TMUX_POLL, Duration::from_millis)
}

/// How long the serve loop may wait for input: one chat tick while a chat is open (or a
/// prompt is still being looked for), else what is left of `poll` since the last refresh.
fn activity_wait(chats: bool, since_refresh: Duration, poll: Duration) -> Duration {
    if chats {
        CHAT_POLL
    } else {
        poll.saturating_sub(since_refresh)
    }
}

/// Still in the box this many ticks after Enter, and not in the log: press Enter again.
const SECOND_ENTER_TICKS: usize = 7;
/// How long a paste may take to show in the input box before it is given up: ~1 s.
const PASTE_READS: usize = 10;
/// Reads (PASTE_WAIT apart) for a model picker to open or move: agents draw it slower
/// than a pasted line.
const PICKER_READS: usize = 25;
const ESC: &[u8] = b"\x1b";
const UP: &[u8] = b"\x1b[A";
const DOWN: &[u8] = b"\x1b[B";
const UNSURE_SWITCH: &str = "Couldn't tell if the model changed: look at the screen";
const PASTE_WAIT: Duration = Duration::from_millis(100);
/// What an agent shows in its input in place of pasted text: Claude's collapsed long
/// paste (captured from 2.1.348: `[Pasted text #1 +12 lines]` for 12 lines, `[Pasted text #2]`
/// for one 1,500-char line; 3 lines stay as text) and an image path it took; OpenCode's
/// summary (`[Pasted ~4 lines]`, for 3+ lines or over 150 characters, from OpenCode 1.19.6's
/// source).
const PASTE_MARKERS: [&str; 3] = ["[Pasted text", "[Image #", "[Pasted ~"];

/// Whether the screen shows the line queued behind the agent's turn: Claude draws
/// `⎿  Queued · ctrl+enter to send now` under it.
fn queued(screen: &str, tail: &str) -> bool {
    // Its own marker: on the row right after the message's last line, above the box,
    // and the message no longer in the box (another queued message says nothing).
    if tail.is_empty() || in_input_box(screen, tail) {
        return false;
    }
    let rows: Vec<&str> = screen.lines().collect();
    let top = box_rules(&rows).map_or(rows.len(), |(top, _)| top);
    rows[..top]
        .windows(2)
        .any(|w| w[0].contains(tail) && w[1].to_lowercase().contains("queued · "))
}

/// The rows of the input box's top and bottom rules (`────`): the last two on screen.
/// Only rules from the first column: Codex draws a table's rows with indented ones.
fn box_rules(rows: &[&str]) -> Option<(usize, usize)> {
    let rules: Vec<usize> = rows
        .iter()
        .enumerate()
        .filter(|(_, l)| l.starts_with("────"))
        .map(|(i, _)| i)
        .collect();
    match rules[..] {
        [.., top, bottom] => Some((top, bottom)),
        _ => None,
    }
}

/// Whether `tail` sits in the input box: between the last two rules (`────`) on screen.
fn in_input_box(screen: &str, tail: &str) -> bool {
    let rows: Vec<&str> = screen.lines().collect();
    let Some((top, bottom)) = box_rules(&rows) else {
        return false;
    };
    rows[top + 1..bottom].iter().any(|l| l.contains(tail))
}

/// Whether `tail` sits in the agent's input: inside the box when the screen draws one
/// (Claude), else on one of the last rows, where a bare composer line sits.
/// A line wrapped across rows counts too: rows are joined with all whitespace out (the
/// box indents its continuation rows and draws a tab as spaces).
fn in_input(screen: &str, tail: &str) -> bool {
    let rows: Vec<&str> = screen.lines().collect();
    let region = input_rows(&rows);
    let squeeze = |s: &str| s.chars().filter(|c| !c.is_whitespace()).collect::<String>();
    let wanted = squeeze(tail);
    region.iter().any(|l| l.contains(tail))
        || (!wanted.is_empty() && squeeze(&region.concat()).contains(&wanted))
}

/// Whether the input row holding `cmd` holds nothing else (but the agent's prompt mark).
fn input_holds_only(screen: &str, cmd: &str) -> bool {
    let rows: Vec<&str> = screen.lines().collect();
    input_rows(&rows).iter().any(|row| {
        row.find(cmd).is_some_and(|i| {
            let before = row[..i].trim_matches(|c: char| c.is_whitespace() || "❯›>┃│".contains(c));
            let after =
                row[i + cmd.len()..].trim_matches(|c: char| c.is_whitespace() || "│┃".contains(c));
            before.is_empty() && after.is_empty()
        })
    })
}

fn not_switched() -> RpcError {
    RpcError::new(
        SCREEN_CHANGED,
        "The model picker wasn't what was expected: not switched",
    )
    .with_data(json!({"kind": "screen_changed"}))
}

/// OpenCode's input: the `┃` rows right above the `╹` that closes it.
fn opencode_block<'a>(rows: &[&'a str]) -> Option<Vec<&'a str>> {
    let end = rows.iter().rposition(|l| l.trim_start().starts_with('╹'))?;
    let block: Vec<&str> = rows[..end]
        .iter()
        .rev()
        .take_while(|l| l.trim_start().starts_with('┃'))
        .copied()
        .collect();
    (!block.is_empty()).then(|| block.into_iter().rev().collect())
}

/// How many collapsed-paste markers the agent's input shows.
fn markers(screen: &str) -> usize {
    let rows: Vec<&str> = screen.lines().collect();
    let region = input_rows(&rows).concat();
    PASTE_MARKERS
        .iter()
        .map(|m| region.matches(m).count())
        .sum()
}

/// The rows of the agent's input: inside the box, inside OpenCode's `┃` block, else the
/// last non-blank rows.
fn input_rows<'a>(rows: &[&'a str]) -> Vec<&'a str> {
    match box_rules(rows) {
        Some((top, bottom)) => rows[top + 1..bottom].to_vec(),
        None if opencode_block(rows).is_some() => opencode_block(rows).unwrap_or_default(),
        None => {
            let mut bottom: Vec<&str> = rows
                .iter()
                .rev()
                .filter(|l| !l.trim().is_empty())
                .take(INPUT_ROWS)
                .copied()
                .collect();
            bottom.reverse();
            bottom
        }
    }
}

/// Rows at the bottom of a screen without an input box where a composer line may sit.
const INPUT_ROWS: usize = 4;

/// Watches an agent's log, from a byte offset, for the user message just sent. It reads
/// only what the log gained: user messages need no mapper state from before.
struct LogWatch {
    /// The log the chat reads, if the agent has one yet.
    log: Option<(PathBuf, u64)>,
    kind: AgentKind,
    /// Codex: the rollouts that existed before the send. A first message, or one after
    /// `/new`, lands in a rollout made for it.
    fresh: Option<Fresh>,
    text: String,
}

struct Fresh {
    home: PathBuf,
    cwd: String,
    known: HashSet<PathBuf>,
    read: HashMap<PathBuf, u64>,
}

impl LogWatch {
    fn open(
        log: Option<(&Path, u64)>,
        kind: AgentKind,
        fresh: Option<Fresh>,
        text: &str,
    ) -> Option<LogWatch> {
        mapper_for(kind)?;
        if log.is_none() && fresh.is_none() {
            return None;
        }
        Some(LogWatch {
            log: log.map(|(p, o)| (p.to_path_buf(), o)),
            kind,
            fresh,
            text: text.to_string(),
        })
    }

    fn seen(&mut self) -> bool {
        let (kind, text) = (self.kind, self.text.clone());
        if let Some((path, offset)) = &mut self.log {
            if has_line(path, offset, kind, &text) {
                return true;
            }
        }
        if let Some(f) = &mut self.fresh {
            for p in agents::codex::new_rollouts(&f.home, &f.cwd, &f.known) {
                let offset = f.read.entry(p.clone()).or_insert(0);
                if has_line(&p, offset, kind, &text) {
                    return true;
                }
            }
        }
        false
    }
}

fn mapper_for(kind: AgentKind) -> Option<Box<dyn Mapper>> {
    Some(match kind {
        AgentKind::Claude => Box::new(ClaudeMapper::new()),
        AgentKind::Codex => Box::new(CodexMapper::new()),
        AgentKind::Agy => Box::new(AgyMapper::new()),
        AgentKind::Opencode => Box::new(OpencodeMapper::new()),
        _ => return None,
    })
}

/// Whether `path` was written at or after `ms` (Unix milliseconds), allowing the
/// moment an agent's log can lead its process's recorded start.
fn written_since(path: &Path, ms: u64) -> bool {
    std::fs::metadata(path)
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .is_some_and(|t| t.as_millis() as u64 + 2000 >= ms)
}

/// Whether what `path` gained since `offset` holds the user message `text`; moves
/// `offset` on. A log not there yet (a new session's appears with its first message),
/// or shorter than where it stood (replaced, nothing in it can be told apart), has not.
fn has_line(path: &Path, offset: &mut u64, kind: AgentKind, text: &str) -> bool {
    match std::fs::metadata(path) {
        Ok(m) if m.len() >= *offset => {}
        _ => return false,
    }
    let Ok((lines, end)) = read_lines(path, *offset) else {
        return false;
    };
    *offset = end;
    let Some(mut mapper) = mapper_for(kind) else {
        return false;
    };
    lines.iter().any(|l| {
        mapper.map_line(&l.text).iter().any(|e| {
            matches!(e, ChatEvent::Message { role: Role::User, text: t, .. }
                if same_message(text, t))
        })
    })
}

/// What `screen.read` reads, and so what a screen hash is over: the visible screen only.
/// herdr-core holds a read that asks for history after new output for ~2.5 s.
const SCREEN_READ_LINES: u64 = 0;

/// A 16-character hash of the last lines that show something, trailing space ignored:
/// the same for the same screen, whatever blank rows surround it. FNV-1a, so it is
/// the same on every build.
pub fn screen_hash(text: &str) -> String {
    let lines: Vec<&str> = text
        .lines()
        .map(str::trim_end)
        .filter(|l| !l.is_empty())
        .collect();
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in lines[lines.len().saturating_sub(12)..].join("\n").bytes() {
        h ^= u64::from(b);
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    format!("{h:016x}")
}

fn param_str<'a>(params: &'a Value, key: &str) -> Result<&'a str, RpcError> {
    params[key]
        .as_str()
        .ok_or_else(|| RpcError::new(INVALID_PARAMS, format!("{key} is required")))
}

fn unreadable(e: std::io::Error) -> RpcError {
    RpcError::new(LOG_UNREADABLE, format!("cannot read the log: {e}"))
}

impl Session {
    async fn handle(&mut self, line: &str) {
        let Ok(req) = serde_json::from_str::<Value>(line) else {
            eprintln!("pocketd: ignoring a line that is not JSON");
            return;
        };
        let (Some(method), id) = (req["method"].as_str(), &req["id"]) else {
            return;
        };
        // A mod may take a minute: it runs on its own task so the link keeps flowing.
        if method == "mods.run" && !id.is_null() {
            self.spawn_mod_run(id, &req["params"]);
            return;
        }
        // A clone may take a minute: on its own task too.
        if method == "mods.fetch" && !id.is_null() {
            self.spawn_mod_fetch(id, &req["params"]);
            return;
        }
        // `git` may be slow: answered on its own task too.
        if method == "project.info" && !id.is_null() {
            self.spawn_project_info(id, &req["params"]);
            return;
        }
        if method == "project.context" && !id.is_null() {
            self.spawn_project_context(id, &req["params"]);
            return;
        }
        if method == "project.ask" && !id.is_null() {
            self.spawn_project_ask(id, &req["params"]);
            return;
        }
        // The log's tail is read on the blocking pool: off the request loop.
        if method == "agent.transcript" && !id.is_null() {
            match self.transcript_plan(&req["params"]) {
                Ok((source, max_chars)) => {
                    let (out, id) = (self.out.clone(), id.clone());
                    tokio::spawn(async move {
                        match tail_events(source).await {
                            Ok(events) => {
                                let (text, truncated) =
                                    crate::summarize::log_text_capped(&events, max_chars);
                                out.response(&id, json!({"text": text, "truncated": truncated}));
                            }
                            Err(e) => out.error(&id, &e),
                        }
                    });
                }
                Err(e) => self.out.error(id, &e),
            }
            return;
        }
        // A summary is a model call on this machine: off the request loop too.
        if method == "agent.summarize" && !id.is_null() {
            match self.summarize_plan(&req["params"]) {
                Ok((cli, model, source)) => {
                    let (out, id) = (self.out.clone(), id.clone());
                    tokio::spawn(async move {
                        let result = match tail_events(source).await {
                            Ok(events) => {
                                let log = crate::summarize::log_text(&events);
                                crate::summarize::run(&cli, &model, &log).await
                            }
                            Err(e) => Err(e),
                        };
                        match result {
                            Ok(v) => out.response(&id, v),
                            Err(e) => out.error(&id, &e),
                        }
                    });
                }
                Err(e) => self.out.error(id, &e),
            }
            return;
        }
        // OpenCode's model list is a slow subprocess: off the request loop.
        if method == "agent.models" && !id.is_null() {
            match self.models_plan(&req["params"]).await {
                Ok(ModelsPlan::Opencode { bin, cwd }) => {
                    let (out, id) = (self.out.clone(), id.clone());
                    tokio::spawn(async move {
                        match run_opencode_models(&bin, &cwd).await {
                            Ok(v) => out.response(&id, v),
                            Err(e) => out.error(&id, &e),
                        }
                    });
                }
                Ok(ModelsPlan::Done(v)) => self.out.response(id, v),
                Err(e) => self.out.error(id, &e),
            }
            return;
        }
        let result = self.dispatch(method, &req["params"]).await;
        if id.is_null() {
            return; // a notification: nothing to answer
        }
        match result {
            Ok(v) => self.out.response(id, v),
            Err(e) => self.out.error(id, &e),
        }
    }

    fn spawn_project_info(&self, id: &Value, params: &Value) {
        let path = param_str(params, "path").map(str::to_string);
        let (out, id, home) = (self.out.clone(), id.clone(), self.home.clone());
        tokio::spawn(async move {
            let result = match path {
                Ok(path) => crate::project::info(&path, &home).await,
                Err(e) => Err(e),
            };
            match result {
                Ok(v) => out.response(&id, v),
                Err(e) => out.error(&id, &e),
            }
        });
    }

    fn spawn_project_context(&self, id: &Value, params: &Value) {
        let parsed = (|| {
            if !self.ready {
                return Err(hello_first());
            }
            let path = param_str(params, "path")?.to_string();
            let query = param_str(params, "query")?.to_string();
            let max_bytes = params
                .get("max_bytes")
                .and_then(Value::as_u64)
                .map(|n| n as usize)
                .unwrap_or(crate::context::DEFAULT_MAX_BYTES);
            Ok((path, query, max_bytes))
        })();
        let (out, id, home) = (self.out.clone(), id.clone(), self.home.clone());
        tokio::spawn(async move {
            let result = match parsed {
                Ok((path, query, max_bytes)) => {
                    crate::context::gather(&path, &home, &query, max_bytes)
                        .await
                        .map(|c| c.to_json())
                }
                Err(e) => Err(e),
            };
            match result {
                Ok(v) => out.response(&id, v),
                Err(e) => out.error(&id, &e),
            }
        });
    }

    fn spawn_project_ask(&self, id: &Value, params: &Value) {
        let parsed = (|| {
            if !self.ready {
                return Err(hello_first());
            }
            let path = param_str(params, "path")?.to_string();
            let query = param_str(params, "query")?.to_string();
            let cli = param_str(params, "cli")?.to_string();
            let model = match params.get("model") {
                None | Some(Value::Null) => String::new(),
                Some(Value::String(s)) => s.clone(),
                Some(_) => return Err(RpcError::new(INVALID_PARAMS, "model: a string")),
            };
            crate::summarize::check(&cli, &model)?;
            crate::context::check_query(&query)?;
            Ok((path, query, cli, model))
        })();
        let (out, id, home) = (self.out.clone(), id.clone(), self.home.clone());
        tokio::spawn(async move {
            let result = match parsed {
                Ok((path, query, cli, model)) => {
                    match crate::context::gather(&path, &home, &query, 24_000).await {
                        Ok(ctx) => crate::summarize::run_ask(&cli, &model, &ctx, &query).await,
                        Err(e) => Err(e),
                    }
                }
                Err(e) => Err(e),
            };
            match result {
                Ok(v) => out.response(&id, v),
                Err(e) => out.error(&id, &e),
            }
        });
    }

    /// The chat source and the character limit of an `agent.transcript`.
    fn transcript_plan(&mut self, params: &Value) -> Result<(ChatSource, usize), RpcError> {
        self.ready()?;
        let terminal = param_str(params, "terminal")?;
        let max_chars = params
            .get("max_chars")
            .and_then(Value::as_u64)
            .map(|n| {
                (n as usize).clamp(
                    crate::summarize::TRANSCRIPT_MIN_CHARS,
                    crate::summarize::TRANSCRIPT_MAX_CHARS,
                )
            })
            .unwrap_or(crate::summarize::TRANSCRIPT_DEFAULT_CHARS);
        let source = self.open_source(terminal, None, None, false)?;
        Ok((source, max_chars))
    }

    fn spawn_mod_run(&self, id: &Value, params: &Value) {
        let args = (|| {
            if !self.ready {
                return Err(hello_first());
            }
            let options = match &params["options"] {
                Value::Null => serde_json::Map::new(),
                Value::Object(m) => m.clone(),
                _ => return Err(RpcError::new(INVALID_PARAMS, "options: an object")),
            };
            Ok((
                param_str(params, "name")?.to_string(),
                params["arg"].as_str().map(str::to_string),
                options,
            ))
        })();
        let (out, id, home) = (self.out.clone(), id.clone(), self.home.clone());
        tokio::spawn(async move {
            let result = match args {
                Ok((name, arg, options)) => {
                    crate::mods::run(&home, &name, arg.as_deref(), &options)
                        .await
                        .map(|blocks| json!({"blocks": blocks}))
                }
                Err(e) => Err(e),
            };
            match result {
                Ok(v) => out.response(&id, v),
                Err(e) => out.error(&id, &e),
            }
        });
    }

    fn spawn_mod_fetch(&self, id: &Value, params: &Value) {
        let source = (|| {
            if self.hc.is_none() {
                return Err(hello_first());
            }
            crate::mod_source::parse_url(param_str(params, "url")?)
        })();
        let (out, id, home) = (self.out.clone(), id.clone(), self.home.clone());
        tokio::spawn(async move {
            let result = match source {
                Ok(source) => crate::mod_source::fetch(&home, &source).await,
                Err(e) => Err(e),
            };
            match result {
                Ok(v) => out.response(&id, v),
                Err(e) => out.error(&id, &e),
            }
        });
    }

    async fn dispatch(&mut self, method: &str, params: &Value) -> Result<Value, RpcError> {
        if method == "hello" {
            return self.hello(params).await;
        }
        // Needs neither hello nor herdr-core.
        if method == "preview.ports" {
            return Ok(json!({"ports": crate::preview::listening(&Proc::system())}));
        }
        self.ready()?;
        if method == "supervisor.start" {
            if !self.backend.ovchar() {
                return Err(RpcError::new(
                    INVALID_PARAMS,
                    "the supervisor is for the ovchar backend",
                ));
            }
            return self.start_supervisor().await;
        }
        if method == "ask.answer" {
            return self.answer(params).await;
        }
        if method == "agent.send" {
            return self.send(params).await;
        }
        if method == "agent.models" {
            return self.models(params).await;
        }
        if method == "agent.set_model" {
            return self.set_model(params).await;
        }
        match method {
            "agents.subscribe" => {
                self.agents_subscribed = true;
                self.down_sent = self.down.clone();
                Ok(json!({"agents": self.table.agents(), "down": self.down}))
            }
            "chat.subscribe" => self.chat_subscribe(params),
            "chat.older" => self.chat_older(params),
            "chat.unsubscribe" => {
                self.subs.remove(param_str(params, "sub")?);
                Ok(json!({}))
            }
            "agent.interrupt" => {
                let t = param_str(params, "terminal")?;
                self.check_run(t, params).await?;
                self.term_interrupt(t).await?;
                Ok(json!({}))
            }
            "agent.end" => {
                let t = param_str(params, "terminal")?;
                self.check_run(t, params).await?;
                self.term_kill(t).await?;
                Ok(json!({}))
            }
            "agents.kinds" => {
                let installed = crate::start::installed().await;
                let agents: Vec<Value> = crate::start::KNOWN
                    .iter()
                    .filter(|k| installed.contains(&k.0))
                    .map(|(kind, label)| json!({"kind": kind, "label": label}))
                    .collect();
                let t: Value = match self.hc.as_ref() {
                    Some(hc) => hc
                        .call("templates.list", json!({}))
                        .await
                        .map_err(|e| hc_error(&e))?,
                    None => json!({"templates": []}),
                };
                let templates: Vec<Value> = t["templates"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter(|t| t["error"].is_null())
                    .map(|t| json!({"name": t["name"], "description": t["description"]}))
                    .collect();
                Ok(json!({"agents": agents, "templates": templates}))
            }
            "agent.start" => {
                if self.backend == Backend::Tmux {
                    return self.start_in_tmux(params).await;
                }
                if self.backend.ovchar() {
                    return self.start_ovchar(params).await;
                }
                let hc = connected(&self.hc)?;
                let cwd = crate::fs::resolve(param_str(params, "cwd")?, &self.home)?;
                if !cwd.is_dir() {
                    return Err(RpcError::new(INVALID_PARAMS, "cwd: not a folder"))
                        .map_err(|e| e.with_data(json!({"kind": "not_found"})));
                }
                let message = params["message"].as_str().filter(|m| !m.trim().is_empty());
                let shell = params["template"].is_null() && params["kind"] == "shell";
                // No argv and no line: hc starts that machine's own shell.
                let argv: Vec<String> = if shell {
                    Vec::new()
                } else if let Some(name) = params["template"].as_str() {
                    let t: Value = hc
                        .call("templates.list", json!({}))
                        .await
                        .map_err(|e| hc_error(&e))?;
                    let usable = t["templates"]
                        .as_array()
                        .into_iter()
                        .flatten()
                        .any(|t| t["name"] == name && t["error"].is_null());
                    if !usable {
                        return Err(RpcError::new(INVALID_PARAMS, format!("no template {name}")));
                    }
                    // hc sends the template's body plus the rest of argv as the first message.
                    std::iter::once(name.to_string())
                        .chain(message.map(str::to_string))
                        .collect()
                } else {
                    known_argv(param_str(params, "kind")?).await?
                };
                let mut labels = json!({ (agents::STARTED_LABEL): "1" });
                if shell {
                    labels["pocket-kind"] = json!("shell");
                }
                let mut run = json!({"cwd": cwd, "no_parent": true, "labels": labels});
                if !shell {
                    run["argv"] = json!(argv);
                }
                let r: Value = hc
                    .call("terminal.run", run)
                    .await
                    .map_err(|e| hc_error(&e))?;
                // The desk app shows it too.
                if let Some(t) = r["address"].as_str() {
                    tokio::spawn(crate::layout::sync(
                        self.socket.clone(),
                        self.home.clone(),
                        vec![(t.to_string(), cwd.to_string_lossy().into_owned())],
                    ));
                }
                Ok(json!({"terminal": r["address"]}))
            }
            "agent.put" => {
                let t = param_str(params, "terminal")?;
                self.check_run(t, params).await?;
                let name = param_str(params, "name")?;
                let data = param_str(params, "data")?;
                // A bare file name: hc keeps it, and a path in it would be a path.
                if name.is_empty() || name.contains('/') || name == "." || name == ".." {
                    return Err(RpcError::new(INVALID_PARAMS, "name: a file name"));
                }
                // hc takes at most 8 MiB raw, which is 4/3 of that in base64.
                if data.len() > 8 * 1024 * 1024 / 3 * 4 + 4 {
                    return Err(RpcError::new(INVALID_PARAMS, "data: at most 8 MiB"));
                }
                if t.starts_with("tmux-") || t.starts_with(crate::ovchar::PREFIX) {
                    // Only a listed pane has a folder: never a path made of the address.
                    if t.starts_with("tmux-") {
                        self.pane_id(t)?;
                    } else if self.table.terminal(t).is_none() {
                        return Err(RpcError::new(NO_SUCH_TERMINAL, format!("no session {t}")));
                    }
                    let bytes = crate::fs::unbase64(data)
                        .ok_or_else(|| RpcError::new(INVALID_PARAMS, "data: base64"))?;
                    // Where hc keeps its own: one folder per terminal, never overwritten.
                    let dir = self.home.join(".local/state/pocketdevdesk/files").join(t);
                    let path = crate::fs::put_new(&dir, name, &bytes)
                        .map_err(|e| crate::fs::fs_error(&e, &dir))?;
                    return Ok(json!({"path": path}));
                }
                let r: Value = connected(&self.hc)?
                    .call(
                        "terminal.put",
                        json!({"terminal": t, "name": name, "data": data}),
                    )
                    .await
                    .map_err(|e| hc_error(&e))?;
                Ok(json!({"path": r["path"]}))
            }
            "fs.list" => {
                let path = crate::fs::resolve(param_str(params, "path")?, &self.home)?;
                blocking(move || crate::fs::list(&path)).await
            }
            "fs.read" => {
                let path = crate::fs::resolve(param_str(params, "path")?, &self.home)?;
                blocking(move || crate::fs::read(&path)).await
            }
            "fs.write" => {
                let expect = params.get("expect");
                let num = |k: &str| expect.and_then(|e| e.get(k)).and_then(Value::as_u64);
                let (Some(size), Some(mtime)) = (num("size"), num("mtime")) else {
                    return Err(RpcError::new(
                        INVALID_PARAMS,
                        "expect: the size and mtime that fs.read gave",
                    ));
                };
                let path = crate::fs::resolve(param_str(params, "path")?, &self.home)?;
                let text = param_str(params, "text")?.to_string();
                blocking(move || crate::fs::write(&path, &text, size, mtime)).await
            }
            "fs.chunk" => {
                let offset = params
                    .get("offset")
                    .and_then(Value::as_u64)
                    .ok_or_else(|| RpcError::new(INVALID_PARAMS, "offset must be a number"))?;
                let path = crate::fs::resolve(param_str(params, "path")?, &self.home)?;
                blocking(move || crate::fs::chunk(&path, offset)).await
            }
            "mods.list" => Ok(crate::mods::list(&self.home)),
            "mods.install" => crate::mod_source::install(
                &self.home,
                param_str(params, "stage")?,
                param_str(params, "commit")?,
            ),
            "gallery.status" => Ok(crate::gallery::status(&self.home)),
            "gallery.install" => crate::gallery::install(&self.home, params),
            "gallery.remove" => crate::gallery::remove(&self.home, params),
            "commands.list" => {
                let t = param_str(params, "terminal")?;
                let a = self
                    .table
                    .agent(t)
                    .ok_or_else(|| RpcError::new(NO_SUCH_TERMINAL, format!("no agent on {t}")))?;
                let project = std::path::PathBuf::from(a.project_root.as_deref().unwrap_or(&a.cwd));
                let commands = agents::commands::commands_for(a.kind, &self.home, &project);
                Ok(json!({"commands": commands}))
            }
            "agent.type" => {
                // Straight from the phone's keyboard, as typed: only into a plain shell. An
                // agent's screen may hold a prompt a typed letter would answer.
                let t = param_str(params, "terminal")?;
                self.check_run(t, params).await?;
                // The live read decides (never the cache): `Ok(false)` is a plain shell.
                let shell = matches!(self.guard(t, params, Stage::Keys).await, Ok(false));
                if !shell {
                    return Err(RpcError::new(
                        INVALID_PARAMS,
                        "Typing straight in is only for a plain terminal",
                    ));
                }
                let text = param_str(params, "text")?;
                if text.is_empty()
                    || text.chars().count() > 256
                    || text.chars().any(char::is_control)
                {
                    return Err(RpcError::new(
                        INVALID_PARAMS,
                        "text: 1 to 256 characters, no control keys (they are keys)",
                    ));
                }
                self.term_type(t, text.as_bytes())
                    .await
                    .map_err(|(e, maybe)| {
                        if maybe {
                            RpcError::new(
                                UNCONFIRMED,
                                "Couldn't tell if it was typed - look at the screen",
                            )
                        } else {
                            e
                        }
                    })?;
                Ok(json!({}))
            }
            "agent.keys" => {
                let t = param_str(params, "terminal")?;
                self.check_run(t, params).await?;
                let keys = nav_keys(&params["keys"])?;
                self.guard(t, params, Stage::Keys).await?;
                let bytes: Vec<u8> = keys
                    .iter()
                    .filter_map(|k| crate::tmux::key_bytes(k))
                    .flatten()
                    .collect();
                // Typed at once; terminal.keys is the fallback, slow but always there, and
                // only for keys that surely did not land: a second arrow moves on, a second
                // Space toggles back.
                if let Err((e, maybe_typed)) = self.term_type(t, &bytes).await {
                    if maybe_typed {
                        return Err(RpcError::new(
                            UNCONFIRMED,
                            "Couldn't tell if the keys landed - look at the screen",
                        ));
                    }
                    // tmux and Ovchar have no slower way to press keys.
                    if t.starts_with("tmux-") || t.starts_with(crate::ovchar::PREFIX) {
                        return Err(e);
                    }
                    // terminal.keys presses after ~3 s of quiet: no gap before an Enter,
                    // and it knows only the panel's keys.
                    if keys
                        .iter()
                        .any(|k| k == "enter" || hc::key_bytes(k).is_none())
                    {
                        return Err(RpcError::new(HC_ERROR, "Couldn't type into the terminal"));
                    }
                    self.term_keys(t, &keys).await?;
                }
                Ok(json!({}))
            }
            "screen.subscribe" => self.screen_subscribe(params).await,
            "screen.unsubscribe" => {
                self.screens.remove(param_str(params, "sub")?);
                Ok(json!({}))
            }
            "screen.read" => {
                let t = param_str(params, "terminal")?;
                let lines = params["lines"].as_u64().unwrap_or(SCREEN_READ_LINES);
                let text = self.term_read(t, lines).await?;
                Ok(json!({"text": text, "screen_hash": screen_hash(&text)}))
            }
            other => Err(RpcError::new(
                METHOD_NOT_FOUND,
                format!("unknown method {other}"),
            )),
        }
    }

    /// A line into an agent's input: pasted, seen in the box, checked again, submitted with
    /// Enter, and seen leaving the box. Anything refused or failed after the paste takes the
    /// paste back out. Never `Ok` while the line is still in the box.
    /// `agent.send`: type a line into an agent and say how it is known to have arrived:
    /// `seen` (its log has it), `queued` (the agent shows it queued behind its turn) or
    /// `trusted` (no log to watch; the screen showed it leave the box). With `retry`, a
    /// line its log already has since `since` is not typed again, and a line still in
    /// the input box gets only its Enter.
    async fn send(&mut self, params: &Value) -> Result<Value, RpcError> {
        let t = param_str(params, "terminal")?.to_string();
        self.check_run(&t, params).await?;
        let text = param_str(params, "text")?.to_string();
        let retry = params["retry"].as_bool().unwrap_or(false);
        let since = params["since"].as_u64();
        let log = self.log_for(&t);
        if !self.guard(&t, params, Stage::Line).await? {
            // A shell: typed raw, then Enter. hc's terminal.send can wait 60 s for a desk
            // draft before its Enter.
            let paste = format!("\x1b[200~{}\x1b[201~", typeable(&text));
            self.term_type(&t, paste.as_bytes())
                .await
                .map_err(paste_error)?;
            self.term_type(&t, b"\r")
                .await
                .map_err(|_| unsure(UNSURE_SENT))?;
            return Ok(json!({"sent": "trusted"}));
        }
        self.send_line(&t, params, &text, log, retry, since).await
    }

    /// For a Codex agent, the rollouts there are now: a rollout begun after them in its
    /// folder is a new session of its, or of a neighbour's (told apart by the line sent).
    fn fresh_for(&self, t: &str) -> Option<Fresh> {
        if self.table.agent(t)?.kind != AgentKind::Codex {
            return None;
        }
        Some(Fresh {
            cwd: work_dir(self.table.terminal(t)?).to_string(),
            known: agents::codex::rollouts(&self.home),
            home: self.home.clone(),
            read: HashMap::new(),
        })
    }

    /// `agent.models`: the models the agent's own picker offers. Claude's and Codex's are
    /// read from the picker itself (opened, read, closed); OpenCode's from its CLI.
    async fn models(&mut self, params: &Value) -> Result<Value, RpcError> {
        match self.models_plan(params).await? {
            ModelsPlan::Done(v) => Ok(v),
            ModelsPlan::Opencode { bin, cwd } => run_opencode_models(&bin, &cwd).await,
        }
    }

    /// Everything of `agent.models` that needs the session; OpenCode's slow CLI call is
    /// left to the caller, so it can run off the request loop.
    async fn models_plan(&mut self, params: &Value) -> Result<ModelsPlan, RpcError> {
        self.ready()?;
        let t = param_str(params, "terminal")?.to_string();
        let kind = self.model_ready(&t, params).await?;
        if kind == AgentKind::Opencode {
            let (bin, cwd) = self.opencode_cmd(&t)?;
            return Ok(ModelsPlan::Opencode { bin, cwd });
        }
        let screen = self.open_model_picker(&t, kind).await?;
        // Closed again at once: reading is all this was for.
        let _ = self.term_type(&t, ESC).await;
        let rows = parse_picker(kind, &screen)
            .map(|p| p.rows)
            .unwrap_or_default();
        Ok(ModelsPlan::Done(json!({"models": rows})))
    }

    /// `agent.set_model {terminal, id}`: picks `id` in the agent's own picker, for this
    /// session only, one checked step at a time. Anything unexpected backs out with Esc.
    async fn set_model(&mut self, params: &Value) -> Result<Value, RpcError> {
        let t = param_str(params, "terminal")?.to_string();
        self.check_run(&t, params).await?;
        let id = param_str(params, "id")?.to_string();
        let kind = self.model_ready(&t, params).await?;
        if kind == AgentKind::Opencode {
            return self.set_opencode_model(&t, &id).await;
        }
        let screen = self.open_model_picker(&t, kind).await?;
        let picker = parse_picker(kind, &screen).ok_or_else(not_switched)?;
        let (Some(at), Some(target)) = (
            picker.selected,
            picker.rows.iter().position(|r| r.label == id),
        ) else {
            self.back_out(&t, 1).await;
            return Err(RpcError::new(
                NO_MODELS,
                format!("{id} is not in its list any more"),
            ));
        };
        let label = picker.rows[target].label.clone();
        let key: &[u8] = if target < at { UP } else { DOWN };
        for _ in 0..at.abs_diff(target) {
            self.term_type(&t, key)
                .await
                .map_err(|_| unsure(UNSURE_SWITCH))?;
        }
        let on_it = self
            .read_until(&t, |s| {
                parse_picker(kind, s).is_some_and(|p| p.selected == Some(target))
            })
            .await;
        if on_it.is_none() {
            self.back_out(&t, 1).await;
            return Err(not_switched());
        }
        if kind == AgentKind::Codex {
            // Its reasoning level comes next: the one it offers is kept.
            self.term_type(&t, b"\r")
                .await
                .map_err(|_| unsure(UNSURE_SWITCH))?;
            if self
                .read_until(&t, |s| codex_effort_showing(s, &label))
                .await
                .is_none()
            {
                self.back_out(&t, 2).await;
                return Err(not_switched());
            }
        }
        if kind == AgentKind::Agy {
            // Enter is agy's only way to pick (it also becomes its default, as the phone
            // says before switching); done once it says so.
            self.term_type(&t, b"\r")
                .await
                .map_err(|_| unsure(UNSURE_SWITCH))?;
            self.read_until(&t, |s| agy_model_set(s, &label))
                .await
                .ok_or_else(|| unsure(UNSURE_SWITCH))?;
            return Ok(json!({"model": label}));
        }
        // `s`: this session only, never the default for every new one.
        self.term_type(&t, b"s")
            .await
            .map_err(|_| unsure(UNSURE_SWITCH))?;
        let after = self
            .read_until(&t, |s| {
                claude_confirm_showing(s)
                    || parse_picker(kind, s).is_none() && !codex_effort_showing(s, &label)
            })
            .await
            .ok_or_else(|| unsure(UNSURE_SWITCH))?;
        if kind == AgentKind::Claude && claude_confirm_showing(&after) {
            // "Switch model?": the conversation is re-read by the new model. The person
            // chose it; only its Yes, selected, is pressed.
            if !claude_confirm_selected(&after, &label) {
                self.back_out(&t, 1).await;
                return Err(not_switched());
            }
            self.term_type(&t, b"\r")
                .await
                .map_err(|_| unsure(UNSURE_SWITCH))?;
            self.read_until(&t, |s| !claude_confirm_showing(s))
                .await
                .ok_or_else(|| unsure(UNSURE_SWITCH))?;
        }
        Ok(json!({"model": label}))
    }

    async fn set_opencode_model(&self, t: &str, id: &str) -> Result<Value, RpcError> {
        let models = self.opencode_models(t).await?;
        let Some(m) = models.iter().find(|m| m.id == id) else {
            return Err(RpcError::new(
                NO_MODELS,
                format!("{id} is not in its list any more"),
            ));
        };
        let name = m.label.clone();
        self.open_model_picker(t, AgentKind::Opencode).await?;
        // The name up to its details ("qwen3 (40k, local)"): the search matches words.
        let search = name.split(" (").next().unwrap_or(&name).to_string();
        self.term_type(t, typeable(&search).as_bytes())
            .await
            .map_err(|_| unsure(UNSURE_SWITCH))?;
        // Only its row left under the search: Enter picks it, whatever is highlighted.
        let alone = |s: &str| {
            let rows = opencode_filtered(s);
            rows.len() == 1 && (rows[0] == name || rows[0].starts_with(&format!("{name} ")))
        };
        if self.read_until(t, alone).await.is_none() {
            self.back_out(t, 1).await;
            return Err(RpcError::new(
                NO_MODELS,
                format!("Couldn't single out {name} in its list: pick it at the desk"),
            ));
        }
        self.term_type(t, b"\r")
            .await
            .map_err(|_| unsure(UNSURE_SWITCH))?;
        self.read_until(t, |s| !opencode_picker_showing(s))
            .await
            .ok_or_else(|| unsure(UNSURE_SWITCH))?;
        Ok(json!({"model": name}))
    }

    /// The agent `t` can have its model listed or switched now: it has a picker pocketd
    /// can drive, it is not working, and nothing waits on its screen.
    async fn model_ready(&self, t: &str, params: &Value) -> Result<AgentKind, RpcError> {
        let agent = self
            .table
            .agent(t)
            .ok_or_else(|| RpcError::new(NO_SUCH_TERMINAL, format!("no agent on {t}")))?;
        let kind = agent.kind;
        if picker_command(kind).is_none() {
            return Err(RpcError::new(
                NO_MODELS,
                "This agent's model can't be switched from the phone yet",
            ));
        }
        if agent.phase == Phase::Working {
            return Err(RpcError::new(
                NO_MODELS,
                "Switch models when it stops working",
            ));
        }
        self.guard(t, params, Stage::Line).await?;
        Ok(kind)
    }

    /// Types the agent's picker command into its empty input and waits for the picker.
    /// A draft typed at the desk is left as it was: what was typed is taken back out.
    async fn open_model_picker(&self, t: &str, kind: AgentKind) -> Result<String, RpcError> {
        let cmd = picker_command(kind).ok_or_else(not_switched)?;
        self.term_type(t, cmd.as_bytes())
            .await
            .map_err(|_| RpcError::new(HC_ERROR, "Couldn't type into it"))?;
        // Waits for the whole command alone in the input: Codex suggests it above its
        // input while the last letters are still arriving. A draft never gets there.
        let typed = self.read_until(t, |s| input_holds_only(s, cmd)).await;
        if typed.is_none() {
            let _ = self.term_type(t, &vec![0x7f; cmd.len()]).await;
            return Err(RpcError::new(
                NO_MODELS,
                "Something is typed in its input at the desk: not switched",
            ));
        }
        self.term_type(t, b"\r")
            .await
            .map_err(|_| unsure(UNSURE_SWITCH))?;
        let shows = |s: &str| match kind {
            AgentKind::Opencode => opencode_picker_showing(s),
            _ => parse_picker(kind, s).is_some(),
        };
        self.read_until(t, shows)
            .await
            .ok_or_else(|| unsure("The model picker didn't open: look at the screen"))
    }

    /// Esc `times`: out of a picker (and Codex's reasoning step) without choosing.
    async fn back_out(&self, t: &str, times: usize) {
        for _ in 0..times {
            let _ = self.term_type(t, ESC).await;
        }
    }

    /// Reads the screen until `done` holds for it (a few tenths of a second at most).
    async fn read_until(&self, t: &str, done: impl Fn(&str) -> bool) -> Option<String> {
        for _ in 0..PICKER_READS {
            if let Ok(s) = self.read_text(t).await {
                if done(&s) {
                    return Some(s);
                }
            }
            tokio::time::sleep(PASTE_WAIT).await;
        }
        None
    }

    /// `opencode models --verbose`, run by the agent's own binary in its folder.
    async fn opencode_models(&self, t: &str) -> Result<Vec<agents::models::ModelRow>, RpcError> {
        let (bin, cwd) = self.opencode_cmd(t)?;
        opencode_rows(&bin, &cwd).await
    }

    /// The OpenCode binary of terminal `t` and the folder to run it in.
    fn opencode_cmd(&self, t: &str) -> Result<(PathBuf, PathBuf), RpcError> {
        let term = self
            .table
            .terminal(t)
            .ok_or_else(|| RpcError::new(NO_SUCH_TERMINAL, format!("no agent on {t}")))?;
        let bin = std::env::var("POCKETD_OPENCODE")
            .ok()
            .map(PathBuf::from)
            .or_else(|| {
                // A resumed terminal's foreground is `sh -lc '… opencode …'`: look below it.
                let proc = Proc::system();
                let mut pids = vec![term.foreground.as_ref()?.pid];
                for depth in 0..4 {
                    let exe = pids.iter().find_map(|p| {
                        std::fs::read_link(format!("/proc/{p}/exe"))
                            .ok()
                            .filter(|e| e.to_string_lossy().contains("opencode"))
                    });
                    if exe.is_some() || depth == 3 {
                        return exe;
                    }
                    pids = pids.iter().flat_map(|p| proc.children(*p)).collect();
                }
                None
            });
        let bin = bin.unwrap_or_else(|| PathBuf::from("opencode"));
        Ok((bin, PathBuf::from(work_dir(term))))
    }

    /// The log a line sent to `t` will show up in, if pocketd can tell: for Claude the
    /// running session's (even before its first line), else the chat's own.
    fn log_for(&mut self, t: &str) -> Option<(PathBuf, AgentKind)> {
        let kind = self.table.agent(t)?.kind;
        if kind == AgentKind::Claude {
            let fg = self.table.terminal(t)?.foreground.clone();
            if let Some(p) = fg.and_then(|f| session_log_path(&self.home, f.pid, &f.cwd)) {
                return Some((p, kind));
            }
        }
        self.forget_ended_logs();
        if !self.logs.contains_key(t) {
            let _ = self.open_source(t, None, None, true);
        }
        self.logs.get(t).map(|p| (p.clone(), kind))
    }

    #[allow(clippy::too_many_arguments)]
    async fn send_line(
        &self,
        t: &str,
        params: &Value,
        text: &str,
        log: Option<(PathBuf, AgentKind)>,
        retry: bool,
        since: Option<u64>,
    ) -> Result<Value, RpcError> {
        let clean = typeable(text);
        // The end of the paste's last line tells where it sits on the screen. Too short
        // to tell from other rows: not watched, and Enter is trusted.
        let last = clean
            .lines()
            .rfind(|l| !l.trim().is_empty())
            .unwrap_or("")
            .trim();
        let skip = last.chars().count().saturating_sub(20);
        let tail: String = if last.chars().count() < 4 {
            String::new()
        } else {
            last.chars().skip(skip).collect()
        };
        let now = log
            .as_ref()
            .map(|(p, _)| std::fs::metadata(p).map_or(0, |m| m.len()));
        let file = log.as_ref().map(|(p, _)| p.to_string_lossy().into_owned());
        // A retry asks the log from where it stood before the first try. Without that
        // offset, or with one into another file or past its end, nothing in the log can
        // say whether the first try landed.
        let from = if retry {
            since.filter(|&s| {
                now.is_some_and(|n| s <= n)
                    && params["since_file"]
                        .as_str()
                        .is_none_or(|f| Some(f) == file.as_deref())
            })
        } else {
            now
        };
        // A slash command is logged late (Claude: when its picker closes) or never: the
        // screen, its line leaving the box, is the proof.
        let command = clean.trim_start().starts_with('/') && clean.trim().lines().count() == 1;
        let mut watch = match (&log, from) {
            _ if command => None,
            (Some((p, kind)), Some(from)) => {
                LogWatch::open(Some((p, from)), *kind, self.fresh_for(t), &clean)
            }
            // No log yet: a Codex session writes its rollout with its first message.
            (None, _) => self
                .table
                .agent(t)
                .and_then(|a| LogWatch::open(None, a.kind, self.fresh_for(t), &clean)),
            _ => None,
        };
        let sent = |how: &str| json!({"sent": how, "log_offset": from, "log_file": file});
        let mut entered = false;
        if retry {
            if watch.as_mut().is_some_and(LogWatch::seen) {
                return Ok(sent("seen"));
            }
            let screen = self.read_text(t).await.map_err(|_| unsure(UNSURE_SENT))?;
            if queued(&screen, &tail) {
                // The first try waits behind the agent's turn: it is there.
                return Ok(sent("queued"));
            }
            if !tail.is_empty() && in_input(&screen, &tail) {
                // Typed before and never entered: only its Enter, never the text again.
                return self
                    .submit(t, params, &tail, 0, &mut entered, &mut watch)
                    .await
                    .map(sent)
                    .map_err(|e| with_offset(e, from, &file));
            }
            if log.is_some() && from.is_none() {
                return Err(unsure(UNSURE_SENT));
            }
        }
        // Markers already in the input are an earlier paste's, no proof of this one.
        let before = match self.read_text(t).await {
            Ok(s) => markers(&s),
            Err(_) => usize::MAX,
        };
        let paste = format!("\x1b[200~{clean}\x1b[201~");
        self.term_type(t, paste.as_bytes())
            .await
            .map_err(|e| with_offset(paste_error(e), from, &file))?;
        match self
            .submit(t, params, &tail, before, &mut entered, &mut watch)
            .await
        {
            Ok(how) => Ok(sent(how)),
            Err(e) => {
                // Ctrl-U clears one line of the box: one press per pasted line, and two
                // more for luck (on an empty box they do nothing).
                // After an Enter the line may be gone and the agent showing something else:
                // nothing is cleared into it.
                if !entered {
                    let presses = clean.lines().count().max(1) + 2;
                    let cleared = self.term_type(t, &vec![0x15u8; presses]).await.is_ok();
                    // Still in the input after the clearing: a later send would type it
                    // twice, so it is unsure, never "not sent".
                    let still = !tail.is_empty()
                        && self.read_text(t).await.is_ok_and(|s| in_input(&s, &tail));
                    if !cleared || still {
                        return Err(with_offset(unsure(UNSURE_SENT), from, &file));
                    }
                }
                Err(with_offset(e, from, &file))
            }
        }
    }

    #[allow(clippy::too_many_arguments)]
    async fn submit(
        &self,
        t: &str,
        params: &Value,
        tail: &str,
        markers_before: usize,
        entered: &mut bool,
        watch: &mut Option<LogWatch>,
    ) -> Result<&'static str, RpcError> {
        let cant_check = || RpcError::new(HC_ERROR, "Couldn't check the screen - not sent");
        // Wait (a few reads at most) until the paste shows in the input box: an Enter right
        // behind it is read as a newline inside it. A paste that never shows there gets no
        // Enter: the keys may have gone into a dialog the phone cannot read, whose
        // highlighted option an Enter would confirm. An agent that collapses a long paste
        // shows its marker instead.
        let mut boxed = None;
        let mut shown = false;
        let mut collapsed = false;
        for _ in 0..PASTE_READS {
            let text = self.read_text(t).await.map_err(|_| cant_check())?;
            if in_input(&text, tail) {
                shown = true;
                // None when the tail wraps across rows: then only the log confirms.
                boxed = tail_row(&text, tail);
            }
            collapsed = markers(&text) > markers_before;
            if tail.is_empty() || shown || collapsed {
                break;
            }
            tokio::time::sleep(PASTE_WAIT).await;
        }
        let never_shown = !tail.is_empty() && !shown && !collapsed;
        for attempt in 0..2 {
            if let Err(e) = self.guard(t, params, Stage::Enter).await {
                if *entered {
                    // An Enter has gone: whether it landed is not known any more.
                    return Err(unsure(UNSURE_SENT));
                }
                return Err(if e.code == PROMPT_SHOWING || e.code == SCREEN_CHANGED {
                    RpcError::new(e.code, "Not sent - the prompt changed")
                        .with_data(e.data.unwrap_or(Value::Null))
                } else {
                    cant_check()
                });
            }
            if never_shown {
                return Err(RpcError::new(
                    HC_ERROR,
                    "The text never showed in the agent's input - not sent",
                ));
            }
            *entered = true;
            if self.term_type(t, b"\r").await.is_err() {
                // It may have been half written: not known whether it landed.
                return Err(unsure(UNSURE_SENT));
            }
            if watch.is_none() && boxed.is_none() {
                // Collapsed or never seen, and no log: nothing to watch for.
                return Ok("trusted");
            }
            // The log is the proof; without one, the line leaving its row is.
            let ticks = if watch.is_some() {
                LOG_CONFIRM_TICKS
            } else {
                SCREEN_CONFIRM_TICKS
            };
            let mut left = false;
            let mut again = false;
            for i in 0..ticks {
                tokio::time::sleep(CONFIRM_TICK).await;
                if watch.as_mut().is_some_and(LogWatch::seen) {
                    return Ok("seen");
                }
                let text = self.read_text(t).await.map_err(|_| unsure(UNSURE_SENT))?;
                if queued(&text, tail) {
                    return Ok("queued");
                }
                if boxed.is_none_or(|row| tail_row(&text, tail) != Some(row)) {
                    // No log of its own, only rollouts begun since: their silence proves
                    // nothing (Codex may keep them elsewhere), the screen still does.
                    if watch.as_ref().is_none_or(|w| w.log.is_none()) {
                        return Ok("trusted");
                    }
                    left = true;
                } else if watch.is_some() && attempt == 0 && i + 1 >= SECOND_ENTER_TICKS {
                    // Still in its row a second later and not in the log: the Enter was lost.
                    again = true;
                    break;
                }
            }
            if left {
                // Gone from its row, yet the log never had it: the paste may never have
                // landed (seen on the owner's phone). With a log, only the log proves a send.
                return Err(unsure(UNSURE_SENT));
            }
            if attempt == 1 || (watch.is_some() && !again) {
                return Err(unsure(UNSURE_SENT));
            }
        }
        Err(unsure(UNSURE_SENT))
    }

    async fn read_text(&self, t: &str) -> Result<String, RpcError> {
        self.term_read(t, SCREEN_READ_LINES).await
    }

    /// The screen of `t` with its last `lines` of scrollback (0: the visible screen). A
    /// `tmux-` address is a tmux pane, an `ov-` one an Ovchar session (its visible screen
    /// only); anything else is read from herdr-core as before.
    async fn term_read(&self, t: &str, lines: u64) -> Result<String, RpcError> {
        if let Some(id) = crate::ovchar::session_id(t) {
            let s = self
                .supervisor()
                .await?
                .screen(id)
                .await
                .map_err(supervisor_error)?;
            return Ok(s["text"].as_str().unwrap_or_default().to_string());
        }
        if t.starts_with("tmux-") {
            let pane = self.pane_id(t)?;
            return self
                .tmux
                .read(&pane, lines, false)
                .await
                .map_err(tmux_error);
        }
        let read: hc::types::ReadResult = connected(&self.hc)?
            .call("terminal.read", json!({"terminal": t, "lines": lines}))
            .await
            .map_err(|e| hc_error(&e))?;
        Ok(read.text)
    }

    /// Who the pane at `t` is, as the list last said (tmux is not asked here).
    fn pane_id(&self, t: &str) -> Result<PaneId, RpcError> {
        self.table
            .terminal(t)
            .and_then(PaneId::of)
            .ok_or_else(|| RpcError::new(NO_SUCH_TERMINAL, format!("no pane {t}")))
    }

    /// Types `bytes` into `t`. A failure says whether they may have landed (`true` once
    /// written): only bytes that surely did not may be typed again another way. A `tmux-`
    /// address is a tmux pane; anything else is typed into herdr-core as before.
    async fn term_type(&self, t: &str, bytes: &[u8]) -> Result<(), (RpcError, bool)> {
        if t.starts_with(crate::ovchar::PREFIX) {
            // Typing cannot be taken back: the session must still be running, ours, first.
            let (mut c, id) = self.own_session(t).await.map_err(|e| (e, false))?;
            return c
                .write(&id, bytes)
                .await
                .map_err(|(e, landed)| (supervisor_error(e), landed));
        }
        if t.starts_with("tmux-") {
            // Typing cannot be taken back: the pane must still be the listed one first.
            let pane = self.pane_id(t).map_err(|e| (e, false))?;
            self.tmux
                .check(&pane)
                .await
                .map_err(|e| (tmux_error(e), false))?;
            return self
                .tmux
                .type_bytes(pane.pane, bytes)
                .await
                .map_err(|(e, landed)| (tmux_error(e), landed));
        }
        hc::type_bytes_or_untyped(&self.socket, t, bytes)
            .await
            .map_err(|(e, landed)| (hc_error(&e), landed))
    }

    /// Presses named keys (`down`, `space`, `enter` ...) on `t`. herdr-core presses each
    /// after a quiet moment. A `tmux-` address is a tmux pane.
    async fn term_keys(&self, t: &str, keys: &[String]) -> Result<(), RpcError> {
        if t.starts_with("tmux-") || t.starts_with(crate::ovchar::PREFIX) {
            let mut bytes = Vec::new();
            for k in keys {
                let b = crate::tmux::key_bytes(k)
                    .ok_or_else(|| RpcError::new(INVALID_PARAMS, format!("no key {k}")))?;
                bytes.extend(b);
            }
            return self.term_type(t, &bytes).await.map_err(|(e, _)| e);
        }
        connected(&self.hc)?
            .call::<Value>("terminal.keys", json!({"terminal": t, "keys": keys}))
            .await
            .map_err(|e| hc_error(&e))?;
        Ok(())
    }

    /// Stops what the agent on `t` is doing (herdr-core: its own interrupt key).
    async fn term_interrupt(&self, t: &str) -> Result<(), RpcError> {
        if t.starts_with("tmux-") || t.starts_with(crate::ovchar::PREFIX) {
            let kind = self
                .table
                .agent(t)
                .ok_or_else(|| RpcError::new(NO_SUCH_TERMINAL, format!("no agent on {t}")))?
                .kind;
            return self
                .term_type(t, crate::tmux::stop_key(kind))
                .await
                .map_err(|(e, _)| e);
        }
        connected(&self.hc)?
            .call::<Value>("terminal.interrupt", json!({"terminal": t}))
            .await
            .map_err(|e| hc_error(&e))?;
        Ok(())
    }

    /// Ends the terminal `t` and what runs in it.
    async fn term_kill(&self, t: &str) -> Result<(), RpcError> {
        if t.starts_with(crate::ovchar::PREFIX) {
            // Only a session of this supervisor's that still runs: its own child, reaped.
            let (mut c, id) = self.own_session(t).await?;
            c.stop(&id).await.map_err(supervisor_error)?;
            return Ok(());
        }
        if t.starts_with("tmux-") {
            let pane = self.pane_id(t)?;
            self.tmux.check(&pane).await.map_err(tmux_error)?;
            return self.tmux.kill(pane.pane).await.map_err(tmux_error);
        }
        connected(&self.hc)?
            .call::<Value>("terminal.kill", json!({"terminal": t}))
            .await
            .map_err(|e| hc_error(&e))?;
        Ok(())
    }

    /// `agent.start` when tmux is the only backend: a known agent, or the login shell for
    /// `shell`, in a new window of session `pocket` behind its current one. Templates are
    /// herdr-core's. The new pane is listed before the answer, so its chat can be read.
    async fn start_in_tmux(&mut self, params: &Value) -> Result<Value, RpcError> {
        let cwd = crate::fs::resolve(param_str(params, "cwd")?, &self.home)?;
        if !cwd.is_dir() {
            return Err(RpcError::new(INVALID_PARAMS, "cwd: not a folder")
                .with_data(json!({"kind": "not_found"})));
        }
        if !params["template"].is_null() {
            return Err(RpcError::new(INVALID_PARAMS, "templates need herdr-core"));
        }
        let kind = param_str(params, "kind")?;
        // No argv: tmux starts the machine's own shell.
        let argv = if kind == "shell" {
            Vec::new()
        } else {
            known_argv(kind).await?
        };
        let t = self.tmux.launch(&cwd, &argv).await.map_err(tmux_error)?;
        self.tmux_launched
            .insert(t.clone(), (None, kind == "shell"));
        self.refresh_tmux().await;
        Ok(json!({"terminal": t}))
    }

    /// The record of `t` as its backend lists it now (herdr-core's `terminal.list`, or
    /// tmux's panes), never the cached table; `None` when it is not listed.
    async fn live_terminal(&self, t: &str) -> Result<Option<Terminal>, RpcError> {
        let list = if t.starts_with(crate::ovchar::PREFIX) {
            let list = self
                .supervisor()
                .await?
                .list()
                .await
                .map_err(supervisor_error)?;
            crate::ovchar::terminals(&list, &Proc::system())
        } else if t.starts_with("tmux-") {
            self.tmux.list(&Proc::system()).await.map_err(tmux_error)?
        } else {
            connected(&self.hc)?
                .call::<hc::types::ListResult>("terminal.list", json!({}))
                .await
                .map_err(|e| hc_error(&e))?
                .terminals
        };
        Ok(list.into_iter().find(|x| x.address == t))
    }

    /// A write that names the run the phone saw (`run_id`) goes ahead only while that run
    /// is still the terminal's: its backend's list and `/proc` are read now, never the
    /// cached table. Without `run_id` nothing is read and nothing refused.
    async fn check_run(&self, t: &str, params: &Value) -> Result<(), RpcError> {
        let Some(want) = params.get("run_id").and_then(Value::as_str) else {
            return Ok(());
        };
        let now = self
            .live_terminal(t)
            .await?
            .and_then(|x| agents::run_id(&x, agent_from_terminal(&x)?.kind, &Proc::system()));
        if now.as_deref() != Some(want) {
            return Err(RpcError::new(AGENT_CHANGED, "a new agent started here"));
        }
        Ok(())
    }

    /// The check before anything the person types into an agent's own terminal: the
    /// screen and the agent's status are read now (never the cache), because what was on
    /// screen a moment ago is not what a key lands on. `Ok(false)` for a plain shell:
    /// nothing to guard. Refused, nothing sent, when
    /// - a prompt the cards can answer is showing: it is answered from its card;
    /// - the agent needs the person on a dialog the phone cannot read: keys need the hash
    ///   of the screen the person looked at, and a line cannot answer a dialog;
    /// - the agent's phase is not known (a tmux pane) and keys carry the hash of a screen
    ///   that is no longer the one showing.
    async fn guard(&self, t: &str, params: &Value, stage: Stage) -> Result<bool, RpcError> {
        let agent = self
            .live_terminal(t)
            .await?
            .as_ref()
            .and_then(agent_from_terminal)
            .ok_or_else(|| RpcError::new(NO_SUCH_TERMINAL, format!("no agent on {t}")))?;
        if agent.kind == AgentKind::Shell {
            return Ok(false);
        }
        let now = self.term_read(t, SCREEN_READ_LINES).await?;
        let showing = |message: &str| {
            RpcError::new(PROMPT_SHOWING, message).with_data(json!({"kind": "prompt_showing"}))
        };
        if parse_prompt(agent.kind, &now).is_some() {
            return Err(showing("Answer it from its card"));
        }
        let changed = |message: &str| {
            RpcError::new(SCREEN_CHANGED, message).with_data(json!({"kind": "screen_changed"}))
        };
        if agent.phase == Phase::NeedsYou {
            if stage != Stage::Keys {
                return Err(showing("Use the keys for this prompt"));
            }
            return match params["screen_hash"].as_str() {
                None => Err(changed("Look at the screen first")),
                Some(h) if h == screen_hash(&now) => Ok(true),
                Some(_) => Err(changed("The screen changed; look again")),
            };
        }
        // No status says whether it needs the person (a tmux pane): keys sent with the
        // screen the person looked at go only to that screen.
        if agent.phase == Phase::Unknown && stage == Stage::Keys {
            if let Some(h) = params["screen_hash"].as_str() {
                if h != screen_hash(&now) {
                    return Err(changed("The screen changed; look again"));
                }
            }
        }
        Ok(true)
    }

    /// Press the keys for one choice, but only on the prompt the person saw, only if it is
    /// still on screen, and only once: hc presses keys after a quiet moment, so the screen
    /// still shows the prompt for a while and a second answer would land on what comes next.
    async fn answer(&mut self, params: &Value) -> Result<Value, RpcError> {
        let t = param_str(params, "terminal")?;
        self.check_run(t, params).await?;
        let ask_id = param_str(params, "ask_id")?;
        // A multi-select question is answered with the set to end up ticked.
        let wanted: Option<Vec<String>> = match params.get("choice_ids") {
            None | Some(Value::Null) => None,
            Some(Value::Array(a)) => Some(
                a.iter()
                    .map(|v| v.as_str().map(str::to_string))
                    .collect::<Option<_>>()
                    .ok_or_else(|| RpcError::new(INVALID_PARAMS, "choice_ids: strings"))?,
            ),
            Some(_) => return Err(RpcError::new(INVALID_PARAMS, "choice_ids: a list")),
        };
        let choice_id = if wanted.is_some() {
            ""
        } else {
            param_str(params, "choice_id")?
        };
        let kind = self
            .table
            .agent(t)
            .ok_or_else(|| RpcError::new(NO_SUCH_TERMINAL, format!("no agent on {t}")))?
            .kind;
        let terminal = self.table.terminal(t).cloned();
        let since = terminal
            .as_ref()
            .map_or(0, |x| x.status_ms.unwrap_or(x.created_ms));
        if self
            .answered
            .get(&(t.to_string(), since))
            .is_some_and(|id| id == ask_id)
        {
            // After a send that errored nobody knows whether the key landed: say so, not "gone".
            if self
                .unsettled
                .contains(&(t.to_string(), ask_id.to_string()))
            {
                return Err(unsure("Couldn't tell if it was sent. Check the desk."));
            }
            return Err(RpcError::new(
                NO_PROMPT,
                "already answered; waiting for the agent",
            ));
        }
        // What is on screen now, not what the phone saw.
        let text = self.term_read(t, 0).await?;
        let prompt = match parse_prompt(kind, &text) {
            Some(p) if p.ask.id == ask_id => p,
            other => {
                // Remember what is really there and tell the phone, so the card is never left
                // showing a prompt that is gone or no question at all.
                let ask = other.as_ref().map(|p| {
                    let mut ask = p.ask.clone();
                    if let Some(term) = &terminal {
                        ask.kind = ask_kind(term, ask.kind);
                    }
                    ask
                });
                let none = ask.is_none();
                self.unsettled.retain(|(term, _)| term != t);
                self.asks.insert(t.to_string(), (since, ask));
                self.refresh().await;
                return Err(if none {
                    RpcError::new(NO_PROMPT, "the agent is not asking anything now")
                } else {
                    RpcError::new(PROMPT_CHANGED, "the prompt changed; look again")
                });
            }
        };
        let key = (t.to_string(), ask_id.to_string());
        let prompt = if self.unsettled.contains(&key) {
            // Arrows from the last try may still be queued in hc: work from where the cursor
            // comes to rest, not from this read.
            let settled = self.settle(kind, t, ask_id, prompt).await?;
            self.unsettled.remove(&key);
            settled
        } else {
            prompt
        };
        // A question only announced on screen (codex's strip): open its picker first.
        let prompt = if prompt.opener.is_some() {
            self.open_picker(kind, t, ask_id, prompt).await?
        } else {
            prompt
        };
        if let Some(want) = wanted {
            return self
                .answer_multi(kind, t, since, ask_id, &want, prompt)
                .await;
        }
        if prompt.multi.is_some() {
            return Err(RpcError::new(
                INVALID_PARAMS,
                "tick the boxes, then submit them together",
            ));
        }
        if let Some(why) = prompt
            .ask
            .choices
            .iter()
            .find(|c| c.id == choice_id)
            .and_then(|c| c.unavailable.as_ref())
        {
            return Err(RpcError::new(
                INVALID_PARAMS,
                format!("{why}: the phone cannot answer this one"),
            ));
        }
        let keys = prompt
            .keys_for
            .get(choice_id)
            .ok_or_else(|| RpcError::new(INVALID_PARAMS, format!("no choice {choice_id}")))?;
        let mut keys = keys.clone();
        // A prompt that Enter confirms where the cursor stands (the folder-trust screen): move
        // first, look again, and press Enter only if the cursor is on the row the person chose.
        // hc presses keys after a quiet moment, so the cursor may not be where it was read.
        if prompt.cursor_on.is_some() && keys.last().is_some_and(|k| k == "enter") {
            keys.pop();
            if !keys.is_empty() {
                self.term_keys(t, &keys).await?;
            }
            self.answered
                .insert((t.to_string(), since), ask_id.to_string());
            // Whatever stops here, nothing was confirmed: the person may try again.
            if let Err(e) = self.wait_for_cursor(kind, t, ask_id, choice_id).await {
                self.answered.remove(&(t.to_string(), since));
                if !keys.is_empty() {
                    self.unsettled.insert(key);
                }
                return Err(self.look_again(t, e).await);
            }
            keys = vec!["enter".to_string()];
        }
        // Marked answered before the send: if hc errors after queueing the key, a second press
        // could land on whatever comes next.
        self.answered
            .insert((t.to_string(), since), ask_id.to_string());
        if self.term_keys(t, &keys).await.is_err() {
            self.unsettled.insert(key);
            return Err(unsure("Couldn't tell if it was sent. Check the desk."));
        }
        if !prompt.ask.tabs.is_empty() || prompt.follows {
            self.follow_tab(kind, t, since, ask_id).await;
        }
        Ok(json!({}))
    }

    /// After a tab's answer the screen moves to the next tab while hc's status does not change,
    /// so nothing else would tell the phone: look until the screen shows another prompt (or
    /// none), remember it and push it. Bounded; if it is not seen the cache is dropped.
    async fn follow_tab(&mut self, kind: AgentKind, t: &str, since: u64, ask_id: &str) {
        for read in 0..CURSOR_READS {
            if read > 0 {
                tokio::time::sleep(CURSOR_WAIT).await;
            }
            let Ok(now) = self.read_prompt(kind, t).await else {
                break;
            };
            // Still this tab, or a frame half drawn: look again.
            let Some(next) = now.filter(|p| p.ask.id != ask_id) else {
                continue;
            };
            let mut ask = next.ask;
            if let Some(term) = self.table.terminal(t) {
                ask.kind = ask_kind(term, ask.kind);
            }
            self.asks.insert(t.to_string(), (since, Some(ask)));
            self.refresh().await;
            return;
        }
        // Not seen: hc's status does not change between tabs, so forget the cached prompt and
        // the next refresh reads the screen again.
        self.asks.remove(t);
    }

    /// Press the keys that open a question's picker and read until the picker of the same
    /// question shows. Bounded like the cursor wait; nothing more is pressed if it does not.
    async fn open_picker(
        &mut self,
        kind: AgentKind,
        t: &str,
        ask_id: &str,
        prompt: agents::ask::ParsedPrompt,
    ) -> Result<agents::ask::ParsedPrompt, RpcError> {
        let opener = prompt.opener.clone().unwrap_or_default();
        self.term_keys(t, &opener).await?;
        for read in 0..CURSOR_READS {
            if read > 0 {
                tokio::time::sleep(CURSOR_WAIT).await;
            }
            match self.read_prompt(kind, t).await? {
                Some(p) if p.ask.id == ask_id && p.opener.is_none() => return Ok(p),
                Some(p) if p.ask.id == ask_id => {}
                _ => {
                    // Another prompt is showing: the phone gets it, and this one is not answered.
                    self.show_screen(t).await;
                    return Err(unsure("Couldn't confirm; look again"));
                }
            }
        }
        // The key may still be queued: the next try settles first.
        self.unsettled.insert((t.to_string(), ask_id.to_string()));
        Err(self
            .look_again(t, unsure("Couldn't confirm; look again"))
            .await)
    }

    /// Answer a multi-select question: tick or untick only the rows whose box differs from the
    /// set asked for, then walk to Submit and press Enter. Every move and every Space is
    /// confirmed by reading the screen again (the cursor on the row meant, the box flipped), as
    /// `wait_for_cursor` does for one choice. Enter is pressed only when a read shows exactly
    /// the set asked for with the cursor on Submit; anything else is refused with nothing
    /// submitted, and keys sent but not seen to land make the next try settle first.
    async fn answer_multi(
        &mut self,
        kind: AgentKind,
        t: &str,
        since: u64,
        ask_id: &str,
        want: &[String],
        mut prompt: agents::ask::ParsedPrompt,
    ) -> Result<Value, RpcError> {
        let Some(first) = prompt.multi.clone() else {
            return Err(RpcError::new(INVALID_PARAMS, "not a multi-select question"));
        };
        let offered: Vec<usize> = prompt
            .ask
            .choices
            .iter()
            .filter_map(|c| c.id.parse().ok())
            .collect();
        let mut wanted = Vec::new();
        for id in want {
            let n: usize = id.parse().unwrap_or(0);
            if !offered.contains(&n) {
                return Err(RpcError::new(INVALID_PARAMS, format!("no choice {id}")));
            }
            wanted.push(n);
        }
        if first.rows.is_empty() {
            return Err(RpcError::new(INVALID_PARAMS, "no choices"));
        }
        let key = (t.to_string(), ask_id.to_string());
        self.answered
            .insert((t.to_string(), since), ask_id.to_string());
        let mut sent = false;
        // Each step: one row to fix, else Submit. Bounded: a toggle per row, a move for each.
        for _ in 0..first.rows.len() * 2 + 3 {
            let state = prompt.multi.clone().expect("every read here is multi");
            // A box the phone does not offer (the type-it-yourself row) must not be submitted
            // ticked, and the phone does not press it either.
            if state
                .rows
                .iter()
                .enumerate()
                .any(|(i, &on)| on && !offered.contains(&(i + 1)))
            {
                self.answered.remove(&(t.to_string(), since));
                if sent {
                    self.unsettled.insert(key);
                }
                return Err(RpcError::new(
                    INVALID_PARAMS,
                    "A box is ticked that the phone cannot untick: answer it at the desk",
                ));
            }
            let differs = offered
                .iter()
                .copied()
                .find(|&n| state.rows[n - 1] != wanted.contains(&n));
            // Where the cursor must be next: the row to toggle, else Submit (agy has no Submit
            // row: Enter submits from wherever the cursor is).
            let goal = differs.or_else(|| {
                if state.has_submit {
                    Some(state.submit_row())
                } else if !offered.contains(&state.cursor) {
                    // Enter on the Write-in row opens a text field: step off it first.
                    offered.last().copied()
                } else {
                    None
                }
            });
            let step: Result<agents::ask::ParsedPrompt, RpcError> = async {
                if let Some(goal) = goal.filter(|&g| g != state.cursor) {
                    let dir = if goal > state.cursor { "down" } else { "up" };
                    let keys = vec![dir.to_string(); goal.abs_diff(state.cursor)];
                    self.term_keys(t, &keys).await?;
                    sent = true;
                    prompt = self
                        .wait_until(kind, t, ask_id, |m| m.cursor == goal)
                        .await?;
                }
                if let Some(n) = differs {
                    let now = !state.rows[n - 1];
                    self.term_keys(t, &["space".to_string()]).await?;
                    sent = true;
                    return self
                        .wait_until(kind, t, ask_id, |m| m.cursor == n && m.rows[n - 1] == now)
                        .await;
                }
                Ok(prompt.clone())
            }
            .await;
            match step {
                Ok(p) => prompt = p,
                Err(e) => {
                    self.answered.remove(&(t.to_string(), since));
                    if sent {
                        self.unsettled.insert(key);
                    }
                    return Err(self.look_again(t, e).await);
                }
            }
            let m = prompt.multi.as_ref().expect("multi");
            let matches = offered
                .iter()
                .all(|&n| m.rows[n - 1] == wanted.contains(&n));
            if differs.is_none()
                && matches
                && if m.has_submit {
                    m.cursor == m.submit_row()
                } else {
                    offered.contains(&m.cursor)
                }
            {
                // The Enter may have been queued even if hc says it failed: never press it a
                // second time. The answer stays answered and a retry settles first.
                if self.term_keys(t, &["enter".to_string()]).await.is_err() {
                    self.unsettled.insert(key);
                    return Err(unsure("Couldn't tell if it was sent. Check the desk."));
                }
                // A tab's Next moves to the next tab while hc's status stays the same.
                if !prompt.ask.tabs.is_empty() {
                    self.follow_tab(kind, t, since, ask_id).await;
                }
                return Ok(json!({}));
            }
        }
        self.answered.remove(&(t.to_string(), since));
        self.unsettled.insert(key);
        Err(self
            .look_again(t, unsure("Couldn't confirm the boxes; look again"))
            .await)
    }

    /// Remember what the screen shows now and tell the phone, so a prompt that appeared while
    /// we waited (or no prompt) is never left unseen behind a stale card.
    async fn show_screen(&mut self, t: &str) {
        let Some(kind) = self.table.agent(t).map(|a| a.kind) else {
            return;
        };
        let Ok(parsed) = self.read_prompt(kind, t).await else {
            return;
        };
        let terminal = self.table.terminal(t).cloned();
        let since = terminal
            .as_ref()
            .map_or(0, |x| x.status_ms.unwrap_or(x.created_ms));
        let ask = parsed.map(|p| {
            let mut ask = p.ask;
            if let Some(term) = &terminal {
                ask.kind = ask_kind(term, ask.kind);
            }
            ask
        });
        self.unsettled.retain(|(term, _)| term != t);
        self.asks.insert(t.to_string(), (since, ask));
        self.refresh().await;
    }

    /// A walk that could not be confirmed leaves the prompt on screen with ticks nobody has
    /// seen: forget the cached prompt and push what is there now, so the card is not stale.
    async fn look_again(&mut self, t: &str, e: RpcError) -> RpcError {
        if e.code == UNCONFIRMED {
            self.asks.remove(t);
            self.refresh().await;
        } else if e.code == PROMPT_CHANGED {
            self.show_screen(t).await;
        }
        e
    }

    /// The prompt on `t`'s visible screen now, if one shows.
    async fn read_prompt(
        &self,
        kind: AgentKind,
        t: &str,
    ) -> Result<Option<agents::ask::ParsedPrompt>, RpcError> {
        let text = self.term_read(t, 0).await?;
        Ok(parse_prompt(kind, &text))
    }

    /// Read the screen until it shows the same multi-select prompt in a state `done` accepts.
    /// hc presses keys after a quiet moment, so the first reads can still show the old one.
    /// Bounded like `wait_for_cursor`; any other prompt, or none, ends it.
    async fn wait_until(
        &self,
        kind: AgentKind,
        t: &str,
        ask_id: &str,
        done: impl Fn(&agents::ask::MultiState) -> bool,
    ) -> Result<agents::ask::ParsedPrompt, RpcError> {
        for read in 0..CURSOR_READS {
            if read > 0 {
                tokio::time::sleep(CURSOR_WAIT).await;
            }
            match self.read_prompt(kind, t).await? {
                Some(p) if p.ask.id == ask_id && p.multi.as_ref().is_some_and(&done) => {
                    return Ok(p);
                }
                Some(p) if p.ask.id == ask_id => {}
                _ => {
                    return Err(RpcError::new(
                        PROMPT_CHANGED,
                        "the prompt changed; look again",
                    ))
                }
            }
        }
        Err(unsure("Couldn't confirm the boxes; look again"))
    }

    /// Read until two reads in a row show the cursor on the same row of the same prompt, from
    /// `first` (already read). Bounded like `wait_for_cursor`; otherwise the answer is refused.
    async fn settle(
        &self,
        kind: AgentKind,
        t: &str,
        ask_id: &str,
        first: agents::ask::ParsedPrompt,
    ) -> Result<agents::ask::ParsedPrompt, RpcError> {
        let mut last = first;
        for _ in 1..CURSOR_READS {
            tokio::time::sleep(CURSOR_WAIT).await;
            match self.read_prompt(kind, t).await? {
                Some(p) if p.ask.id == ask_id => {
                    if p.cursor_on == last.cursor_on && p.multi == last.multi {
                        return Ok(p);
                    }
                    last = p;
                }
                _ => break,
            }
        }
        Err(RpcError::new(
            PROMPT_CHANGED,
            "the prompt changed; look again",
        ))
    }

    /// After the arrow: read the screen until the cursor is on `choice_id` of the same prompt.
    /// hc presses keys after a quiet moment, so the first reads can still show the old cursor.
    /// Bounded: `CURSOR_READS` reads, `CURSOR_WAIT` apart. Any other outcome is an error.
    async fn wait_for_cursor(
        &self,
        kind: AgentKind,
        t: &str,
        ask_id: &str,
        choice_id: &str,
    ) -> Result<(), RpcError> {
        for read in 0..CURSOR_READS {
            if read > 0 {
                tokio::time::sleep(CURSOR_WAIT).await;
            }
            match self.read_prompt(kind, t).await? {
                Some(p) if p.ask.id == ask_id && p.cursor_on.as_deref() == Some(choice_id) => {
                    return Ok(());
                }
                // The same prompt, the cursor not there yet: look again.
                Some(p) if p.ask.id == ask_id => {}
                _ => {
                    return Err(RpcError::new(
                        PROMPT_CHANGED,
                        "the prompt changed; look again",
                    ))
                }
            }
        }
        Err(unsure("Couldn't confirm; look again"))
    }

    async fn hello(&mut self, params: &Value) -> Result<Value, RpcError> {
        let app = param_str(params, "app_version")?;
        if app != VERSION {
            return Err(RpcError::new(
                VERSION_MISMATCH,
                format!("app {app} and pocketd {VERSION} must be the same version"),
            )
            .with_data(json!({"pocketd_version": VERSION})));
        }
        if self.backend.hc() && self.hc.is_none() {
            match self.connect_hc().await {
                Ok(()) => self.down.retain(|d| *d != "hc"),
                // With tmux too, the link works without herdr-core: its agents are missing.
                Err(e) if self.backend.tmux() => {
                    eprintln!("pocketd: herdr-core: {}", e.message);
                    if !self.down.contains(&"hc") {
                        self.down.push("hc");
                    }
                }
                Err(e) => return Err(e),
            }
        }
        self.ready = true;
        if self.backend.tmux() {
            self.refresh_tmux().await;
        }
        if self.backend.ovchar() {
            self.refresh_ovchar().await;
        }
        let hc_version = match self.hc.as_ref() {
            Some(hc) => {
                let core: Value = hc
                    .call("hello", json!({"generation": 1}))
                    .await
                    .map_err(|e| hc_error(&e))?;
                core["version"].clone()
            }
            None => Value::Null,
        };
        // Where `agent.start` goes: tmux when it is the only backend, else herdr-core
        // while it is connected.
        let launch = match self.backend {
            Backend::Tmux => Some("tmux"),
            // Only while the supervisor runs: it is started from the phone, never here.
            Backend::Ovchar => (!self.down.contains(&"ovchar")).then_some("ovchar"),
            _ => self.hc.as_ref().map(|_| "hc"),
        };
        Ok(json!({
            "pocketd_version": VERSION,
            "hc_version": hc_version,
            "machine": machine_name(),
            "user": std::env::var("USER").unwrap_or_else(|_| "unknown".into()),
            "backend": self.backend.as_str(),
            "launch": launch,
            "down": self.down,
            // Ovchar is new: the app marks it experimental.
            "experimental": self.backend.ovchar(),
        }))
    }

    /// Connect to herdr-core, take its terminals into the table and follow its events.
    async fn connect_hc(&mut self) -> Result<(), RpcError> {
        let hc = Hc::connect(&self.socket).await.map_err(|e| hc_error(&e))?;
        let (terminals, events) = Hc::subscribe(&self.socket, json!({}))
            .await
            .map_err(|e| hc_error(&e))?;
        self.hc = Some(hc);
        self.hc_terms = hc_only(terminals);
        self.publish().await;
        forward_events(events, self.input.clone());
        // Sessions the phone started that the desk app does not show yet.
        tokio::spawn(crate::layout::sync(
            self.socket.clone(),
            self.home.clone(),
            Vec::new(),
        ));
        Ok(())
    }

    /// Re-read hc's terminals after it reports a change, tell the phone what differs and
    /// look at the open chats.
    async fn refresh(&mut self) {
        if let Some(hc) = self.hc.as_ref() {
            match hc
                .call::<hc::types::ListResult>("terminal.list", json!({}))
                .await
            {
                Ok(list) => self.hc_terms = hc_only(list.terminals),
                Err(e) => {
                    eprintln!("pocketd: terminal.list failed: {e}");
                    // herdr-core alone: nothing changes, as before.
                    if !self.backend.tmux() {
                        self.poll_chats().await;
                        return;
                    }
                    stale(
                        &mut self.hc_terms,
                        "herdr-core isn't answering: this is the last state seen",
                    );
                }
            }
        }
        self.publish().await;
    }

    /// Re-read tmux's panes. A tmux that fails keeps its last panes, stale; no server is
    /// no panes.
    async fn refresh_tmux(&mut self) {
        match self.tmux.list(&Proc::system()).await {
            Ok(mut list) => {
                self.mark_launched(&mut list);
                self.tmux_terms = self.blocked(list).await;
            }
            Err(e) => {
                eprintln!("pocketd: tmux list-panes failed: {e:?}");
                stale(
                    &mut self.tmux_terms,
                    "tmux isn't answering: this is the last state seen",
                );
            }
        }
        self.publish().await;
    }

    /// Gives the panes the phone started the labels of a herdr-core launch. A pane is the
    /// one started while its identity holds: one that is gone, or a new pane at the same
    /// address, is forgotten.
    fn mark_launched(&mut self, list: &mut [Terminal]) {
        let identity = |t: &Terminal| {
            format!(
                "{}/{}",
                t.labels.get("tmux-server").map_or("", String::as_str),
                t.labels.get("tmux-pane-pid").map_or("", String::as_str)
            )
        };
        self.tmux_launched.retain(|address, (id, _)| {
            list.iter()
                .any(|t| t.address == *address && id.as_ref().is_none_or(|id| *id == identity(t)))
        });
        for t in list.iter_mut() {
            let Some((id, shell)) = self.tmux_launched.get_mut(&t.address) else {
                continue;
            };
            id.get_or_insert_with(|| identity(t));
            t.labels.insert(agents::STARTED_LABEL.into(), "1".into());
            if *shell {
                t.labels.insert("pocket-kind".into(), "shell".into());
            }
        }
    }

    /// tmux has no status hook: the screen of each agent that has a prompt parser says
    /// when it is blocked, or working (its status line shows, as the live part reads it).
    /// Its record then gets the status herdr-core would give it (`blocked` or `working`,
    /// its app), dated when that state (for a prompt, the same ask id) was first seen. A
    /// screen that shows neither gives no status: the phone is not told it is idle.
    async fn blocked(&mut self, mut list: Vec<Terminal>) -> Vec<Terminal> {
        let mut seen = HashMap::new();
        for t in list.iter_mut() {
            let Some(kind) = agent_from_terminal(t).map(|a| a.kind) else {
                continue;
            };
            let Some(app) = prompt_app(kind) else {
                continue;
            };
            let read = match PaneId::of(t) {
                Some(pane) => self.tmux.read(&pane, 0, false).await.map_err(tmux_error),
                None if t.address.starts_with(crate::ovchar::PREFIX) => {
                    self.term_read(&t.address, 0).await
                }
                None => continue,
            };
            let text = match read {
                Ok(text) => text,
                Err(e) => {
                    eprintln!("pocketd: reading {} failed: {}", t.address, e.message);
                    continue;
                }
            };
            let (state, key) = match parse_prompt(kind, &text) {
                Some(prompt) => ("blocked", format!("ask:{}", prompt.ask.id)),
                None if agents::live::shows_working(kind, &text) => {
                    ("working", "working".to_string())
                }
                None => continue,
            };
            let since = match self.tmux_blocked.get(&t.address) {
                Some((k, ms)) if *k == key => *ms,
                _ => std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .map_or(0, |d| d.as_millis() as u64),
            };
            seen.insert(t.address.clone(), (key, since));
            t.status = Some(hc::types::Status {
                state: state.into(),
                kind: None,
                msg: None,
                title: None,
                progress: None,
                app: Some(app.into()),
            });
            t.status_ms = Some(since);
        }
        self.tmux_blocked = seen;
        list
    }

    /// herdr-core hung up (`both` only): its agents stay, stale, and tmux's go on.
    async fn hc_closed(&mut self) {
        self.hc = None;
        if !self.down.contains(&"hc") {
            self.down.push("hc");
        }
        stale(
            &mut self.hc_terms,
            "herdr-core stopped: reconnect to see its agents",
        );
        self.publish().await;
    }

    /// tmux and the supervisor are asked on a timer only while their sessions are on the
    /// phone's screen.
    fn polled_watched(&self) -> bool {
        (self.backend.tmux() || self.backend.ovchar())
            && (self.agents_subscribed || !self.subs.is_empty())
    }

    async fn refresh_polled(&mut self) {
        if self.backend.tmux() {
            self.refresh_tmux().await;
        }
        if self.backend.ovchar() {
            self.refresh_ovchar().await;
        }
    }

    /// Connects to the supervisor; it is never started here.
    async fn supervisor(&self) -> Result<SupervisorClient, RpcError> {
        let dir = self.supervisor_dir.as_ref().map_err(|e| {
            RpcError::new(SUPERVISOR_ERROR, e.clone()).with_data(json!({"kind": "failed"}))
        })?;
        SupervisorClient::connect(dir)
            .await
            .map_err(supervisor_error)
    }

    /// Re-read the supervisor's sessions. One that is not running has none, and is `down`;
    /// one that fails keeps its last sessions, stale.
    async fn refresh_ovchar(&mut self) {
        let listed = match self.supervisor().await {
            Ok(mut c) => c.list().await.map_err(supervisor_error),
            Err(e) => Err(e),
        };
        match listed {
            Ok(list) => {
                self.down.retain(|d| *d != "ovchar");
                // Status read from each agent's screen, as for a tmux pane.
                let list = crate::ovchar::terminals(&list, &Proc::system());
                self.sa_terms = self.blocked(list).await;
            }
            Err(e) if e.data.as_ref().is_some_and(|d| d["kind"] == "not_running") => {
                if !self.down.contains(&"ovchar") {
                    self.down.push("ovchar");
                }
                self.sa_terms.clear();
            }
            Err(e) => {
                eprintln!("pocketd: supervisor list failed: {}", e.message);
                stale(
                    &mut self.sa_terms,
                    "the supervisor isn't answering: this is the last state seen",
                );
            }
        }
        self.publish().await;
    }

    /// `supervisor.start`: runs `pocketd supervisor --detach` (this same binary, by argv),
    /// which answers once the new supervisor says hello; one already running is left alone.
    async fn start_supervisor(&mut self) -> Result<Value, RpcError> {
        if let Ok(c) = self.supervisor().await {
            return Ok(json!({"started": false, "generation": c.generation}));
        }
        let failed =
            |m: String| RpcError::new(SUPERVISOR_ERROR, m).with_data(json!({"kind": "failed"}));
        let dir = self.supervisor_dir.clone().map_err(failed)?;
        let exe = std::env::current_exe().map_err(|e| failed(format!("own path: {e}")))?;
        let out = tokio::process::Command::new(exe)
            .arg("supervisor")
            .arg("--runtime-dir")
            .arg(&dir)
            .arg("--detach")
            .stdin(std::process::Stdio::null())
            .output()
            .await
            .map_err(|e| failed(format!("start: {e}")))?;
        if !out.status.success() {
            let why = String::from_utf8_lossy(&out.stderr).trim().to_string();
            return Err(failed(if why.is_empty() {
                "the supervisor did not start".into()
            } else {
                why
            }));
        }
        let c = self.supervisor().await?;
        self.refresh_ovchar().await;
        Ok(json!({"started": true, "generation": c.generation}))
    }

    /// `agent.start` with `--backend ovchar`: a known agent, or the login shell for
    /// `shell`, launched by the supervisor. Templates are herdr-core's. The new session is
    /// listed before the answer, so its chat can be read.
    async fn start_ovchar(&mut self, params: &Value) -> Result<Value, RpcError> {
        let cwd = crate::fs::resolve(param_str(params, "cwd")?, &self.home)?;
        if !cwd.is_dir() {
            return Err(RpcError::new(INVALID_PARAMS, "cwd: not a folder")
                .with_data(json!({"kind": "not_found"})));
        }
        if !params["template"].is_null() {
            return Err(RpcError::new(INVALID_PARAMS, "templates need herdr-core"));
        }
        let kind = param_str(params, "kind")?;
        let (argv, label) = if kind == "shell" {
            let shell = std::env::var("SHELL")
                .ok()
                .filter(|s| s.starts_with('/'))
                .unwrap_or_else(|| "/bin/sh".into());
            (vec![shell, "-l".into()], crate::ovchar::SHELL_LABEL)
        } else {
            (known_argv(kind).await?, kind)
        };
        let cwd = cwd.to_string_lossy().into_owned();
        let r = self
            .supervisor()
            .await?
            .launch(&argv, &cwd, label, params["request_id"].as_str())
            .await
            .map_err(supervisor_error)?;
        let id = r["id"]
            .as_str()
            .ok_or_else(|| RpcError::new(SUPERVISOR_ERROR, "the supervisor gave no id"))?;
        self.refresh_ovchar().await;
        Ok(json!({"terminal": format!("{}{id}", crate::ovchar::PREFIX)}))
    }

    /// The supervisor's id of `t`, while it runs now in the supervisor's current
    /// generation: nothing is typed into or stopped on a session that is not its own.
    async fn own_session(&self, t: &str) -> Result<(SupervisorClient, String), RpcError> {
        let id = crate::ovchar::session_id(t)
            .ok_or_else(|| RpcError::new(NO_SUCH_TERMINAL, format!("no session {t}")))?
            .to_string();
        let mut c = self.supervisor().await?;
        if crate::ovchar::generation_of(&id) != Some(c.generation) {
            return Err(RpcError::new(SUPERVISOR_ERROR, crate::ovchar::LOST)
                .with_data(json!({"kind": "lost"})));
        }
        let list = c.list().await.map_err(supervisor_error)?;
        let running = list["sessions"]
            .as_array()
            .into_iter()
            .flatten()
            .any(|s| s["id"] == id.as_str() && s["state"] == "running");
        if !running {
            return Err(RpcError::new(NO_SUCH_TERMINAL, format!("{t} has ended")));
        }
        Ok((c, id))
    }

    /// Both sources' last records as one list: herdr-core's first, then each tmux pane
    /// whose agent herdr-core does not already show (the same foreground process). Tells
    /// the phone what differs and looks at the open chats.
    async fn publish(&mut self) {
        let hc_pids: HashSet<i32> = self
            .hc_terms
            .iter()
            .filter_map(|t| Some(t.foreground.as_ref()?.pid))
            .collect();
        let mut terminals = self.hc_terms.clone();
        terminals.extend(
            self.tmux_terms
                .iter()
                .filter(|t| {
                    !t.foreground
                        .as_ref()
                        .is_some_and(|f| hc_pids.contains(&f.pid))
                })
                .cloned(),
        );
        terminals.extend(self.sa_terms.iter().cloned());
        let asks = self.read_asks(&terminals).await;
        let mut changes = self.table.replace(terminals, &asks);
        let active = self.log_times();
        for a in self.table.set_active(&active) {
            changes.upsert.retain(|u| u.terminal != a.terminal);
            changes.upsert.push(a);
        }
        let table = &self.table;
        self.answered.retain(|(t, since), _| {
            table
                .terminal(t)
                .is_some_and(|x| x.status_ms.unwrap_or(x.created_ms) == *since)
        });
        // Arrows pending for a prompt that is gone are forgotten with it.
        self.unsettled
            .retain(|(t, id)| asks.get(t).is_some_and(|a| a.id == *id));

        // `down` rides along, and alone sends one: a source that stops or starts answering
        // changes what the phone says even with no agent to add or remove.
        if self.agents_subscribed && (!changes.is_empty() || self.down != self.down_sent) {
            self.down_sent = self.down.clone();
            self.out.notify(
                "agents.changed",
                json!({"upsert": changes.upsert, "removed": changes.removed,
                       "down": self.down}),
            );
        }
        self.poll_chats().await;
    }

    /// When each agent's log was last written, for the logs pocketd knows without a
    /// search: a Claude agent's from its session file, others' once their chat was open.
    // shortcut: Codex and agy agents get a time only after their chat was opened once;
    // find their logs here too if a card without one misleads.
    fn log_times(&self) -> HashMap<String, u64> {
        let mut out = HashMap::new();
        for a in self.table.agents() {
            let path = match a.kind {
                AgentKind::Claude => self
                    .table
                    .terminal(&a.terminal)
                    .and_then(|t| t.foreground.as_ref())
                    .and_then(|f| session_log_path(&self.home, f.pid, &f.cwd)),
                _ => None,
            }
            .or_else(|| self.logs.get(&a.terminal).cloned());
            let ms = path
                .and_then(|p| std::fs::metadata(p).ok())
                .and_then(|m| m.modified().ok())
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                // To the minute (the card shows no finer): a busy log changes it once a
                // minute, not on every hc event.
                .map(|d| d.as_millis() as u64 / 60_000 * 60_000);
            if let Some(ms) = ms {
                out.insert(a.terminal, ms);
            }
        }
        out
    }

    /// A blocked agent shows no prompt yet and is still being looked at.
    fn ask_pending(&self) -> bool {
        self.asks.iter().any(|(t, (since, ask))| {
            ask.is_none()
                && self
                    .ask_looks
                    .get(t)
                    .is_some_and(|(s, n)| s == since && *n < ASK_LOOKS)
        })
    }

    /// The prompt each blocked agent is showing. A screen is read when the agent first blocks
    /// and again whenever its status changes while it stays blocked, never on every event.
    /// A read that finds no prompt is repeated on the poll tick ([`ASK_LOOKS`] at most): the
    /// agent can block before its dialog is drawn (seen with a two-question form).
    async fn read_asks(&mut self, terminals: &[Terminal]) -> HashMap<String, Ask> {
        let mut cache = HashMap::new();
        let mut asks = HashMap::new();
        for t in terminals {
            if t.labels.contains_key(crate::state::STALE) {
                continue;
            }
            let Some(agent) = agent_from_terminal(t) else {
                continue;
            };
            if agent.phase != Phase::NeedsYou {
                continue;
            }
            let since = t.status_ms.unwrap_or(t.created_ms);
            let looks = match self.ask_looks.get(&t.address) {
                Some((s, n)) if *s == since => *n,
                _ => 0,
            };
            let ask = match self.asks.get(&t.address) {
                Some((seen, ask)) if *seen == since && (ask.is_some() || looks >= ASK_LOOKS) => {
                    ask.clone()
                }
                _ => {
                    self.ask_looks.insert(t.address.clone(), (since, looks + 1));
                    let screen = match PaneId::of(t) {
                        Some(pane) => self.tmux.read(&pane, 0, false).await.map_err(tmux_error),
                        None => self.term_read(&t.address, 0).await,
                    };
                    match screen {
                        Ok(text) => parse_prompt(agent.kind, &text).map(|p| {
                            let mut ask = p.ask;
                            ask.kind = ask_kind(t, ask.kind);
                            ask
                        }),
                        Err(e) => {
                            eprintln!("pocketd: reading {} failed: {}", t.address, e.message);
                            None
                        }
                    }
                }
            };
            cache.insert(t.address.clone(), (since, ask.clone()));
            if let Some(ask) = ask {
                asks.insert(t.address.clone(), ask);
            }
        }
        self.asks = cache;
        let asks_now = &self.asks;
        self.ask_looks.retain(|t, _| asks_now.contains_key(t));
        asks
    }

    async fn poll_chats(&mut self) {
        self.poll_live().await;
        self.forget_ended_logs();
        self.find_waiting_logs();
        self.follow_sessions();
        for (id, sub) in self.subs.iter_mut() {
            let Some(source) = sub.source.as_mut() else {
                continue;
            };
            match source.poll() {
                Ok((events, cursor)) if !events.is_empty() => {
                    self.out.notify(
                        "chat.events",
                        json!({"sub": id, "events": events, "cursor": cursor, "model": source.model()}),
                    );
                }
                Ok(_) => {}
                Err(e) => eprintln!("pocketd: reading the log of {} failed: {e}", sub.terminal),
            }
        }
    }

    /// Look for the log of every open chat that has none yet. Only unresolved chats cost a
    /// directory read, and only while they are open.
    fn find_waiting_logs(&mut self) {
        let waiting: Vec<(String, String)> = self
            .subs
            .iter()
            .filter(|(_, s)| s.source.is_none())
            .map(|(id, s)| (id.clone(), s.terminal.clone()))
            .collect();
        for (id, terminal) in waiting {
            // Not found yet, or the agent is gone: still waiting.
            if let Ok(source) = self.open_source(&terminal, None, None, true) {
                if let Some(sub) = self.subs.get_mut(&id) {
                    sub.source = Some(source);
                }
            }
        }
    }

    /// Move every open Claude chat whose terminal now runs another session (`/clear`, or a
    /// new `claude` in the same terminal) to that session's log, starting from its last
    /// page. The phone sees a `chat.events` whose cursor names the new file.
    fn follow_sessions(&mut self) {
        let mut moved: Vec<String> = Vec::new();
        self.polls += 1;
        let look = self.polls.is_multiple_of(SESSION_LOOK);
        let terminals: HashSet<String> = self.subs.values().map(|s| s.terminal.clone()).collect();
        for terminal in terminals {
            let Some(agent) = self.table.agent(&terminal) else {
                continue;
            };
            let Some(t) = self.table.terminal(&terminal) else {
                continue;
            };
            let now = match agent.kind {
                AgentKind::Claude => t
                    .foreground
                    .as_ref()
                    .and_then(|fg| session_log(&self.home, fg.pid, &fg.cwd)),
                // No pid ties a session to its terminal: a session begun later in the
                // folder is this agent's `/new` only when no other agent of its kind is there.
                AgentKind::Codex | AgentKind::Opencode if look => {
                    let cwd = work_dir(t);
                    let alone = !self.table.agents().iter().any(|o| {
                        o.terminal != terminal
                            && o.kind == agent.kind
                            && self
                                .table
                                .terminal(&o.terminal)
                                .is_some_and(|x| work_dir(x) == cwd)
                    });
                    let current = self.logs.get(&terminal);
                    let taken: HashSet<PathBuf> = self
                        .logs
                        .iter()
                        .filter(|(k, _)| **k != terminal)
                        .map(|(_, v)| v.clone())
                        .collect();
                    match current {
                        Some(cur) if alone && agent.kind == AgentKind::Codex => {
                            agents::codex::newest_rollout(&self.home, cwd, cur, &taken)
                        }
                        Some(cur) if alone => {
                            agents::opencode::newest_session(&self.home, cwd, cur, &taken)
                        }
                        _ => None,
                    }
                }
                _ => None,
            };
            let Some(now) = now else {
                continue;
            };
            if self.logs.get(&terminal) != Some(&now) {
                self.remember_log(&terminal, now);
                moved.push(terminal);
            }
        }
        if moved.is_empty() {
            return;
        }
        let ids: Vec<String> = self
            .subs
            .iter()
            .filter(|(_, s)| moved.contains(&s.terminal))
            .map(|(id, _)| id.clone())
            .collect();
        for id in ids {
            let (terminal, subagent) = {
                let s = &self.subs[&id];
                (s.terminal.clone(), s.subagent.clone())
            };
            // A subagent thread not found in the new session stays on the one it showed.
            let Ok(mut source) = self.open_source(&terminal, subagent.as_deref(), None, true)
            else {
                continue;
            };
            match source.window(DEFAULT_WINDOW) {
                Ok(page) => {
                    self.out.notify(
                        "chat.events",
                        json!({"sub": id, "events": page.events, "cursor": page.cursor, "model": source.model()}),
                    );
                    if let Some(sub) = self.subs.get_mut(&id) {
                        sub.source = Some(source);
                    }
                }
                Err(e) => eprintln!("pocketd: reading the new log of {terminal} failed: {e}"),
            }
        }
    }

    /// While an open chat's agent works, what its screen shows that the log does not
    /// have yet; `null` once it stops. Read on the chat timer, sent only on change.
    /// The live part of each open chat whose agent is working. The read asks for history
    /// (to reach back to the prompt), which herdr-core holds for ~2.5 s after new output, and
    /// a working agent always has new output: it runs on its own connection, off this loop,
    /// and comes back as `Input::Live`.
    async fn poll_live(&mut self) {
        let ids: Vec<String> = self.subs.keys().cloned().collect();
        for id in ids {
            let (terminal, reading) = {
                let sub = &self.subs[&id];
                // The screen is the agent's own, not a subagent thread's.
                if sub.subagent.is_some() {
                    continue;
                }
                (sub.terminal.clone(), sub.live_reading)
            };
            // The supervisor is local and quick: read here, not off the session loop.
            if terminal.starts_with(crate::ovchar::PREFIX) {
                let kind = match self.table.agent(&terminal) {
                    Some(a) if live_phase(a) && agents::live::has_live(a.kind) => Some(a.kind),
                    _ => None,
                };
                let text = match kind {
                    Some(kind) => self
                        .term_read(&terminal, 0)
                        .await
                        .ok()
                        .and_then(|t| agents::live::live_text(kind, &t)),
                    None => None,
                };
                self.live_read(&id, text);
                continue;
            }
            match self.table.agent(&terminal) {
                Some(a) if live_phase(a) && agents::live::has_live(a.kind) => {
                    if reading {
                        continue;
                    }
                    if let Some(sub) = self.subs.get_mut(&id) {
                        sub.live_reading = true;
                    }
                    let (kind, socket, input) = (a.kind, self.socket.clone(), self.input.clone());
                    // A tmux pane is read through tmux, checked against its record.
                    let pane = self
                        .table
                        .terminal(&terminal)
                        .and_then(PaneId::of)
                        .map(|p| (self.tmux.clone(), p));
                    tokio::spawn(async move {
                        let text = match pane {
                            Some((tmux, pane)) => {
                                match tmux.read(&pane, LIVE_READ_LINES, false).await {
                                    Ok(text) => agents::live::live_text(kind, &text),
                                    Err(e) => {
                                        eprintln!(
                                            "pocketd: reading the screen of {terminal} failed: {e:?}"
                                        );
                                        None
                                    }
                                }
                            }
                            None => match Hc::connect(&socket).await {
                                Ok(hc) => match hc
                                    .call::<hc::types::ReadResult>(
                                        "terminal.read",
                                        json!({"terminal": terminal, "lines": LIVE_READ_LINES}),
                                    )
                                    .await
                                {
                                    Ok(r) => agents::live::live_text(kind, &r.text),
                                    Err(e) => {
                                        // Old text would stay up as if it were current.
                                        eprintln!(
                                            "pocketd: reading the screen of {terminal} failed: {e}"
                                        );
                                        None
                                    }
                                },
                                Err(_) => None,
                            },
                        };
                        let _ = input.send(Input::Live { sub: id, text });
                    });
                }
                _ => self.live_read(&id, None),
            }
        }
    }

    /// A live part read (or `None`: the agent is not working): sent when it changed.
    fn live_read(&mut self, id: &str, text: Option<String>) {
        let working = self
            .subs
            .get(id)
            .is_some_and(|s| self.table.agent(&s.terminal).is_some_and(live_phase));
        let Some(sub) = self.subs.get_mut(id) else {
            return;
        };
        sub.live_reading = false;
        // A read that comes back after the turn ended is old.
        let text = if working { text } else { None };
        if text != sub.live {
            sub.live = text.clone();
            self.out
                .notify("chat.live", json!({"sub": id, "text": text}));
        }
    }

    fn remember_log(&mut self, terminal: &str, log: PathBuf) {
        let pid = self
            .table
            .terminal(terminal)
            .and_then(|t| Some(t.foreground.as_ref()?.pid));
        match pid {
            Some(pid) => self.log_pids.insert(terminal.to_string(), pid),
            None => self.log_pids.remove(terminal),
        };
        self.logs.insert(terminal.to_string(), log);
    }

    /// Forget the log of every terminal whose agent is not the one it was matched for (it
    /// quit, or another started there): its open chats empty and wait for the new log.
    fn forget_ended_logs(&mut self) {
        let ended: Vec<String> = self
            .log_pids
            .iter()
            .filter(|(t, pid)| {
                self.table
                    .terminal(t)
                    .and_then(|x| x.foreground.as_ref())
                    .is_some_and(|f| f.pid != **pid)
            })
            .map(|(t, _)| t.clone())
            .collect();
        for terminal in ended {
            self.logs.remove(&terminal);
            self.log_pids.remove(&terminal);
            for (id, sub) in self.subs.iter_mut() {
                if sub.terminal == terminal && sub.subagent.is_none() && sub.source.is_some() {
                    sub.source = None;
                    sub.live = None;
                    // Another file than the one shown: the phone starts an empty conversation.
                    self.out.notify(
                        "chat.events",
                        json!({"sub": id, "events": [], "cursor": {"file": "", "offset": 0}}),
                    );
                }
            }
        }
    }

    /// The chat source for a terminal: find its log (once, then remembered) and its mapper.
    fn open_source(
        &mut self,
        terminal: &str,
        subagent: Option<&str>,
        cursor: Option<&Cursor>,
        strict: bool,
    ) -> Result<ChatSource, RpcError> {
        self.forget_ended_logs();
        let agent = self
            .table
            .agent(terminal)
            .ok_or_else(|| RpcError::new(NO_SUCH_TERMINAL, format!("no agent on {terminal}")))?;
        let (locator, mapper): (&dyn Locator, Box<dyn Mapper>) = match agent.kind {
            AgentKind::Claude if subagent.is_some() => {
                (&ClaudeLocator, Box::new(ClaudeMapper::for_subagent()))
            }
            AgentKind::Claude => (&ClaudeLocator, Box::new(ClaudeMapper::new())),
            AgentKind::Codex => (&CodexLocator, Box::new(CodexMapper::new())),
            AgentKind::Agy => (&AgyLocator, Box::new(AgyMapper::new())),
            AgentKind::Opencode => (&OpencodeLocator, Box::new(OpencodeMapper::new())),
            _ => return Err(RpcError::new(NO_CHAT, "this agent has no native chat yet")),
        };
        if subagent.is_some() && agent.kind != AgentKind::Claude {
            return Err(RpcError::new(NO_CHAT, "this agent has no subagent threads"));
        }
        let path = match self.logs.get(terminal) {
            Some(p) => p.clone(),
            None => {
                let t = self
                    .table
                    .terminal(terminal)
                    .expect("an agent has a terminal");
                let kind = agent.kind;
                let mut taken: HashSet<PathBuf> = self.logs.values().cloned().collect();
                // The agents of this kind in this folder that have no log yet, in the order
                // their programs started (a terminal can be made long before its agent):
                // each earlier one keeps the first log that began after it.
                let proc = Proc::system();
                let anchored = |x: &hc::types::Terminal| {
                    let mut x = x.clone();
                    if let Some(ms) = x.foreground.as_ref().and_then(|f| proc.started_ms(f.pid)) {
                        x.created_ms = ms;
                    }
                    x
                };
                let me = anchored(t);
                let mut before: Vec<hc::types::Terminal> = Vec::new();
                let mut shared = false;
                for other in self.table.agents() {
                    if other.terminal == terminal || other.kind != kind {
                        continue;
                    }
                    let Some(o) = self.table.terminal(&other.terminal) else {
                        continue;
                    };
                    if work_dir(o) != work_dir(t) {
                        continue;
                    }
                    shared = true;
                    if !self.logs.contains_key(&other.terminal) {
                        let o = anchored(o);
                        if o.created_ms <= me.created_ms {
                            before.push(o);
                        }
                    }
                }
                before.sort_by_key(|o| o.created_ms);
                for o in &before {
                    if let Some(p) = locator.locate_started(o, &taken, &self.home) {
                        taken.insert(p);
                    }
                }
                // /proc is there but this agent's start time cannot be read: the terminal's
                // creation is no anchor (an earlier agent in it began its log after that).
                // Only a log that names this process binds it; otherwise the chat waits.
                let unanchored = proc.available()
                    && t.foreground
                        .as_ref()
                        .is_some_and(|f| proc.started_ms(f.pid).is_none())
                    && !agents::resumed(t);
                let own = if unanchored {
                    match (kind, t.foreground.as_ref()) {
                        (AgentKind::Claude, Some(fg)) => {
                            session_log(&self.home, fg.pid, &fg.cwd).filter(|p| !taken.contains(p))
                        }
                        _ => None,
                    }
                } else {
                    locator.locate_started(&me, &taken, &self.home)
                };
                // A guess only for an agent alone in its folder: with a neighbour, a guess
                // may be the neighbour's conversation.
                // Nor, unless it resumes one, a log last written before this agent started:
                // the last agent's in its terminal, or an older one's in its folder.
                let guess = if own.is_none() && !strict && !shared && !unanchored {
                    locator
                        .locate(&me, &taken, &self.home)
                        .filter(|p| agents::resumed(t) || written_since(p, me.created_ms))
                } else {
                    None
                };
                let found = own.or(guess).ok_or_else(|| {
                    RpcError::new(NO_LOG, "no session log found for this agent yet")
                })?;
                self.remember_log(terminal, found.clone());
                found
            }
        };
        let path = match subagent {
            Some(id) => subagent_log(&path, id)
                .ok_or_else(|| RpcError::new(NO_LOG, "no log found for this subagent yet"))?,
            None => path,
        };
        match cursor {
            Some(c) => ChatSource::resume(path, mapper, c).map_err(unreadable),
            None => Ok(ChatSource::new(path, mapper)),
        }
    }

    fn chat_subscribe(&mut self, params: &Value) -> Result<Value, RpcError> {
        let terminal = param_str(params, "terminal")?.to_string();
        let cursor: Option<Cursor> = match params.get("cursor") {
            None | Some(Value::Null) => None,
            Some(c) => Some(
                serde_json::from_value(c.clone())
                    .map_err(|e| RpcError::new(INVALID_PARAMS, format!("cursor: {e}")))?,
            ),
        };
        let window = params["window"]
            .as_u64()
            .map_or(DEFAULT_WINDOW, |n| n as usize);
        let subagent = opt_subagent(params)?;
        // An agent's own chat with no log yet is not an error: the chat is empty and waits.
        // A subagent thread without a log is, as there is nothing to wait for.
        let mut source =
            match self.open_source(&terminal, subagent.as_deref(), cursor.as_ref(), false) {
                Ok(source) => Some(source),
                Err(e) if e.code == NO_LOG && subagent.is_none() => None,
                Err(e) => return Err(e),
            };
        let (events, cursor, start, has_older) = match (source.as_mut(), cursor) {
            (None, _) => {
                let none = Cursor {
                    file: String::new(),
                    offset: 0,
                };
                (Vec::new(), none.clone(), none, false)
            }
            (Some(source), Some(c)) => {
                let (events, now) = source.poll().map_err(unreadable)?;
                (events, now, c, false)
            }
            (Some(source), None) => {
                let page = source.window(window).map_err(unreadable)?;
                (page.events, page.cursor, page.start, page.has_older)
            }
        };
        let waiting = source.is_none();
        let sub = format!("s{}", self.next_sub);
        self.next_sub += 1;
        let model = source.as_ref().and_then(|s| s.model()).map(str::to_string);
        self.subs.insert(
            sub.clone(),
            ChatSub {
                terminal,
                subagent,
                source,
                live: None,
                live_reading: false,
            },
        );
        Ok(
            json!({"sub": sub, "events": events, "cursor": cursor, "start": start, "has_older": has_older, "model": model, "waiting": waiting}),
        )
    }

    /// Every subscribe is its own stream with its own attach (and so its own full redraw):
    /// an unsubscribe, or a late one from a pane that is gone, ends only its own.
    async fn screen_subscribe(&mut self, params: &Value) -> Result<Value, RpcError> {
        let terminal = param_str(params, "terminal")?;
        self.screens.retain(|_, s| !s.finished());
        if let Some(id) = crate::ovchar::session_id(terminal) {
            let s = self
                .supervisor()
                .await?
                .screen(id)
                .await
                .map_err(supervisor_error)?;
            let n = |k: &str| s[k].as_u64().unwrap_or(0) as u16;
            let size = (n("cols"), n("rows"));
            let dir = self.supervisor_dir.clone().map_err(|e| {
                RpcError::new(SUPERVISOR_ERROR, e).with_data(json!({"kind": "failed"}))
            })?;
            let sub = format!("s{}", self.next_sub);
            self.next_sub += 1;
            let stream = crate::screen::Stream::ovchar(
                sub.clone(),
                dir,
                id.to_string(),
                self.out.clone(),
                size,
            );
            self.screens.insert(sub.clone(), stream);
            return Ok(json!({"sub": sub, "cols": size.0, "rows": size.1}));
        }
        if terminal.starts_with("tmux-") {
            let pane = self.pane_id(terminal)?;
            let shape = self.tmux.shape(&pane).await.map_err(tmux_error)?;
            let size = (shape.cols, shape.rows);
            let sub = format!("s{}", self.next_sub);
            self.next_sub += 1;
            let stream = crate::screen::Stream::tmux(
                sub.clone(),
                self.tmux.clone(),
                pane,
                self.out.clone(),
                size,
            );
            self.screens.insert(sub.clone(), stream);
            return Ok(json!({"sub": sub, "cols": size.0, "rows": size.1}));
        }
        let view = hc::view::View::open(&self.socket, terminal)
            .await
            .map_err(|e| hc_error(&e))?;
        let (cols, rows) = (view.cols, view.rows);
        let sub = format!("s{}", self.next_sub);
        self.next_sub += 1;
        let stream = crate::screen::Stream::start(
            sub.clone(),
            terminal.to_string(),
            view,
            self.socket.clone(),
            self.out.clone(),
        );
        self.screens.insert(sub.clone(), stream);
        Ok(json!({"sub": sub, "cols": cols, "rows": rows}))
    }

    /// Checks an `agent.summarize` call and reads the chat log it will summarize.
    fn summarize_plan(&mut self, params: &Value) -> Result<(String, String, ChatSource), RpcError> {
        self.ready()?;
        let terminal = param_str(params, "terminal")?;
        let cli = param_str(params, "cli")?;
        let model = match params.get("model") {
            None | Some(Value::Null) => "",
            Some(Value::String(s)) => s.as_str(),
            Some(_) => return Err(RpcError::new(INVALID_PARAMS, "model: a string")),
        };
        crate::summarize::check(cli, model)?;
        let source = self.open_source(terminal, None, None, false)?;
        Ok((cli.to_string(), model.to_string(), source))
    }

    fn chat_older(&mut self, params: &Value) -> Result<Value, RpcError> {
        let terminal = param_str(params, "terminal")?;
        let before: Cursor = serde_json::from_value(params["before"].clone())
            .map_err(|e| RpcError::new(INVALID_PARAMS, format!("before: {e}")))?;
        let limit = params["limit"]
            .as_u64()
            .map_or(DEFAULT_WINDOW, |n| n as usize);
        let subagent = opt_subagent(params)?;
        let page = match self
            .subs
            .values()
            .find(|s| s.terminal == terminal && s.subagent == subagent)
        {
            Some(ChatSub {
                source: Some(source),
                ..
            }) => source.older(&before, limit),
            Some(_) => Page {
                events: Vec::new(),
                start: before.clone(),
                cursor: before.clone(),
                has_older: false,
            },
            None => {
                let mut source = self.open_source(terminal, subagent.as_deref(), None, false)?;
                source.window(0).map_err(unreadable)?;
                source.older(&before, limit)
            }
        };
        Ok(json!({"events": page.events, "start": page.start, "has_older": page.has_older}))
    }
}

fn opt_subagent(params: &Value) -> Result<Option<String>, RpcError> {
    match params.get("subagent") {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) => Ok(Some(s.clone())),
        Some(_) => Err(RpcError::new(INVALID_PARAMS, "subagent: a string")),
    }
}

/// The app herdr-core names in a blocked status, for each agent kind whose prompts
/// pocketd can read; `None` for the others.
fn prompt_app(kind: AgentKind) -> Option<&'static str> {
    match kind {
        AgentKind::Claude => Some("claude-code"),
        AgentKind::Codex => Some("codex"),
        AgentKind::Agy => Some("antigravity"),
        _ => None,
    }
}

/// Whether an agent may be mid-turn, so its screen may have a live part: working, or in
/// a tmux pane, which reports no phase (the screen itself then says if there is one).
fn live_phase(a: &agents::Agent) -> bool {
    a.phase == Phase::Working || (a.phase == Phase::Unknown && a.backend.as_deref() == Some("tmux"))
}

/// How much of the end of a log a transcript or a summary reads: they keep far less text
/// than this, and an agent's log can grow to hundreds of megabytes.
const TAIL_BYTES: u64 = 8 << 20;

/// The last events of `source`'s log, from its last [`TAIL_BYTES`] only, read on the
/// blocking pool.
async fn tail_events(mut source: ChatSource) -> Result<Vec<agents::ChatEvent>, RpcError> {
    tokio::task::spawn_blocking(move || {
        source.skip_to_tail(TAIL_BYTES)?;
        source.window(200).map(|page| page.events)
    })
    .await
    .map_err(|e| RpcError::new(LOG_UNREADABLE, format!("cannot read the log: {e}")))?
    .map_err(unreadable)
}

/// A filesystem call on the blocking pool, so a slow disk never stalls the request loop.
async fn blocking(
    f: impl FnOnce() -> Result<Value, RpcError> + Send + 'static,
) -> Result<Value, RpcError> {
    tokio::task::spawn_blocking(f)
        .await
        .map_err(|e| RpcError::new(INVALID_PARAMS, format!("file call failed: {e}")))?
}

enum ModelsPlan {
    Done(Value),
    Opencode { bin: PathBuf, cwd: PathBuf },
}

async fn run_opencode_models(bin: &Path, cwd: &Path) -> Result<Value, RpcError> {
    Ok(json!({"models": opencode_rows(bin, cwd).await?}))
}

async fn opencode_rows(bin: &Path, cwd: &Path) -> Result<Vec<agents::models::ModelRow>, RpcError> {
    let out = tokio::time::timeout(
        Duration::from_secs(20),
        tokio::process::Command::new(bin)
            .args(["models", "--verbose"])
            .current_dir(cwd)
            .stdin(std::process::Stdio::null())
            .kill_on_drop(true)
            .output(),
    )
    .await
    .map_err(|_| RpcError::new(NO_MODELS, "OpenCode took too long to list its models"))?
    .map_err(|e| {
        RpcError::new(
            NO_MODELS,
            format!("Couldn't ask OpenCode for its models: {e}"),
        )
    })?;
    let rows = opencode_models(&String::from_utf8_lossy(&out.stdout));
    if rows.is_empty() {
        return Err(RpcError::new(NO_MODELS, "OpenCode listed no models"));
    }
    Ok(rows)
}

/// What a failed tmux command means to the phone: a pane that is gone, or is not the one
/// listed, is `NO_SUCH_TERMINAL`; anything else `TMUX_ERROR` with its kind.
fn supervisor_error(e: SupervisorError) -> RpcError {
    let kind = match &e {
        SupervisorError::NotRunning => "not_running",
        SupervisorError::Version { .. } => "version",
        SupervisorError::Refused(m) if m.starts_with("lost") => "lost",
        SupervisorError::Refused(_) => "refused",
        SupervisorError::Io(_) => "failed",
    };
    RpcError::new(SUPERVISOR_ERROR, e.message()).with_data(json!({"kind": kind}))
}

fn tmux_error(e: TmuxError) -> RpcError {
    let (kind, message) = match e {
        TmuxError::NoPane => {
            return RpcError::new(NO_SUCH_TERMINAL, "this pane is gone or was replaced")
        }
        TmuxError::Missing => ("missing", "tmux is not installed".to_string()),
        TmuxError::NoServer => ("no_server", "tmux is not running".to_string()),
        TmuxError::Failed(m) => ("failed", m),
        TmuxError::Timeout => ("timeout", "tmux did not answer".to_string()),
    };
    RpcError::new(TMUX_ERROR, message).with_data(json!({"kind": kind}))
}

/// The argv that starts agent `kind` through the login shell; refused unless `kind` is
/// known and installed on this machine.
async fn known_argv(kind: &str) -> Result<Vec<String>, RpcError> {
    let known = crate::start::KNOWN.iter().any(|k| k.0 == kind);
    if !known || !crate::start::installed().await.contains(&kind) {
        return Err(RpcError::new(
            INVALID_PARAMS,
            format!("{kind} is not installed on this machine"),
        ));
    }
    crate::start::agent_argv(kind)
        .ok_or_else(|| RpcError::new(INVALID_PARAMS, format!("{kind}: not a command name")))
}

/// Something may or may not have landed (a key whose send errored, a send the log never
/// showed): never "not sent", so nothing is typed twice.
fn unsure(message: &str) -> RpcError {
    RpcError::new(UNCONFIRMED, message)
}

const UNSURE_SENT: &str = "Couldn't tell if it was sent - check the screen";

/// A paste that failed: unsure once its bytes went out (a re-send would type it twice).
fn paste_error((e, maybe_typed): (RpcError, bool)) -> RpcError {
    if maybe_typed {
        unsure(UNSURE_SENT)
    } else {
        e
    }
}

fn hello_first() -> RpcError {
    RpcError::new(HELLO_REQUIRED, "send hello first")
}

impl Session {
    /// The gate for everything but `hello` and `preview.ports`.
    fn ready(&self) -> Result<(), RpcError> {
        if self.ready {
            Ok(())
        } else {
            Err(hello_first())
        }
    }
}

/// herdr-core, for a request that needs it. Behind [`Session::ready`]: `None` means this
/// link has no herdr-core (`--backend tmux`, or it was down at hello in `both`).
/// herdr-core's records without any whose address looks like a tmux pane's: `tmux-`
/// addresses are tmux's, so a herdr-core terminal named so could be typed into as a pane.
fn hc_only(terminals: Vec<Terminal>) -> Vec<Terminal> {
    terminals
        .into_iter()
        .filter(|t| {
            let pane = t.address.starts_with("tmux-");
            if pane {
                eprintln!("pocketd: herdr-core terminal {} left out", t.address);
            }
            !pane
        })
        .collect()
}

/// Marks a source's last records stale, for `why`.
fn stale(terminals: &mut [Terminal], why: &str) {
    for t in terminals {
        t.labels
            .insert(crate::state::STALE.to_string(), why.to_string());
    }
}

fn connected(hc: &Option<Hc>) -> Result<&Hc, RpcError> {
    hc.as_ref()
        .ok_or_else(|| RpcError::new(HC_NOT_RUNNING, "herdr-core is not connected"))
}

/// Where an agent works: its program's directory, else where the terminal started.
fn work_dir(t: &hc::types::Terminal) -> &str {
    t.foreground
        .as_ref()
        .map(|f| f.cwd.as_str())
        .filter(|c| !c.is_empty())
        .unwrap_or(&t.cwd)
}

/// An unsure send carries where the log stood before it, so a retry can ask the log
/// whether it arrived after all.
fn with_offset(e: RpcError, from: Option<u64>, file: &Option<String>) -> RpcError {
    match from {
        Some(offset) if e.code == UNCONFIRMED => {
            e.with_data(json!({"kind": "unconfirmed", "log_offset": offset, "log_file": file}))
        }
        _ => e,
    }
}

/// Text as it may be pasted: control characters out, except newline and tab.
fn typeable(text: &str) -> String {
    text.chars()
        .filter(|c| !c.is_control() || matches!(c, '\n' | '\t'))
        .collect()
}

/// hc's own word for why the agent is blocked beats what the screen suggests.
fn ask_kind(t: &Terminal, parsed: AskKind) -> AskKind {
    // A question read off the screen stays one: it is never an approval to allow.
    if parsed == AskKind::Question {
        return parsed;
    }
    match t.status.as_ref().and_then(|s| s.kind.as_deref()) {
        Some("permission") => AskKind::Permission,
        // hc may raise a prompt to permission or auth, never lower what the screen shows to a
        // question: its kind can be stale, and a question card never holds.
        Some("question") => parsed,
        Some("auth") => AskKind::Auth,
        _ => parsed,
    }
}

fn machine_name() -> String {
    std::fs::read_to_string("/etc/hostname")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .or_else(|| std::env::var("HOSTNAME").ok())
        .unwrap_or_else(|| "unknown".into())
}

/// The keys of the key bar: a command's panel's, Backspace, Shift+Tab, and Ctrl or Alt
/// with one character. Never a bare character: that would type.
fn nav_keys(v: &Value) -> Result<Vec<String>, RpcError> {
    const NAMED: &[&str] = &[
        "up",
        "down",
        "left",
        "right",
        "enter",
        "esc",
        "tab",
        "space",
        "backspace",
        "shift+tab",
    ];
    let allowed = |k: &str| {
        NAMED.contains(&k)
            || (k.starts_with("ctrl+") || k.starts_with("alt+"))
                && crate::tmux::key_bytes(k).is_some()
    };
    let keys: Vec<String> = v
        .as_array()
        .ok_or_else(|| RpcError::new(INVALID_PARAMS, "keys: a list"))?
        .iter()
        .map(|k| k.as_str().unwrap_or_default().to_string())
        .collect();
    if keys.is_empty() || keys.len() > 16 || keys.iter().any(|k| !allowed(k)) {
        return Err(RpcError::new(
            INVALID_PARAMS,
            format!(
                "keys: 1 to 16 of {}, ctrl+a-z, alt+<char>",
                NAMED.join(", ")
            ),
        ));
    }
    Ok(keys)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_loop_waits_only_for_what_is_left_of_the_activity_poll() {
        let poll = Duration::from_secs(60);
        let s = Duration::from_secs;
        assert_eq!(activity_wait(false, s(0), poll), s(60));
        assert_eq!(activity_wait(false, s(59), poll), s(1));
        assert_eq!(activity_wait(false, s(60), poll), s(0));
        assert_eq!(activity_wait(false, s(90), poll), s(0));
    }

    #[test]
    fn an_open_chat_waits_one_chat_tick() {
        let poll = Duration::from_secs(60);
        for since in [0, 59, 90] {
            assert_eq!(
                activity_wait(true, Duration::from_secs(since), poll),
                CHAT_POLL
            );
        }
    }
}
