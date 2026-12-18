//! `screen.subscribe`: a terminal's output streamed to the phone while it is viewed.
//! What to send and when is decided by [`Pacer`], which never looks at a clock itself.

use crate::fs::base64;
use crate::serve::screen_hash;
use crate::tmux::{PaneId, Shape, Tmux, TmuxError};
use crate::wire_io::{Flight, Out};
use hc::view::{View, ViewEvent};
use hc::Hc;
use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::task::JoinHandle;

/// Output is gathered this long before it is sent.
const BATCH: Duration = Duration::from_millis(33);
/// A notification carries at most this many bytes.
const MAX_CHUNK: usize = 64 * 1024;
/// This long without output, the screen is hashed.
const QUIET: Duration = Duration::from_millis(150);
/// More than this much output in one window is a flood.
const FLOOD_BYTES: usize = 2 * 1024 * 1024;
const FLOOD_WINDOW: Duration = Duration::from_secs(1);
/// Screen output queued to the phone but not yet written may not exceed this.
const IN_FLIGHT_BUDGET: usize = 256 * 1024;
/// The same as `screen.read`'s, so the hashes match: the visible screen only.
const SCREEN_READ_LINES: u64 = 0;

#[derive(Debug, PartialEq)]
pub enum Action {
    /// Send `screen.data`.
    Data { seq: u64, bytes: Vec<u8> },
    /// Send `screen.hash` for the screen after data `seq`.
    Hash { seq: u64 },
}

/// Batching, quiet and flood decisions, driven by the `now` it is given.
#[derive(Default)]
pub struct Pacer {
    pending: Vec<u8>,
    pending_since: Option<Instant>,
    seq: u64,
    hashed: u64,
    last_data: Option<Instant>,
    window: Option<(Instant, usize)>,
}

impl Pacer {
    /// Output arrived. `false`: too much of it, so it was dropped with all that was waiting
    /// and the caller must re-attach (a fresh attach redraws in full).
    pub fn push(&mut self, now: Instant, bytes: &[u8]) -> bool {
        let (start, count) = match self.window {
            Some((s, c)) if now.duration_since(s) < FLOOD_WINDOW => (s, c),
            _ => (now, 0),
        };
        let count = count + bytes.len();
        if count > FLOOD_BYTES {
            self.pending.clear();
            self.pending_since = None;
            self.window = None;
            return false;
        }
        self.window = Some((start, count));
        self.pending_since.get_or_insert(now);
        self.pending.extend_from_slice(bytes);
        self.last_data = Some(now);
        true
    }

    /// What is due at `now`.
    pub fn poll(&mut self, now: Instant) -> Vec<Action> {
        let mut out = Vec::new();
        let due = self
            .pending_since
            .is_some_and(|s| now.duration_since(s) >= BATCH);
        if due || self.pending.len() >= MAX_CHUNK {
            for chunk in self.pending.chunks(MAX_CHUNK) {
                self.seq += 1;
                out.push(Action::Data {
                    seq: self.seq,
                    bytes: chunk.to_vec(),
                });
            }
            self.pending.clear();
            self.pending_since = None;
        }
        if self.pending.is_empty()
            && self.seq > self.hashed
            && self
                .last_data
                .is_some_and(|t| now.duration_since(t) >= QUIET)
        {
            self.hashed = self.seq;
            out.push(Action::Hash { seq: self.seq });
        }
        out
    }

    /// Forget what is waiting and what was never hashed: a redraw is coming that will say it all.
    pub fn discard(&mut self) {
        self.pending.clear();
        self.pending_since = None;
        self.window = None;
        self.hashed = self.seq;
        self.last_data = None;
    }

    /// When `poll` next has something to do, if nothing more arrives.
    pub fn deadline(&self) -> Option<Instant> {
        if let Some(s) = self.pending_since {
            return Some(s + BATCH);
        }
        if self.seq > self.hashed {
            return self.last_data.map(|t| t + QUIET);
        }
        None
    }
}

/// A running stream. Dropping it ends the task, which drops the view and so closes the attach.
pub struct Stream {
    task: JoinHandle<()>,
}

impl Stream {
    pub fn start(sub: String, terminal: String, view: View, socket: PathBuf, out: Out) -> Stream {
        let size = (view.cols, view.rows);
        Stream {
            task: tokio::spawn(run(view, socket, terminal, sub, out, size)),
        }
    }

    /// A viewed tmux pane: captured on a timer, a full redraw sent whenever it changed.
    /// tmux is only read: nothing is attached, resized or selected.
    pub fn tmux(sub: String, tmux: Tmux, pane: PaneId, out: Out, size: (u16, u16)) -> Stream {
        Stream {
            task: tokio::spawn(run_polled(Source::Tmux(tmux, pane), sub, out, size)),
        }
    }

    /// A viewed Ovchar session: its screen asked of the supervisor on the same timer.
    pub fn ovchar(sub: String, dir: PathBuf, id: String, out: Out, size: (u16, u16)) -> Stream {
        Stream {
            task: tokio::spawn(run_polled(Source::Ovchar(dir, id), sub, out, size)),
        }
    }

    pub fn finished(&self) -> bool {
        self.task.is_finished()
    }
}

impl Drop for Stream {
    fn drop(&mut self) {
        self.task.abort();
    }
}

async fn run(
    mut view: View,
    socket: PathBuf,
    terminal: String,
    sub: String,
    out: Out,
    mut size: (u16, u16),
) {
    // Reads (the screen to hash, the size) go on a connection of their own.
    let hc = Hc::connect(&socket).await.ok();
    let mut pacer = Pacer::default();
    let flight = Arc::new(Flight::default());
    // Output frames this loop has taken from the view: more reached the process than that
    // while some sit unread in the view's queue.
    let mut taken = 0u64;
    loop {
        let mut slow = false;
        for action in pacer.poll(Instant::now()) {
            match action {
                Action::Data { seq, bytes } => {
                    let params = json!({"sub": sub, "seq": seq, "b64": base64(&bytes)});
                    if !out.notify_within(&flight, IN_FLIGHT_BUDGET, "screen.data", params) {
                        slow = true;
                        break;
                    }
                }
                Action::Hash { seq } => {
                    let Some(hc) = hc.as_ref() else { continue };
                    if let Some(v) = resized(hc, &terminal, &mut size).await {
                        out.notify(
                            "screen.resize",
                            json!({"sub": sub, "cols": v.0, "rows": v.1}),
                        );
                        match View::open(&socket, &terminal).await {
                            Ok(fresh) => view = fresh,
                            Err(_) => return closed(&out, &sub, "lost"),
                        }
                        taken = 0;
                        // The redraw is yet to come; it is sent and hashed after this.
                        pacer.discard();
                        continue;
                    }
                    // Output the phone has not been sent must not be in what is hashed.
                    let before = view.received();
                    if before != taken {
                        continue;
                    }
                    let read: Result<hc::types::ReadResult, _> = hc
                        .call(
                            "terminal.read",
                            json!({"terminal": terminal, "lines": SCREEN_READ_LINES}),
                        )
                        .await;
                    match read {
                        Ok(_) if view.received() != before => {}
                        Ok(r) => out.notify(
                            "screen.hash",
                            json!({"sub": sub, "seq": seq, "hash": screen_hash(&r.text)}),
                        ),
                        Err(e) => eprintln!("pocketd: screen hash of {terminal}: {e}"),
                    }
                }
            }
        }
        if slow {
            // The phone cannot keep up: it starts again from a redraw once what was queued
            // is written. Until then nothing is sent, and what arrives is let go.
            out.notify("screen.reset", json!({"sub": sub, "reason": "slow"}));
            pacer.discard();
            let drained = flight.drained();
            tokio::pin!(drained);
            loop {
                tokio::select! {
                    _ = &mut drained => break,
                    ev = view.next() => match ev {
                        Some(ViewEvent::Data(_)) => {}
                        Some(ViewEvent::Closed { reason }) => return closed(&out, &sub, &reason),
                        None => return,
                    },
                }
            }
            match View::open(&socket, &terminal).await {
                Ok(fresh) => view = fresh,
                Err(_) => return closed(&out, &sub, "lost"),
            }
            taken = 0;
            continue;
        }
        let next = match pacer.deadline() {
            Some(d) => {
                match tokio::time::timeout_at(tokio::time::Instant::from_std(d), view.next()).await
                {
                    Ok(ev) => ev,
                    Err(_) => continue,
                }
            }
            None => view.next().await,
        };
        match next {
            Some(ViewEvent::Data(bytes)) => {
                taken += 1;
                if !pacer.push(Instant::now(), &bytes) {
                    out.notify("screen.reset", json!({"sub": sub, "reason": "flood"}));
                    pacer.discard();
                    match View::open(&socket, &terminal).await {
                        Ok(fresh) => view = fresh,
                        Err(_) => return closed(&out, &sub, "lost"),
                    }
                    taken = 0;
                }
            }
            Some(ViewEvent::Closed { reason }) => return closed(&out, &sub, &reason),
            None => return,
        }
    }
}

/// How often a viewed tmux pane is captured: 250 ms, or `POCKET_TMUX_SCREEN_MS` (tests).
fn tmux_screen_poll() -> Duration {
    std::env::var("POCKET_TMUX_SCREEN_MS")
        .ok()
        .and_then(|v| v.parse().ok())
        .filter(|ms| *ms > 0)
        .map_or(Duration::from_millis(250), Duration::from_millis)
}

/// A screen read on a timer: a tmux pane, or an Ovchar session.
enum Source {
    Tmux(Tmux, PaneId),
    Ovchar(PathBuf, String),
}

impl Source {
    /// The screen with its colours, the same as plain text (what `screen.read` hashes) and
    /// its shape; `Err` with why the view closes (`gone`, `lost`).
    async fn capture(&self) -> Result<(String, String, Shape), &'static str> {
        match self {
            Source::Tmux(tmux, pane) => {
                // The screen, then who the pane is: a pane replaced meanwhile is never sent.
                let read = match tmux.capture(pane.pane, 0, true).await {
                    Ok(text) => tmux.shape(pane).await.map(|shape| (text, shape)),
                    Err(e) => Err(e),
                };
                match read {
                    Ok((text, shape)) => Ok((text.clone(), strip_escapes(&text), shape)),
                    Err(TmuxError::NoPane) => Err("gone"),
                    Err(e) => {
                        eprintln!("pocketd: viewing pane %{}: {e:?}", pane.pane);
                        Err("lost")
                    }
                }
            }
            Source::Ovchar(dir, id) => {
                let read = match crate::supervisor::client::Client::connect(dir).await {
                    Ok(mut c) => c.screen(id).await,
                    Err(e) => Err(e),
                };
                let s = match read {
                    // An ended session's view closes, as herdr-core's does.
                    Ok(s) if s["exit"].is_null() => s,
                    Ok(_) | Err(crate::supervisor::client::SupervisorError::Refused(_)) => {
                        return Err("gone")
                    }
                    Err(e) => {
                        eprintln!("pocketd: viewing {id}: {}", e.message());
                        return Err("lost");
                    }
                };
                let n = |k: &str| s[k].as_u64().unwrap_or(0) as u16;
                let rows: Vec<&str> = s["formatted"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(Value::as_str)
                    .collect();
                let shape = Shape {
                    cols: n("cols"),
                    rows: n("rows"),
                    x: n("x"),
                    y: n("y"),
                };
                let text = s["text"].as_str().unwrap_or_default().to_string();
                Ok((rows.join("\n"), text, shape))
            }
        }
    }
}

async fn run_polled(source: Source, sub: String, out: Out, mut size: (u16, u16)) {
    let poll = tmux_screen_poll();
    let flight = Arc::new(Flight::default());
    let mut seq = 0u64;
    let mut shown: Option<String> = None;
    loop {
        let (text, plain, shape) = match source.capture().await {
            Ok(r) => r,
            Err(reason) => return closed(&out, &sub, reason),
        };
        if (shape.cols, shape.rows) != size {
            size = (shape.cols, shape.rows);
            out.notify(
                "screen.resize",
                json!({"sub": sub, "cols": size.0, "rows": size.1}),
            );
            shown = None;
        }
        let frame = redraw(&text, shape);
        if shown.as_deref() != Some(frame.as_str()) {
            let mut sent = true;
            for chunk in frame.as_bytes().chunks(MAX_CHUNK) {
                seq += 1;
                let params = json!({"sub": sub, "seq": seq, "b64": base64(chunk)});
                if !out.notify_within(&flight, IN_FLIGHT_BUDGET, "screen.data", params) {
                    sent = false;
                    break;
                }
            }
            if !sent {
                // The phone cannot keep up: once what was queued is written, a full redraw.
                out.notify("screen.reset", json!({"sub": sub, "reason": "slow"}));
                flight.drained().await;
                shown = None;
                continue;
            }
            // The hash `screen.read` gives for this screen: of the very screen sent, as
            // plain text (a second capture could already be another screen).
            out.notify(
                "screen.hash",
                json!({"sub": sub, "seq": seq, "hash": screen_hash(&plain)}),
            );
            shown = Some(frame);
        }
        tokio::time::sleep(poll).await;
    }
}

/// `text` without its escape sequences: CSI (colours, attributes) and two-byte ones.
fn strip_escapes(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        if c != '\x1b' {
            out.push(c);
            continue;
        }
        match chars.next() {
            Some('[') => {
                for f in chars.by_ref() {
                    if ('\x40'..='\x7e').contains(&f) {
                        break;
                    }
                }
            }
            // `ESC ( B` and the like: one more byte.
            Some('(' | ')') => {
                chars.next();
            }
            _ => {}
        }
    }
    out
}

/// A full redraw of a pane for the phone's terminal: attributes off, home, clear, each line
/// in its colours (attributes off after each), then the cursor where the pane has it.
fn redraw(text: &str, shape: Shape) -> String {
    let mut out = String::from("\x1b[0m\x1b[H\x1b[2J");
    for (i, line) in text.lines().take(usize::from(shape.rows)).enumerate() {
        if i > 0 {
            out.push_str("\r\n");
        }
        out.push_str(line);
        out.push_str("\x1b[0m");
    }
    out.push_str(&format!("\x1b[{};{}H", shape.y + 1, shape.x + 1));
    out
}

fn closed(out: &Out, sub: &str, reason: &str) {
    out.notify("screen.closed", json!({"sub": sub, "reason": reason}));
}

/// The terminal's size when it differs from the last one told to the phone (and records it).
async fn resized(hc: &Hc, terminal: &str, size: &mut (u16, u16)) -> Option<(u16, u16)> {
    let facts: Value = hc
        .call("terminal.get", json!({"terminal": terminal}))
        .await
        .ok()?;
    let n = |k: &str| facts[k].as_u64().and_then(|n| u16::try_from(n).ok());
    let now = (n("cols")?, n("rows")?);
    if *size == now {
        return None;
    }
    *size = now;
    Some(now)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ms(t0: Instant, n: u64) -> Instant {
        t0 + Duration::from_millis(n)
    }

    #[test]
    fn a_redraw_clears_draws_each_line_and_puts_the_cursor_back() {
        let shape = crate::tmux::Shape {
            cols: 10,
            rows: 2,
            x: 1,
            y: 1,
        };
        assert_eq!(
            redraw("a\n\x1b[31mb\nnot shown\n", shape),
            "\x1b[0m\x1b[H\x1b[2Ja\x1b[0m\r\n\x1b[31mb\x1b[0m\x1b[2;2H"
        );
        assert_eq!(redraw("", shape), "\x1b[0m\x1b[H\x1b[2J\x1b[2;2H");
    }

    #[test]
    fn the_hash_of_an_escaped_capture_is_the_hash_of_the_plain_screen() {
        let escaped = "\x1b[1;31mfoo\x1b[0m  \n\x1b[38;5;2mbar baz\x1b[0m\n\n";
        assert_eq!(strip_escapes(escaped), "foo  \nbar baz\n\n");
        assert_eq!(
            screen_hash(&strip_escapes(escaped)),
            screen_hash("foo\nbar baz\n")
        );
    }

    #[test]
    fn data_is_batched_in_order() {
        let t0 = Instant::now();
        let mut p = Pacer::default();
        let (mut got, mut seqs) = (Vec::new(), Vec::new());
        for i in 0..1000u64 {
            let now = ms(t0, i);
            assert!(p.push(now, &[(i % 251) as u8]));
            for a in p.poll(now) {
                if let Action::Data { seq, bytes } = a {
                    got.extend(bytes);
                    seqs.push(seq);
                }
            }
        }
        for a in p.poll(ms(t0, 1000 + 33)) {
            if let Action::Data { seq, bytes } = a {
                got.extend(bytes);
                seqs.push(seq);
            }
        }
        let want: Vec<u8> = (0..1000u64).map(|i| (i % 251) as u8).collect();
        assert_eq!(got, want);
        assert!(seqs.len() <= 1000 / 33 + 2, "{} notifications", seqs.len());
        assert!(seqs.windows(2).all(|w| w[0] + 1 == w[1]));
    }

    #[test]
    fn a_notification_is_at_most_64_kib() {
        let t0 = Instant::now();
        let mut p = Pacer::default();
        assert!(p.push(t0, &vec![1u8; 150 * 1024]));
        let sizes: Vec<usize> = p
            .poll(t0)
            .into_iter()
            .map(|a| match a {
                Action::Data { bytes, .. } => bytes.len(),
                Action::Hash { .. } => 0,
            })
            .collect();
        assert_eq!(sizes, vec![65536, 65536, 150 * 1024 - 2 * 65536]);
    }

    #[test]
    fn hash_follows_quiet() {
        let t0 = Instant::now();
        let mut p = Pacer::default();
        p.push(t0, b"a");
        assert_eq!(p.deadline(), Some(ms(t0, 33)));
        assert_eq!(
            p.poll(ms(t0, 33)),
            vec![Action::Data {
                seq: 1,
                bytes: b"a".to_vec()
            }]
        );
        assert_eq!(p.deadline(), Some(ms(t0, 150)));
        assert!(p.poll(ms(t0, 149)).is_empty());
        assert_eq!(p.poll(ms(t0, 150)), vec![Action::Hash { seq: 1 }]);
        // Once, until more output comes.
        assert!(p.poll(ms(t0, 900)).is_empty());
        assert_eq!(p.deadline(), None);
    }

    #[test]
    fn no_hash_while_output_is_waiting() {
        let t0 = Instant::now();
        let mut p = Pacer::default();
        p.push(t0, b"a");
        p.push(ms(t0, 10), b"b");
        // Late, but the bytes were never flushed: data goes first, the hash covers it.
        let acts = p.poll(ms(t0, 500));
        assert_eq!(
            acts,
            vec![
                Action::Data {
                    seq: 1,
                    bytes: b"ab".to_vec()
                },
                Action::Hash { seq: 1 }
            ]
        );
    }

    #[test]
    fn flood_resets() {
        let t0 = Instant::now();
        let mut p = Pacer::default();
        let mib = vec![0u8; 1024 * 1024];
        assert!(p.push(ms(t0, 0), &mib));
        assert!(p.push(ms(t0, 300), &mib));
        // 3 MiB inside one second: dropped, with what was waiting.
        assert!(!p.push(ms(t0, 600), &mib));
        assert!(p.poll(ms(t0, 700)).is_empty());
        // After the re-attach data flows again, numbered on.
        assert!(p.push(ms(t0, 800), b"redraw"));
        assert_eq!(
            p.poll(ms(t0, 833)),
            vec![Action::Data {
                seq: 1,
                bytes: b"redraw".to_vec()
            }]
        );
    }

    #[test]
    fn a_steady_stream_is_not_a_flood() {
        let t0 = Instant::now();
        let mut p = Pacer::default();
        let mib = vec![0u8; 1024 * 1024];
        for i in 0..6u64 {
            assert!(p.push(ms(t0, i * 600), &mib), "second {i}");
        }
    }
}
