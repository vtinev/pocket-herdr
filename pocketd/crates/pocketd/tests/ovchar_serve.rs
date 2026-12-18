//! `serve --backend ovchar`: the supervisor's sessions served as agents, through the real
//! `pocketd serve` over stdio and a real supervisor in a private runtime directory.
//!
//! Every supervisor here was started by this test: by `Command` (its `Child` kept) or by
//! `supervisor.start`, whose pid the test takes from the supervisor's own `hello` and checks
//! against `/proc` before stopping it. Sessions are stopped through the supervisor.

mod common;
use common::*;
use serde_json::{json, Value};
use std::io::{Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::UnixStream;
use std::path::Path;
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

const POLL: Duration = Duration::from_millis(10);

fn until<T>(what: &str, mut f: impl FnMut() -> Option<T>) -> T {
    let deadline = Instant::now() + WAIT;
    loop {
        if let Some(v) = f() {
            return v;
        }
        assert!(Instant::now() < deadline, "timed out waiting for {what}");
        std::thread::sleep(POLL);
    }
}

fn private_dir() -> tempfile::TempDir {
    let d = tempfile::Builder::new().prefix("pdd-sa").tempdir().unwrap();
    std::fs::set_permissions(d.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
    d
}

/// The supervisor's own wire, as a test client.
fn sv_call(dir: &Path, req: Value) -> Option<Value> {
    let mut s = UnixStream::connect(dir.join("supervisor.sock")).ok()?;
    s.set_read_timeout(Some(WAIT)).ok()?;
    let mut send = |v: &Value| {
        let body = serde_json::to_vec(v).unwrap();
        s.write_all(&(body.len() as u32).to_be_bytes()).unwrap();
        s.write_all(&body).unwrap();
        let mut len = [0u8; 4];
        s.read_exact(&mut len).ok()?;
        let mut body = vec![0u8; u32::from_be_bytes(len) as usize];
        s.read_exact(&mut body).ok()?;
        serde_json::from_slice::<Value>(&body).ok()
    };
    let hello = send(&json!({"op": "hello", "version": 1}))?;
    if req["op"] == "hello" {
        return Some(hello);
    }
    send(&req)
}

fn output(dir: &Path, id: &str) -> String {
    let r = sv_call(dir, json!({"op": "read", "id": id})).unwrap();
    let bytes: Vec<u8> = serde_json::from_value(r["bytes"].clone()).unwrap_or_default();
    String::from_utf8_lossy(&bytes).into_owned()
}

/// A supervisor this test started, killed and reaped by its own `Child`.
struct Owned(Child);

impl Owned {
    fn start(dir: &Path) -> Owned {
        let child = Command::new(env!("CARGO_BIN_EXE_pocketd"))
            .arg("supervisor")
            .arg("--runtime-dir")
            .arg(dir)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::inherit())
            .spawn()
            .unwrap();
        let pid = child.id();
        until("the supervisor to answer", || {
            let h = sv_call(dir, json!({"op": "hello"}))?;
            (h["pid"] == pid).then_some(())
        });
        Owned(child)
    }

    fn crash(mut self) {
        self.0.kill().unwrap();
        self.0.wait().unwrap();
    }
}

impl Drop for Owned {
    fn drop(&mut self) {
        if let Ok(None) = self.0.try_wait() {
            let _ = self.0.kill();
            let _ = self.0.wait();
        }
    }
}

/// Stops every running session through the supervisor, then the detached supervisor that
/// `supervisor.start` began for this test: its pid from its own `hello`, checked in `/proc`
/// to be `pocketd supervisor` for this directory before it is signalled.
fn stop_detached(dir: &Path) {
    let Some(list) = sv_call(dir, json!({"op": "list"})) else {
        return;
    };
    for s in list["sessions"].as_array().into_iter().flatten() {
        if s["state"] == "running" {
            sv_call(dir, json!({"op": "stop", "id": s["id"]}));
        }
    }
    let pid = sv_call(dir, json!({"op": "hello"})).unwrap()["pid"]
        .as_i64()
        .unwrap() as i32;
    let cmdline = std::fs::read(format!("/proc/{pid}/cmdline")).unwrap();
    let cmdline = String::from_utf8_lossy(&cmdline);
    assert!(
        cmdline.contains("supervisor") && cmdline.contains(&*dir.to_string_lossy()),
        "pid {pid} is not this test's supervisor: {cmdline}"
    );
    // SAFETY: kill has no memory preconditions; the pid was checked just above.
    unsafe { libc::kill(pid, libc::SIGTERM) };
    until("the supervisor to stop", || {
        (!Path::new(&format!("/proc/{pid}")).exists()
            || std::fs::read_to_string(format!("/proc/{pid}/stat"))
                .is_ok_and(|s| s.contains(") Z ")))
        .then_some(())
    });
}

fn phone(home: &Path, dir: &Path) -> Phone {
    Phone::start_serve(
        home,
        &home.join("no-hc.sock"),
        &["--backend", "ovchar"],
        &[
            ("POCKET_SUPERVISOR_DIR", dir.to_str().unwrap()),
            ("SHELL", "/bin/sh"),
        ],
    )
}

fn agent<'a>(agents: &'a Value, t: &str) -> Option<&'a Value> {
    agents.as_array()?.iter().find(|a| a["terminal"] == t)
}

#[test]
fn down_until_started_then_a_shell_runs_types_and_ends() {
    let home = tempfile::tempdir().unwrap();
    let dir = private_dir();
    let work = home.path().join("work");
    std::fs::create_dir(&work).unwrap();
    let mut p = phone(home.path(), dir.path());

    let h = p.hello();
    assert_eq!(h["result"]["backend"], "ovchar");
    assert_eq!(h["result"]["down"], json!(["ovchar"]));
    assert_eq!(
        h["result"]["launch"],
        Value::Null,
        "nothing starts it but the phone"
    );
    assert_eq!(h["result"]["experimental"], true);
    assert!(!dir.path().join("supervisor.sock").exists());
    assert_eq!(
        p.call("agents.subscribe", json!({}))["result"]["agents"],
        json!([])
    );

    let r = p.call("supervisor.start", json!({}));
    assert_eq!(r["result"]["started"], true, "{r}");
    let again = p.call("supervisor.start", json!({}));
    assert_eq!(again["result"]["started"], false, "one already runs");

    let r = p.call(
        "agent.start",
        json!({"cwd": work.to_str().unwrap(), "kind": "shell"}),
    );
    let t = r["result"]["terminal"]
        .as_str()
        .expect("a terminal")
        .to_string();
    assert!(t.starts_with("ov-g1-"), "{t}");
    let id = t.strip_prefix("ov-").unwrap().to_string();

    let listed = p.call("agents.subscribe", json!({}));
    let a = agent(&listed["result"]["agents"], &t).expect("listed");
    assert_eq!(a["kind"], "shell");
    assert_eq!(a["cwd"], work.to_str().unwrap());
    assert_eq!(a["backend"], "ovchar");
    assert!(a["capabilities"]
        .as_array()
        .unwrap()
        .contains(&json!("screen")));
    assert_eq!(a["unavailable_reasons"], Value::Null);

    let typed = p.call(
        "agent.type",
        json!({"terminal": t, "text": "echo pdd-typed"}),
    );
    assert_eq!(typed["result"], json!({}), "{typed}");
    until("the typed text in the session's output", || {
        output(dir.path(), &id)
            .contains("echo pdd-typed")
            .then_some(())
    });

    // The screen as a terminal draws it: the line typed, then, after Enter, what it printed.
    let keys = p.call("agent.keys", json!({"terminal": t, "keys": ["enter"]}));
    assert_eq!(keys["result"], json!({}), "{keys}");
    let deadline = Instant::now() + WAIT;
    let text = loop {
        let r = p.call("screen.read", json!({"terminal": t}));
        if let Some(text) = r["result"]["text"].as_str() {
            // After a prompt when the shell starts after the typing (`$ pdd-typed`).
            if text
                .lines()
                .any(|l| l.ends_with("pdd-typed") && !l.contains("echo"))
            {
                break text.to_string();
            }
        }
        // Say what the screen and the session held, to tell a slow shell from a wrong one.
        assert!(
            Instant::now() < deadline,
            "timed out waiting for the command's output on the screen: {r}\noutput: {:?}",
            output(dir.path(), &id)
        );
        std::thread::sleep(POLL);
    };
    assert!(text.contains("echo pdd-typed"), "{text}");

    let screen = p.call("screen.subscribe", json!({"terminal": t}));
    assert_eq!(screen["result"]["cols"], 80, "{screen}");
    assert_eq!(screen["result"]["rows"], 24);
    let data = p.notification("screen.data");
    assert_eq!(data["params"]["sub"], screen["result"]["sub"]);
    assert!(p.notification("screen.hash")["params"]["hash"].is_string());

    let ended = p.call("agent.end", json!({"terminal": t}));
    assert_eq!(ended["result"], json!({}), "{ended}");
    let list = sv_call(dir.path(), json!({"op": "list"})).unwrap();
    assert_eq!(list["sessions"][0]["state"], "exited");
    let again = p.call("agent.end", json!({"terminal": t}));
    assert_eq!(
        again["error"]["code"], -32040,
        "an ended session is not stopped twice"
    );

    drop(p);
    stop_detached(dir.path());
}

#[test]
fn after_a_crash_a_session_is_lost_and_nothing_reaches_it() {
    let home = tempfile::tempdir().unwrap();
    let dir = private_dir();
    let first = Owned::start(dir.path());
    let mut p = phone(home.path(), dir.path());
    let h = p.hello();
    assert_eq!(h["result"]["down"], json!([]));
    assert_eq!(h["result"]["launch"], "ovchar");
    let r = p.call(
        "agent.start",
        json!({"cwd": home.path().to_str().unwrap(), "kind": "shell"}),
    );
    let t = r["result"]["terminal"]
        .as_str()
        .expect("a terminal")
        .to_string();

    let sub = p.call("agents.subscribe", json!({}));
    assert_eq!(sub["result"]["down"], json!([]));
    first.crash();
    // The phone hears that Ovchar is down, even with nothing else changed.
    until("ovchar reported down", || {
        let changed = p.notification("agents.changed");
        (changed["params"]["down"] == json!(["ovchar"])).then_some(())
    });
    let second = Owned::start(dir.path());

    // The next look at the supervisor (on a timer while the list is watched) finds it lost.
    let a = until("the session listed as ended", || {
        let changed = p.notification("agents.changed");
        assert!(changed["params"]["down"].is_array(), "{changed}");
        agent(&changed["params"]["upsert"], &t).cloned()
    });
    assert_eq!(a["phase"], "done");
    for (method, params) in [
        ("agent.type", json!({"terminal": t, "text": "echo no"})),
        ("agent.end", json!({"terminal": t})),
    ] {
        let r = p.call(method, params);
        assert_eq!(r["error"]["code"], -32052, "{method}: {r}");
        assert_eq!(r["error"]["data"]["kind"], "lost", "{method}");
    }
    drop(p);
    drop(second);
}

#[test]
fn other_backends_refuse_the_supervisor() {
    let home = tempfile::tempdir().unwrap();
    let dir = private_dir();
    let mut p = Phone::start_serve(
        home.path(),
        &home.path().join("no-hc.sock"),
        &["--backend", "tmux"],
        &[
            ("POCKET_SUPERVISOR_DIR", dir.path().to_str().unwrap()),
            ("POCKET_TMUX", "/nonexistent/tmux"),
        ],
    );
    let h = p.hello();
    assert_eq!(h["result"]["experimental"], false);
    let r = p.call("supervisor.start", json!({}));
    assert_eq!(r["error"]["code"], -32602);
    assert!(!dir.path().join("supervisor.sock").exists());
}
