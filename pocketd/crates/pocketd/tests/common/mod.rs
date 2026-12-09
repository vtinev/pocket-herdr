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
pub const VERSION: &str = env!("CARGO_PKG_VERSION");

#[derive(Default)]
struct Shared {
    terminals: Mutex<Vec<Value>>,
    subscribers: Mutex<Vec<UnixStream>>,
    /// What `terminal.read` returns, in order; the last one repeats.
    screens: Mutex<VecDeque<String>>,
    /// The params of every `terminal.keys` call.
    keys: Mutex<Vec<Value>>,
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

    /// The screens `terminal.read` returns, one per call; the last repeats.
    pub fn set_screens(&self, screens: &[&str]) {
        *self.shared.screens.lock().unwrap() = screens.iter().map(|s| s.to_string()).collect();
    }

    pub fn keys_sent(&self) -> Vec<Value> {
        self.shared.keys.lock().unwrap().clone()
    }
}

fn serve_hc(conn: UnixStream, shared: Arc<Shared>) {
    let mut writer = conn.try_clone().unwrap();
    for line in BufReader::new(conn).lines().map_while(Result::ok) {
        let req: Value = serde_json::from_str(&line).unwrap();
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
            "terminal.list" => json!({"terminals": *shared.terminals.lock().unwrap()}),
            "terminal.send" | "terminal.interrupt" => json!({}),
            "terminal.keys" => {
                shared.keys.lock().unwrap().push(req["params"].clone());
                json!({})
            }
            "terminal.read" => {
                let mut screens = shared.screens.lock().unwrap();
                let text = if screens.len() > 1 {
                    screens.pop_front()
                } else {
                    screens.front().cloned()
                };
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
    backlog: VecDeque<Value>,
    next_id: u64,
}

impl Phone {
    pub fn start(home: &Path, socket: &Path) -> Phone {
        let mut child = Command::new(env!("CARGO_BIN_EXE_pocketd"))
            .arg("serve")
            .env("POCKET_HC_SOCKET", socket)
            .env("HOME", home)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        let stdout = child.stdout.take().unwrap();
        let (tx, lines) = channel();
        thread::spawn(move || {
            for line in BufReader::new(stdout).lines().map_while(Result::ok) {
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
            backlog: VecDeque::new(),
            next_id: 1,
        }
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
    let mut f = std::fs::OpenOptions::new().append(true).open(path).unwrap();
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
