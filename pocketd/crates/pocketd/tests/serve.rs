//! Drives the real `pocketd serve` binary over stdin/stdout against a fake herdr-core socket.

use serde_json::{json, Value};
use std::collections::VecDeque;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{channel, Receiver, RecvTimeoutError};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

/// A generous bound for "the event must arrive": it is awaited, never slept for.
const WAIT: Duration = Duration::from_secs(20);
const VERSION: &str = env!("CARGO_PKG_VERSION");

struct FakeHc {
    path: PathBuf,
    terminals: Arc<Mutex<Vec<Value>>>,
    subscribers: Arc<Mutex<Vec<UnixStream>>>,
}

impl FakeHc {
    fn start(dir: &Path, terminals: Vec<Value>) -> FakeHc {
        let path = dir.join("hc.sock");
        let listener = UnixListener::bind(&path).unwrap();
        let fake = FakeHc {
            path,
            terminals: Arc::new(Mutex::new(terminals)),
            subscribers: Arc::new(Mutex::new(Vec::new())),
        };
        let (terminals, subscribers) = (fake.terminals.clone(), fake.subscribers.clone());
        thread::spawn(move || {
            for conn in listener.incoming().flatten() {
                let (terminals, subscribers) = (terminals.clone(), subscribers.clone());
                thread::spawn(move || serve_hc(conn, terminals, subscribers));
            }
        });
        fake
    }

    /// Change what hc reports and tell every subscriber something happened.
    fn set_terminals(&self, terminals: Vec<Value>) {
        *self.terminals.lock().unwrap() = terminals;
        let line = format!(
            "{}\n",
            json!({"jsonrpc": "2.0", "method": "event", "params": {"seq": 2}})
        );
        for mut s in self.subscribers.lock().unwrap().iter() {
            let _ = s.write_all(line.as_bytes());
        }
    }
}

fn serve_hc(
    conn: UnixStream,
    terminals: Arc<Mutex<Vec<Value>>>,
    subscribers: Arc<Mutex<Vec<UnixStream>>>,
) {
    let mut writer = conn.try_clone().unwrap();
    for line in BufReader::new(conn).lines().map_while(Result::ok) {
        let req: Value = serde_json::from_str(&line).unwrap();
        let result = match req["method"].as_str().unwrap() {
            "hello" => {
                json!({"core": {"id": "x", "name": "host"}, "version": "0.1.23", "generation": 1})
            }
            "events.subscribe" => {
                subscribers
                    .lock()
                    .unwrap()
                    .push(writer.try_clone().unwrap());
                json!({"seq": 1, "terminals": *terminals.lock().unwrap()})
            }
            "terminal.list" => json!({"terminals": *terminals.lock().unwrap()}),
            "terminal.send" | "terminal.interrupt" => json!({}),
            "terminal.read" => json!({"text": "screen", "complete": true}),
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

struct Phone {
    child: Child,
    stdin: Option<ChildStdin>,
    lines: Receiver<Value>,
    backlog: VecDeque<Value>,
    next_id: u64,
}

impl Phone {
    fn start(home: &Path, socket: &Path) -> Phone {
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
    fn call(&mut self, method: &str, params: Value) -> Value {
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
    fn notification(&mut self, method: &str) -> Value {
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

    fn hello(&mut self) -> Value {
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

fn claude_terminal(address: &str, cwd: &str, state: &str) -> Value {
    json!({
        "address": address, "argv": ["/bin/claude"], "cwd": cwd, "created_ms": 1_796_816_000_000u64,
        "state": "live", "status": {"state": state, "app": "claude-code", "msg": "Working on it"},
        "status_ms": 1_796_816_100_000u64,
        "foreground": {"pid": 1, "name": "claude", "argv": ["claude"], "cwd": cwd}
    })
}

/// A Claude session log for `cwd` under `home`, starting after the terminal was created.
fn claude_log(home: &Path, cwd: &str, lines: &[&str]) -> PathBuf {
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

fn user_line(uuid: &str, text: &str) -> String {
    json!({"type": "user", "uuid": uuid, "timestamp": "2026-12-09T11:34:00.000Z", "message": {"role": "user", "content": text}}).to_string()
}

fn append(path: &Path, line: &str) {
    let mut f = std::fs::OpenOptions::new().append(true).open(path).unwrap();
    f.write_all(format!("{line}\n").as_bytes()).unwrap();
}

fn texts(events: &Value) -> Vec<String> {
    events
        .as_array()
        .unwrap()
        .iter()
        .map(|e| e["text"].as_str().unwrap().to_string())
        .collect()
}

#[test]
fn hello_reports_versions() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    let r = phone.hello();
    assert_eq!(r["result"]["pocketd_version"], VERSION);
    assert_eq!(r["result"]["hc_version"], "0.1.23");
    assert!(r["result"]["machine"].is_string());
    assert!(r["result"]["user"].is_string());
}

#[test]
fn hello_rejects_other_app_version() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    let r = phone.call("hello", json!({"app_version": "9.9.9"}));
    assert_eq!(r["error"]["code"], -32010);
    assert_eq!(r["error"]["data"]["pocketd_version"], VERSION);
}

#[test]
fn hello_reports_hc_not_running() {
    let dir = tempfile::tempdir().unwrap();
    let missing = dir.path().join("nothing.sock");
    let mut phone = Phone::start(dir.path(), &missing);
    let r = phone.hello();
    assert_eq!(r["error"]["code"], -32030);
    assert_eq!(
        r["error"]["data"]["socket"],
        missing.to_string_lossy().as_ref()
    );
}

#[test]
fn agents_subscribe_returns_snapshot_then_changes_only() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(
        dir.path(),
        vec![
            claude_terminal("t1", "/w/a", "working"),
            claude_terminal("t2", "/w/b", "working"),
        ],
    );
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let snap = phone.call("agents.subscribe", json!({}));
    let agents = snap["result"]["agents"].as_array().unwrap();
    assert_eq!(agents.len(), 2);
    assert_eq!(agents[0]["phase"], "working");

    // t1 now needs the person; t2 is unchanged and t3 is new.
    hc.set_terminals(vec![
        claude_terminal("t1", "/w/a", "blocked"),
        claude_terminal("t2", "/w/b", "working"),
        claude_terminal("t3", "/w/c", "idle"),
    ]);
    let changed = phone.notification("agents.changed");
    let upsert: Vec<(&str, &str)> = changed["params"]["upsert"]
        .as_array()
        .unwrap()
        .iter()
        .map(|a| {
            (
                a["terminal"].as_str().unwrap(),
                a["phase"].as_str().unwrap(),
            )
        })
        .collect();
    assert_eq!(upsert, [("t1", "needs_you"), ("t3", "idle")]);
    assert_eq!(changed["params"]["removed"], json!([]));

    // t2 goes away.
    hc.set_terminals(vec![
        claude_terminal("t1", "/w/a", "blocked"),
        claude_terminal("t3", "/w/c", "idle"),
    ]);
    let changed = phone.notification("agents.changed");
    assert_eq!(changed["params"]["upsert"], json!([]));
    assert_eq!(changed["params"]["removed"], json!(["t2"]));
}

#[test]
fn chat_subscribe_streams_appended_lines() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/chat";
    let log = claude_log(dir.path(), cwd, &[&user_line("u1", "first")]);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert_eq!(texts(&sub["result"]["events"]), ["first"]);
    assert_eq!(sub["result"]["has_older"], false);
    let sub_id = sub["result"]["sub"].clone();

    append(&log, &user_line("u2", "second"));
    let pushed = phone.notification("chat.events");
    assert_eq!(pushed["params"]["sub"], sub_id);
    assert_eq!(texts(&pushed["params"]["events"]), ["second"]);
    assert!(pushed["params"]["cursor"]["offset"].as_u64().unwrap() > 0);
}

#[test]
fn chat_subscribe_with_cursor_sends_only_newer() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/resume";
    let log = claude_log(
        dir.path(),
        cwd,
        &[&user_line("u1", "one"), &user_line("u2", "two")],
    );
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let first = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    let cursor = first["result"]["cursor"].clone();
    phone.call("chat.unsubscribe", json!({"sub": first["result"]["sub"]}));

    append(&log, &user_line("u3", "three"));
    let again = phone.call(
        "chat.subscribe",
        json!({"terminal": "t1", "cursor": cursor}),
    );
    assert_eq!(texts(&again["result"]["events"]), ["three"]);
}

#[test]
fn chat_older_pages_before_the_window() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/older";
    let lines: Vec<String> = (0..5)
        .map(|i| user_line(&format!("u{i}"), &format!("m{i}")))
        .collect();
    let refs: Vec<&str> = lines.iter().map(String::as_str).collect();
    claude_log(dir.path(), cwd, &refs);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1", "window": 2}));
    assert_eq!(texts(&sub["result"]["events"]), ["m3", "m4"]);
    assert_eq!(sub["result"]["has_older"], true);
    let before = sub["result"]["start"].clone();
    let older = phone.call(
        "chat.older",
        json!({"terminal": "t1", "before": before, "limit": 2}),
    );
    assert_eq!(texts(&older["result"]["events"]), ["m1", "m2"]);
    assert_eq!(older["result"]["has_older"], true);
}

#[test]
fn chat_subscribe_for_unknown_terminal_is_an_error() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let r = phone.call("chat.subscribe", json!({"terminal": "t404"}));
    assert_eq!(r["error"]["code"], -32040);
}

#[test]
fn requests_before_hello_are_refused() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["error"]["code"], -32002);
}

#[test]
fn exits_on_stdin_eof() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    phone.stdin.take();
    // Poll for the exit: the condition is awaited, never slept for as a duration.
    let deadline = Instant::now() + WAIT;
    let status = loop {
        if let Some(status) = phone.child.try_wait().unwrap() {
            break status;
        }
        assert!(
            Instant::now() < deadline,
            "pocketd kept running after stdin closed"
        );
        thread::yield_now();
    };
    assert!(status.success(), "{status:?}");
}
