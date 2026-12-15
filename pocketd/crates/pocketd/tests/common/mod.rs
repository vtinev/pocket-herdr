//! A fake herdr-core socket and a phone that drives the real `pocketd serve` binary.
#![allow(dead_code)]

use serde_json::{json, Value};
use std::collections::VecDeque;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{channel, Receiver, RecvTimeoutError};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

/// A generous bound for "the event must arrive": it is awaited, never slept for.
pub const WAIT: Duration = Duration::from_secs(20);
/// A screen entry that makes that `terminal.read` fail.
pub const READ_FAILS: &str = "\u{0}read fails";
pub const VERSION: &str = env!("CARGO_PKG_VERSION");

#[derive(Default)]
struct Shared {
    terminals: Mutex<Vec<Value>>,
    subscribers: Mutex<Vec<UnixStream>>,
    /// What `terminal.read` returns, in order; the last one repeats.
    screens: Mutex<VecDeque<String>>,
    /// The params of every `terminal.keys` call.
    keys: Mutex<Vec<Value>>,
    /// Bytes typed through framed `terminal.attach`, per terminal.
    raw: Mutex<Vec<(String, Vec<u8>)>>,
    /// The params of every framed `terminal.attach`.
    attaches: Mutex<Vec<Value>>,
    /// The `(cols, rows)` `terminal.get` reports.
    size: Mutex<Option<(u16, u16)>>,
    /// The write side of every framed attach, in order: what a viewer is sent output on.
    viewers: Mutex<Vec<UnixStream>>,
    /// How many framed attaches sent CLOSE on their channel.
    closes: std::sync::atomic::AtomicUsize,
    /// `(terminal, lines)` of every `terminal.read`, in order.
    reads: Mutex<Vec<(String, u64)>>,
    /// While set, `terminal.read` answers only once it is cleared.
    hold_reads: std::sync::atomic::AtomicBool,
    /// As herdr-core does on a busy terminal: typed bytes count only once a later request
    /// on the same connection is handled; a client that hangs up first loses them.
    lazy_input: std::sync::atomic::AtomicBool,
    /// Hang up right after taking typed bytes, before answering what follows them.
    drop_after_typing: std::sync::atomic::AtomicBool,
    /// Framed requests (attach, terminal.get) are never answered.
    stall_framed: std::sync::atomic::AtomicBool,
    /// herdr-core documents: name -> (version, value); `doc.set` checks the version.
    docs: Mutex<std::collections::HashMap<String, (u64, Value)>>,
    /// The params of every `terminal.put` call.
    puts: Mutex<Vec<Value>>,
    /// The params of every `terminal.send` call (which can wait for a desk draft).
    sends: Mutex<Vec<Value>>,
    /// The params of every `terminal.run` call.
    runs: Mutex<Vec<Value>>,
    /// The params of every `terminal.label` call.
    labels: Mutex<Vec<Value>>,
    /// The params of every `terminal.kill` call.
    kills: Mutex<Vec<Value>>,
    /// The method name of every hc request, in order.
    calls: Mutex<Vec<String>>,
    /// The hc error kind and message `terminal.kill` answers with, when set.
    kill_error: Mutex<Option<(String, String)>>,
    /// Whether a `terminal.keys` that presses Enter answers with an error (after recording it).
    enter_fails: std::sync::atomic::AtomicBool,
    /// Whether `terminal.read` answers with an error.
    read_fails: std::sync::atomic::AtomicBool,
    /// Output to push to the newest viewer, once, just before the next `terminal.read` answers.
    push_on_read: Mutex<Option<Vec<u8>>>,
    /// A log line written when an Enter is typed, as an agent records a message it took.
    on_enter: Mutex<Option<(PathBuf, String)>>,
    /// The screens `terminal.read` returns once an Enter is typed (the agent took the line).
    screens_on_enter: Mutex<Option<Vec<String>>>,
    screens_on_paste: Mutex<Option<Vec<String>>>,
    /// Typed bytes and the screens they bring, in order: each is used once, when the
    /// bytes typed next are its bytes (a walk through a picker).
    screens_after: Mutex<std::collections::VecDeque<(Vec<u8>, Vec<String>)>>,
}

pub struct FakeHc {
    pub path: PathBuf,
    shared: Arc<Shared>,
}

impl FakeHc {
    pub fn start(dir: &Path, terminals: Vec<Value>) -> FakeHc {
        let path = dir.join("hc.sock");
        let listener = UnixListener::bind(&path).unwrap();
        let shared = Arc::new(Shared::default());
        *shared.terminals.lock().unwrap() = terminals;
        let accepting = shared.clone();
        thread::spawn(move || {
            for conn in listener.incoming().flatten() {
                let shared = accepting.clone();
                thread::spawn(move || serve_hc(conn, shared));
            }
        });
        FakeHc { path, shared }
    }

    /// Change what hc reports and tell every subscriber something happened.
    /// Typed bytes count only once a later request on their connection is handled; a
    /// client that hangs up first loses them (herdr-core on a busy terminal).
    pub fn lazy_input(&self) {
        self.shared
            .lazy_input
            .store(true, std::sync::atomic::Ordering::SeqCst);
    }

    /// Put a herdr-core document, as the desk app would.
    pub fn set_doc(&self, name: &str, value: Value) {
        let mut docs = self.shared.docs.lock().unwrap();
        let v = docs.get(name).map_or(0, |d| d.0) + 1;
        docs.insert(name.to_string(), (v, value));
    }

    /// A herdr-core document's value now.
    pub fn doc(&self, name: &str) -> Value {
        let docs = self.shared.docs.lock().unwrap();
        docs.get(name).map(|d| d.1.clone()).unwrap_or(Value::Null)
    }

    /// `(terminal, lines)` of every `terminal.read` so far.
    pub fn reads(&self) -> Vec<(String, u64)> {
        self.shared.reads.lock().unwrap().clone()
    }

    /// Hold every `terminal.read` (as herdr-core does for ~2.5 s when history is asked for
    /// after new output) until `hold_reads(false)`.
    pub fn hold_reads(&self, on: bool) {
        self.shared
            .hold_reads
            .store(on, std::sync::atomic::Ordering::SeqCst);
    }

    pub fn set_terminals(&self, terminals: Vec<Value>) {
        *self.shared.terminals.lock().unwrap() = terminals;
        let line = format!(
            "{}\n",
            json!({"jsonrpc": "2.0", "method": "event", "params": {"seq": 2}})
        );
        for mut s in self.shared.subscribers.lock().unwrap().iter() {
            let _ = s.write_all(line.as_bytes());
        }
    }

    /// Hang up every event subscription, as a herdr-core that stops does.
    pub fn close_subscribers(&self) {
        for s in self.shared.subscribers.lock().unwrap().drain(..) {
            let _ = s.shutdown(std::net::Shutdown::Both);
        }
    }

    /// Replace what `terminal.list` reports, without telling subscribers.
    pub fn replace_terminals_quietly(&self, terminals: Vec<Value>) {
        *self.shared.terminals.lock().unwrap() = terminals;
    }

    /// The method name of every hc request, in order.
    pub fn calls(&self) -> Vec<String> {
        self.shared.calls.lock().unwrap().clone()
    }

    /// The screens `terminal.read` returns, one per call; the last repeats.
    pub fn set_screens(&self, screens: &[&str]) {
        *self.shared.screens.lock().unwrap() = screens.iter().map(|s| s.to_string()).collect();
    }

    /// From now on a `terminal.keys` with Enter in it fails: the key may or may not have landed.
    pub fn fail_enter(&self) {
        self.shared
            .enter_fails
            .store(true, std::sync::atomic::Ordering::SeqCst);
    }

    pub fn keys_sent(&self) -> Vec<Value> {
        self.shared.keys.lock().unwrap().clone()
    }

    pub fn sends(&self) -> Vec<Value> {
        self.shared.sends.lock().unwrap().clone()
    }

    pub fn runs(&self) -> Vec<Value> {
        self.shared.runs.lock().unwrap().clone()
    }

    pub fn labels(&self) -> Vec<Value> {
        self.shared.labels.lock().unwrap().clone()
    }

    pub fn kills(&self) -> Vec<Value> {
        self.shared.kills.lock().unwrap().clone()
    }

    /// Make `terminal.read` fail like hc, from now on.
    pub fn fail_reads(&self) {
        self.shared
            .read_fails
            .store(true, std::sync::atomic::Ordering::SeqCst);
    }

    /// Make `terminal.kill` fail like hc: code -32000, `data.kind` as given.
    pub fn fail_kill_with(&self, kind: &str, message: &str) {
        *self.shared.kill_error.lock().unwrap() = Some((kind.to_string(), message.to_string()));
    }

    pub fn puts(&self) -> Vec<Value> {
        self.shared.puts.lock().unwrap().clone()
    }

    /// The params of every framed `terminal.attach`, in order.
    pub fn attaches(&self) -> Vec<Value> {
        self.shared.attaches.lock().unwrap().clone()
    }

    /// What `terminal.get` reports from now on (132 x 40 until set).
    pub fn set_size(&self, cols: u16, rows: u16) {
        *self.shared.size.lock().unwrap() = Some((cols, rows));
    }

    /// Send output to the newest framed attach, as hc does to a viewer.
    pub fn push_data(&self, bytes: &[u8]) {
        self.push_frame(0, bytes);
    }

    /// The next `terminal.read` first sends `bytes` to the newest viewer and answers only once
    /// pocketd has taken them off the socket: output that lands while a screen is being read.
    pub fn push_during_next_read(&self, bytes: &[u8]) {
        *self.shared.push_on_read.lock().unwrap() = Some(bytes.to_vec());
    }

    /// End the newest framed attach the way hc ends a viewer when the terminal ends.
    pub fn end_view(&self, reason: &str) {
        let body = json!({"exit_code": 1, "finished_ms": 5, "reason": reason, "signal": null});
        self.push_frame(2, body.to_string().as_bytes());
    }

    fn push_frame(&self, kind: u8, payload: &[u8]) {
        push_frame_to(&self.shared, kind, payload);
    }

    /// How many framed attaches have sent CLOSE so far.
    pub fn closes(&self) -> usize {
        self.shared.closes.load(std::sync::atomic::Ordering::SeqCst)
    }

    /// Wait (polling, never a fixed sleep) until `done` holds.
    pub fn wait_until(&self, done: impl Fn(&FakeHc) -> bool) -> bool {
        let start = std::time::Instant::now();
        while !done(self) {
            if start.elapsed() > WAIT {
                return false;
            }
            thread::yield_now();
        }
        true
    }

    /// From now on, every typed Enter appends `line` to `log` (the agent took the message).
    pub fn append_on_enter(&self, log: &Path, line: &str) {
        *self.shared.on_enter.lock().unwrap() = Some((log.to_path_buf(), line.to_string()));
    }

    /// From now on hc takes typed bytes, then hangs up before answering anything after
    /// them: the client cannot tell whether they landed.
    pub fn drop_after_typing(&self) {
        self.shared
            .drop_after_typing
            .store(true, std::sync::atomic::Ordering::SeqCst);
    }

    /// From now on framed requests (attach, terminal.get) are never answered.
    pub fn stall_framed(&self) {
        self.shared
            .stall_framed
            .store(true, std::sync::atomic::Ordering::SeqCst);
    }

    /// The screens `terminal.read` returns once the next Enter is typed, as `set_screens`.
    /// The screens `terminal.read` returns once the next bracketed paste is typed.
    pub fn screens_on_paste(&self, screens: &[&str]) {
        *self.shared.screens_on_paste.lock().unwrap() =
            Some(screens.iter().map(|s| s.to_string()).collect());
    }

    /// After `bytes` are typed (the next time, after earlier steps), reads show `screens`.
    pub fn screens_after(&self, bytes: &[u8], screens: &[&str]) {
        self.shared.screens_after.lock().unwrap().push_back((
            bytes.to_vec(),
            screens.iter().map(|s| s.to_string()).collect(),
        ));
    }

    pub fn screens_on_enter(&self, screens: &[&str]) {
        *self.shared.screens_on_enter.lock().unwrap() =
            Some(screens.iter().map(|s| s.to_string()).collect());
    }

    /// Bytes typed straight into terminals, in order.
    pub fn raw_sent(&self) -> Vec<(String, Vec<u8>)> {
        self.shared.raw.lock().unwrap().clone()
    }

    /// The typed bytes once `done` holds for them: pocketd can answer before this fake
    /// has read the last frame it wrote. Polled, never slept for a fixed time.
    pub fn raw_sent_when(
        &self,
        done: impl Fn(&[(String, Vec<u8>)]) -> bool,
    ) -> Vec<(String, Vec<u8>)> {
        let start = std::time::Instant::now();
        loop {
            let raw = self.raw_sent();
            if done(&raw) || start.elapsed() > WAIT {
                return raw;
            }
            thread::yield_now();
        }
    }
}

/// Write one frame on the newest viewer's attach, as hc does.
fn push_frame_to(shared: &Shared, kind: u8, payload: &[u8]) {
    let mut f = Vec::new();
    f.extend_from_slice(&7u32.to_le_bytes());
    f.push(kind);
    f.extend_from_slice(&(payload.len() as u32).to_le_bytes());
    f.extend_from_slice(payload);
    let viewers = shared.viewers.lock().unwrap();
    viewers
        .last()
        .unwrap()
        .try_clone()
        .unwrap()
        .write_all(&f)
        .unwrap();
}

/// Bytes written to `s` that the other end has not read yet.
fn unread_by_peer(s: &UnixStream) -> i32 {
    use std::os::fd::AsRawFd;
    let mut n: libc::c_int = 0;
    // SIOCOUTQ
    let r = unsafe { libc::ioctl(s.as_raw_fd(), 0x5411, &mut n) };
    assert_eq!(r, 0);
    n
}

/// After the newest viewer's socket has been read empty by pocketd.
fn wait_viewer_drained(shared: &Shared) {
    let sock = shared
        .viewers
        .lock()
        .unwrap()
        .last()
        .unwrap()
        .try_clone()
        .unwrap();
    let start = std::time::Instant::now();
    while unread_by_peer(&sock) != 0 {
        assert!(start.elapsed() < WAIT, "pocketd never read the output");
        thread::yield_now();
    }
}

/// After `hello {framed: true}`: frames of `channel u32 LE, kind u8, len u32 LE, payload`.
/// Channel 0 carries JSON-RPC; `terminal.attach` opens channel 7, whose DATA is typed.
fn serve_framed(mut r: BufReader<UnixStream>, mut w: UnixStream, shared: Arc<Shared>) {
    use std::io::Read;
    let mut terminal = String::new();
    let mut pending: Vec<Vec<u8>> = Vec::new();
    let commit = |terminal: &str, payload: Vec<u8>| {
        if payload.starts_with(b"\x1b[200~") {
            if let Some(next) = shared.screens_on_paste.lock().unwrap().take() {
                *shared.screens.lock().unwrap() = next.into();
            }
        }
        {
            let mut steps = shared.screens_after.lock().unwrap();
            if steps.front().is_some_and(|(b, _)| *b == payload) {
                let (_, next) = steps.pop_front().unwrap();
                *shared.screens.lock().unwrap() = next.into();
            }
        }
        if payload == b"\r" {
            if let Some((log, line)) = shared.on_enter.lock().unwrap().as_ref() {
                append(log, line);
            }
            if let Some(next) = shared.screens_on_enter.lock().unwrap().take() {
                *shared.screens.lock().unwrap() = next.into();
            }
        }
        shared
            .raw
            .lock()
            .unwrap()
            .push((terminal.to_string(), payload));
    };
    loop {
        let mut hdr = [0u8; 9];
        if r.read_exact(&mut hdr).is_err() {
            return;
        }
        let ch = u32::from_le_bytes(hdr[0..4].try_into().unwrap());
        let kind = hdr[4];
        let len = u32::from_le_bytes(hdr[5..9].try_into().unwrap()) as usize;
        let mut payload = vec![0u8; len];
        r.read_exact(&mut payload).unwrap();
        match (ch, kind) {
            (0, 0) => {
                for p in pending.drain(..) {
                    commit(&terminal, p);
                }
                let req: Value = serde_json::from_slice(&payload).unwrap();
                if let Some(m) = req["method"].as_str() {
                    shared.calls.lock().unwrap().push(m.to_string());
                }
                if shared
                    .stall_framed
                    .load(std::sync::atomic::Ordering::SeqCst)
                {
                    continue;
                }
                let reply = if req["method"] == "terminal.get" {
                    // Every fake terminal is 132 x 40, as if a desktop viewer sized it.
                    let (cols, rows) = shared.size.lock().unwrap().unwrap_or((132, 40));
                    json!({"jsonrpc": "2.0", "id": req["id"],
                        "result": {"address": req["params"]["terminal"], "cols": cols, "rows": rows}})
                } else {
                    terminal = req["params"]["terminal"]
                        .as_str()
                        .unwrap_or_default()
                        .into();
                    json!({"jsonrpc": "2.0", "id": req["id"], "result": {"channel": 7}})
                };
                let body = serde_json::to_vec(&reply).unwrap();
                let mut f = Vec::new();
                f.extend_from_slice(&0u32.to_le_bytes());
                f.push(0);
                f.extend_from_slice(&(body.len() as u32).to_le_bytes());
                f.extend_from_slice(&body);
                w.write_all(&f).unwrap();
                if req["method"] != "terminal.get" {
                    // Only now may output be pushed: hc's reply to the attach comes first.
                    shared.viewers.lock().unwrap().push(w.try_clone().unwrap());
                    shared.attaches.lock().unwrap().push(req["params"].clone());
                }
            }
            (7, 0) => {
                if shared.lazy_input.load(std::sync::atomic::Ordering::SeqCst) {
                    pending.push(payload);
                } else {
                    commit(&terminal, payload);
                }
                if shared
                    .drop_after_typing
                    .load(std::sync::atomic::Ordering::SeqCst)
                {
                    let _ = w.shutdown(std::net::Shutdown::Both);
                    return;
                }
            }
            (7, 2) => {
                shared
                    .closes
                    .fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                return;
            }
            _ => {}
        }
    }
}

fn serve_hc(conn: UnixStream, shared: Arc<Shared>) {
    let mut writer = conn.try_clone().unwrap();
    let mut reader = BufReader::new(conn);
    loop {
        let mut line = String::new();
        if reader.read_line(&mut line).unwrap_or(0) == 0 {
            return;
        }
        let req: Value = serde_json::from_str(&line).unwrap();
        if let Some(m) = req["method"].as_str() {
            shared.calls.lock().unwrap().push(m.to_string());
        }
        if req["method"] == "hello" && req["params"]["framed"] == true {
            let reply = json!({"jsonrpc": "2.0", "id": req["id"], "result": {"framed": true}});
            writer.write_all(format!("{reply}\n").as_bytes()).unwrap();
            return serve_framed(reader, writer, shared);
        }
        let result = match req["method"].as_str().unwrap() {
            "hello" => {
                json!({"core": {"id": "x", "name": "host"}, "version": "0.1.23", "generation": 1})
            }
            "events.subscribe" => {
                shared
                    .subscribers
                    .lock()
                    .unwrap()
                    .push(writer.try_clone().unwrap());
                json!({"seq": 1, "terminals": *shared.terminals.lock().unwrap()})
            }
            "terminal.get" => {
                let (cols, rows) = shared.size.lock().unwrap().unwrap_or((132, 40));
                json!({"address": req["params"]["terminal"], "cols": cols, "rows": rows})
            }
            "terminal.list" => json!({"terminals": *shared.terminals.lock().unwrap()}),
            "doc.get" => {
                let name = req["params"]["name"].as_str().unwrap_or_default();
                let docs = shared.docs.lock().unwrap();
                let (version, value) = docs.get(name).cloned().unwrap_or((0, Value::Null));
                json!({"value": value, "version": version})
            }
            "doc.set" => {
                let name = req["params"]["name"]
                    .as_str()
                    .unwrap_or_default()
                    .to_string();
                let want = req["params"]["version"].as_u64();
                let mut docs = shared.docs.lock().unwrap();
                let now = docs.get(&name).map_or(0, |d| d.0);
                if want != Some(now) {
                    let err = json!({"jsonrpc": "2.0", "id": req["id"], "error": {"code": -32000,
                        "message": format!("document {name:?} is at version {now}"), "data": {"kind": "conflict"}}});
                    writer.write_all(format!("{err}\n").as_bytes()).unwrap();
                    continue;
                }
                docs.insert(name, (now + 1, req["params"]["value"].clone()));
                json!({"version": now + 1})
            }
            "templates.list" => json!({"templates": [
                {"name": "reviewer", "description": "Review the diff", "command": "claude"},
                {"name": "broken", "description": "", "command": "x", "error": "bad file"},
            ]}),
            "terminal.run" => {
                shared.runs.lock().unwrap().push(req["params"].clone());
                json!({"address": "t9", "argv": req["params"]["argv"], "cwd": req["params"]["cwd"]})
            }
            "terminal.put" => {
                shared.puts.lock().unwrap().push(req["params"].clone());
                let name = req["params"]["name"].as_str().unwrap_or_default();
                json!({"path": format!("/files/t1/{name}"), "bytes": 3})
            }
            "terminal.send" => {
                shared.sends.lock().unwrap().push(req["params"].clone());
                json!({})
            }
            "terminal.interrupt" => json!({}),
            "terminal.label" => {
                shared.labels.lock().unwrap().push(req["params"].clone());
                json!({})
            }
            "terminal.kill" => {
                shared.kills.lock().unwrap().push(req["params"].clone());
                if let Some((kind, message)) = shared.kill_error.lock().unwrap().clone() {
                    let err = json!({"jsonrpc": "2.0", "id": req["id"], "error": {"code": -32000, "message": message, "data": {"kind": kind}}});
                    writer.write_all(format!("{err}\n").as_bytes()).unwrap();
                    continue;
                }
                json!({})
            }
            "terminal.keys" => {
                shared.keys.lock().unwrap().push(req["params"].clone());
                let enter = req["params"]["keys"]
                    .as_array()
                    .is_some_and(|k| k.iter().any(|k| k == "enter"));
                if enter && shared.enter_fails.load(std::sync::atomic::Ordering::SeqCst) {
                    let err = json!({"jsonrpc": "2.0", "id": req["id"], "error": {"code": -32000, "message": "keys failed", "data": {"kind": "io"}}});
                    writer.write_all(format!("{err}\n").as_bytes()).unwrap();
                    continue;
                }
                json!({})
            }
            "terminal.read" => {
                shared.reads.lock().unwrap().push((
                    req["params"]["terminal"].as_str().unwrap_or("").to_string(),
                    req["params"]["lines"].as_u64().unwrap_or(0),
                ));
                while shared.hold_reads.load(std::sync::atomic::Ordering::SeqCst) {
                    std::thread::yield_now();
                }
                if let Some(bytes) = shared.push_on_read.lock().unwrap().take() {
                    push_frame_to(&shared, 0, &bytes);
                    wait_viewer_drained(&shared);
                }
                if shared.read_fails.load(std::sync::atomic::Ordering::SeqCst) {
                    let err = json!({"jsonrpc": "2.0", "id": req["id"], "error": {"code": -32000, "message": "read failed", "data": {"kind": "io"}}});
                    writer.write_all(format!("{err}\n").as_bytes()).unwrap();
                    continue;
                }
                let mut screens = shared.screens.lock().unwrap();
                let text = if screens.len() > 1 {
                    screens.pop_front()
                } else {
                    screens.front().cloned()
                };
                if text.as_deref() == Some(READ_FAILS) {
                    let err = json!({"jsonrpc": "2.0", "id": req["id"], "error": {"code": -32000, "message": "read failed"}});
                    writer.write_all(format!("{err}\n").as_bytes()).unwrap();
                    continue;
                }
                json!({"text": text.unwrap_or_default(), "complete": true})
            }
            other => {
                let err = json!({"jsonrpc": "2.0", "id": req["id"], "error": {"code": -32601, "message": other}});
                writer.write_all(format!("{err}\n").as_bytes()).unwrap();
                continue;
            }
        };
        let reply = json!({"jsonrpc": "2.0", "id": req["id"], "result": result});
        writer.write_all(format!("{reply}\n").as_bytes()).unwrap();
    }
}

pub struct Phone {
    pub child: Child,
    pub stdin: Option<ChildStdin>,
    lines: Receiver<Value>,
    /// While set, nothing is read from pocketd's stdout: a phone on a dead radio.
    stalled: Arc<(Mutex<bool>, std::sync::Condvar)>,
    pub backlog: VecDeque<Value>,
    next_id: u64,
}

impl Phone {
    pub fn start(home: &Path, socket: &Path) -> Phone {
        Phone::start_with(home, socket, &[])
    }

    /// With extra environment, such as the login shell pocketd starts agents through.
    pub fn start_with(home: &Path, socket: &Path, env: &[(&str, &str)]) -> Phone {
        Phone::start_serve(home, socket, &[], env)
    }

    /// As [`Phone::start_with`], with arguments after `serve` (`--backend tmux`).
    pub fn start_serve(home: &Path, socket: &Path, args: &[&str], env: &[(&str, &str)]) -> Phone {
        let mut child = Command::new(env!("CARGO_BIN_EXE_pocketd"))
            .arg("serve")
            .args(args)
            .env("POCKET_HC_SOCKET", socket)
            .env("HOME", home)
            // No real processes: a test's fake pids never match one on this machine.
            .env("POCKET_PROC_ROOT", home.join("no-proc"))
            .envs(env.iter().copied())
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        let stdout = child.stdout.take().unwrap();
        let (tx, lines) = channel();
        let stalled = Arc::new((Mutex::new(false), std::sync::Condvar::new()));
        let gate = stalled.clone();
        thread::spawn(move || {
            for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                let (flag, cv) = &*gate;
                let _held = cv
                    .wait_while(flag.lock().unwrap(), |stalled| *stalled)
                    .unwrap();
                if tx.send(serde_json::from_str(&line).unwrap()).is_err() {
                    break;
                }
            }
        });
        let stdin = child.stdin.take();
        Phone {
            child,
            stdin,
            lines,
            stalled,
            backlog: VecDeque::new(),
            next_id: 1,
        }
    }

    /// Stop reading pocketd's output (what is already read stays), or start again.
    pub fn stall(&self, on: bool) {
        let (flag, cv) = &*self.stalled;
        *flag.lock().unwrap() = on;
        cv.notify_all();
    }

    fn recv(&mut self) -> Value {
        match self.lines.recv_timeout(WAIT) {
            Ok(v) => v,
            Err(RecvTimeoutError::Timeout) => panic!("nothing from pocketd within {WAIT:?}"),
            Err(RecvTimeoutError::Disconnected) => panic!("pocketd closed its output"),
        }
    }

    /// The full response (result or error) to a request; notifications met on the way are kept.
    pub fn call(&mut self, method: &str, params: Value) -> Value {
        let id = self.next_id;
        self.next_id += 1;
        let line = format!(
            "{}\n",
            json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params})
        );
        self.stdin
            .as_mut()
            .unwrap()
            .write_all(line.as_bytes())
            .unwrap();
        loop {
            let v = self.recv();
            if v["id"] == json!(id) {
                return v;
            }
            self.backlog.push_back(v);
        }
    }

    /// Send a request without waiting for its answer; returns its id for [`Phone::response`].
    pub fn send(&mut self, method: &str, params: Value) -> u64 {
        let id = self.next_id;
        self.next_id += 1;
        let line = format!(
            "{}\n",
            json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params})
        );
        self.stdin
            .as_mut()
            .unwrap()
            .write_all(line.as_bytes())
            .unwrap();
        id
    }

    /// The next message that arrives, in order, whatever it is.
    pub fn next_message(&mut self) -> Value {
        self.backlog.pop_front().unwrap_or_else(|| self.recv())
    }

    /// The next notification named `method`, whether it already arrived or is still coming.
    pub fn notification(&mut self, method: &str) -> Value {
        if let Some(i) = self.backlog.iter().position(|v| v["method"] == method) {
            return self.backlog.remove(i).unwrap();
        }
        loop {
            let v = self.recv();
            if v["method"] == method {
                return v;
            }
            self.backlog.push_back(v);
        }
    }

    pub fn hello(&mut self) -> Value {
        self.call("hello", json!({"app_version": VERSION}))
    }
}

impl Drop for Phone {
    fn drop(&mut self) {
        self.stdin.take();
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

pub fn claude_terminal(address: &str, cwd: &str, state: &str) -> Value {
    json!({
        "address": address, "argv": ["/bin/claude"], "cwd": cwd, "created_ms": 1_796_816_000_000u64,
        "state": "live", "status": {"state": state, "app": "claude-code", "kind": if state == "blocked" { json!("permission") } else { Value::Null }, "msg": "Working on it"},
        "status_ms": 1_796_816_100_000u64,
        "foreground": {"pid": 1, "name": "claude", "argv": ["claude"], "cwd": cwd}
    })
}

/// A Claude session log for `cwd` under `home`, starting after the terminal was created.
pub fn claude_log(home: &Path, cwd: &str, lines: &[&str]) -> PathBuf {
    let slug: String = cwd
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
        .collect();
    let dir = home.join(".claude/projects").join(slug);
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("session.jsonl");
    std::fs::write(
        &path,
        lines.iter().map(|l| format!("{l}\n")).collect::<String>(),
    )
    .unwrap();
    path
}

pub fn user_line(uuid: &str, text: &str) -> String {
    json!({"type": "user", "uuid": uuid, "timestamp": "2026-12-09T11:34:00.000Z", "message": {"role": "user", "content": text}}).to_string()
}

pub fn append(path: &Path, line: &str) {
    let mut f = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(path)
        .unwrap();
    f.write_all(format!("{line}\n").as_bytes()).unwrap();
}

pub fn texts(events: &Value) -> Vec<String> {
    events
        .as_array()
        .unwrap()
        .iter()
        .map(|e| e["text"].as_str().unwrap().to_string())
        .collect()
}

/// A captured screen from `fixtures/`.
pub fn fixture_screen(rel: &str) -> String {
    std::fs::read_to_string(format!(
        "{}/../../../fixtures/{rel}",
        env!("CARGO_MANIFEST_DIR")
    ))
    .unwrap()
}

pub fn agy_terminal(address: &str, cwd: &str, state: &str) -> Value {
    json!({
        "address": address, "argv": ["agy"], "cwd": cwd, "created_ms": 1_796_816_000_000u64,
        "state": "live", "status": {"state": state, "app": "antigravity"},
        "status_ms": 1_796_816_100_000u64,
        "foreground": {"pid": 1, "name": "agy", "argv": ["agy"], "cwd": cwd}
    })
}

/// An Antigravity conversation for `cwd` under `home`, begun after the terminal was created.
pub fn agy_log(home: &Path, cwd: &str, lines: &[&str]) -> PathBuf {
    let id = "11111111-2222-3333-4444-555555555555";
    let root = home.join(".gemini/antigravity-cli");
    let dir = root.join("brain").join(id).join(".system_generated/logs");
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(
        root.join("history.jsonl"),
        format!(
            "{}\n",
            json!({"workspace": cwd, "conversationId": id, "timestamp": 1_796_816_050_000u64})
        ),
    )
    .unwrap();
    let path = dir.join("transcript.jsonl");
    std::fs::write(
        &path,
        lines.iter().map(|l| format!("{l}\n")).collect::<String>(),
    )
    .unwrap();
    path
}
