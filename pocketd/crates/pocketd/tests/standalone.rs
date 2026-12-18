//! `pocketd supervisor`: sessions outlive their client, the supervisor guards itself, and a
//! crash reports ownership lost instead of adopting anything by PID.
//!
//! Every supervisor here is a process this test started (its `Child` is kept), in a private
//! runtime directory of its own. Children are stopped through the supervisor, or, for the one
//! deliberately orphaned, signalled through a pidfd taken while it was still ours.

use serde_json::{json, Value};
use std::io::{Read, Write};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

/// A limit for "this must happen"; awaited by polling, never slept for.
const WAIT: Duration = Duration::from_secs(20);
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
    let d = tempfile::Builder::new().prefix("pdd-sv").tempdir().unwrap();
    std::fs::set_permissions(d.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
    d
}

fn supervisor_cmd(dir: &Path) -> Command {
    let mut c = Command::new(env!("CARGO_BIN_EXE_pocketd"));
    c.arg("supervisor").arg("--runtime-dir").arg(dir);
    c
}

struct Supervisor {
    child: Child,
    sock: PathBuf,
}

impl Supervisor {
    fn start(dir: &Path) -> Supervisor {
        let child = supervisor_cmd(dir)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::inherit())
            .spawn()
            .unwrap();
        let mut s = Supervisor {
            child,
            sock: dir.join("supervisor.sock"),
        };
        let pid = s.child.id();
        until("the supervisor to answer", || {
            assert!(s.child.try_wait().unwrap().is_none(), "supervisor exited");
            let mut c = Client::connect(&s.sock).ok()?;
            let h = c.hello();
            (h["pid"] == pid).then_some(())
        });
        s
    }

    fn client(&self) -> Client {
        let mut c = Client::connect(&self.sock).unwrap();
        assert_eq!(c.hello()["ok"], true);
        c
    }

    /// Kills the supervisor this test started (by its own `Child`) and reaps it.
    fn crash(mut self) {
        self.child.kill().unwrap();
        self.child.wait().unwrap();
    }
}

impl Drop for Supervisor {
    fn drop(&mut self) {
        if let Ok(None) = self.child.try_wait() {
            let _ = self.child.kill();
            let _ = self.child.wait();
        }
    }
}

struct Client(UnixStream);

impl Client {
    fn connect(sock: &Path) -> std::io::Result<Client> {
        let s = UnixStream::connect(sock)?;
        s.set_read_timeout(Some(WAIT))?;
        Ok(Client(s))
    }

    fn send_raw(&mut self, body: &[u8]) {
        self.0
            .write_all(&(body.len() as u32).to_be_bytes())
            .unwrap();
        self.0.write_all(body).unwrap();
    }

    /// The next reply, or None once the supervisor closed the connection.
    fn recv(&mut self) -> Option<Value> {
        let mut len = [0u8; 4];
        self.0.read_exact(&mut len).ok()?;
        let mut body = vec![0u8; u32::from_be_bytes(len) as usize];
        self.0.read_exact(&mut body).ok()?;
        Some(serde_json::from_slice(&body).unwrap())
    }

    fn call(&mut self, req: Value) -> Value {
        self.send_raw(&serde_json::to_vec(&req).unwrap());
        self.recv().expect("a reply")
    }

    fn hello(&mut self) -> Value {
        self.call(json!({"op": "hello", "version": 1}))
    }

    fn launch(&mut self, label: &str, script: &str) -> Value {
        let r = self.call(json!({"op": "launch", "argv": ["sh", "-c", script],
                                 "cwd": "/", "label": label}));
        assert_eq!(r["ok"], true, "{r}");
        r
    }

    fn output(&mut self, id: &str) -> String {
        let r = self.call(json!({"op": "read", "id": id}));
        assert_eq!(r["ok"], true, "{r}");
        let bytes: Vec<u8> = serde_json::from_value(r["bytes"].clone()).unwrap();
        String::from_utf8_lossy(&bytes).into_owned()
    }

    fn await_output(&mut self, id: &str, needle: &str, times: usize) -> String {
        until(&format!("{needle:?} x{times} from {id}"), || {
            let out = self.output(id);
            (out.matches(needle).count() >= times).then_some(out)
        })
    }

    fn session(&mut self, id: &str) -> Option<Value> {
        let l = self.call(json!({"op": "list"}));
        l["sessions"]
            .as_array()
            .unwrap()
            .iter()
            .find(|s| s["id"] == id)
            .cloned()
    }

    fn stop(&mut self, id: &str) -> Value {
        let r = self.call(json!({"op": "stop", "id": id}));
        assert_eq!(r["ok"], true, "{r}");
        r
    }
}

#[test]
fn a_session_outlives_its_client_and_a_second_client_sees_it() {
    let dir = private_dir();
    let sv = Supervisor::start(dir.path());
    let (id, generation) = {
        let mut a = sv.client();
        let r = a.launch("scratch-reconnect", "echo ready; cat");
        a.await_output(r["id"].as_str().unwrap(), "ready", 1);
        let w = a.call(json!({"op": "write", "id": r["id"], "bytes": b"kept\n".to_vec()}));
        assert_eq!(w["ok"], true, "{w}");
        // The PTY echoes the line, then cat prints it again.
        a.await_output(r["id"].as_str().unwrap(), "kept", 2);
        (
            r["id"].as_str().unwrap().to_string(),
            r["generation"].clone(),
        )
    }; // first client disconnects here

    let mut b = sv.client();
    assert_eq!(b.hello()["generation"], generation);
    let s = b.session(&id).expect("the session is still listed");
    assert_eq!(s["generation"], generation);
    assert_eq!(s["state"], "running");
    assert_eq!(s["label"], "scratch-reconnect");
    let out = b.output(&id);
    assert!(
        out.contains("ready") && out.matches("kept").count() >= 2,
        "{out:?}"
    );

    let stopped = b.stop(&id);
    assert!(!stopped["exit"].is_null(), "{stopped}");
    assert_eq!(b.session(&id).unwrap()["state"], "exited");
}

#[test]
fn a_session_is_drawn_on_its_own_screen() {
    let dir = private_dir();
    let sv = Supervisor::start(dir.path());
    let mut c = sv.client();
    // Drawn over: what the screen shows is the second word, the cursor after it.
    let r = c.launch("scratch-screen", "printf 'first\\033[2J\\033[Hsecond'; cat");
    let id = r["id"].as_str().unwrap().to_string();
    let s = until("the redraw on the screen", || {
        let s = c.call(json!({"op": "screen", "id": id}));
        (s["text"] == "second").then_some(s)
    });
    assert_eq!(
        (s["cols"].clone(), s["rows"].clone()),
        (json!(80), json!(24))
    );
    assert_eq!((s["x"].clone(), s["y"].clone()), (json!(6), json!(0)));
    assert_eq!(s["formatted"].as_array().unwrap().len(), 24);
    let gone = c.call(json!({"op": "screen", "id": "g9-9"}));
    assert_eq!(gone["ok"], false);
    c.stop(&id);
}

#[test]
fn a_retried_launch_request_answers_the_session_it_started() {
    let dir = private_dir();
    let sv = Supervisor::start(dir.path());
    let mut c = sv.client();
    let launch = json!({"op": "launch", "argv": ["/bin/sh", "-c", "cat"], "cwd": "/",
                        "label": "scratch-retry", "request": "r-1"});
    let first = c.call(launch.clone());
    assert_eq!(first["ok"], true, "{first}");
    // The reply was lost: a new client asks again.
    let again = sv.client().call(launch);
    assert_eq!(again, first);
    let list = c.call(json!({"op": "list"}));
    let running: Vec<_> = list["sessions"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|s| s["label"] == "scratch-retry")
        .collect();
    assert_eq!(running.len(), 1, "{list}");
    let bad = c.call(json!({"op": "launch", "argv": ["/bin/true"], "cwd": "/",
                            "label": "x", "request": "r 1; id"}));
    assert_eq!(bad["ok"], false);
    c.stop(first["id"].as_str().unwrap());
}

#[test]
fn clients_that_come_and_go_leak_nothing() {
    let dir = private_dir();
    let sv = Supervisor::start(dir.path());
    let fds = |pid: u32| {
        std::fs::read_dir(format!("/proc/{pid}/fd"))
            .unwrap()
            .count()
    };
    let threads = |pid: u32| {
        std::fs::read_dir(format!("/proc/{pid}/task"))
            .unwrap()
            .count()
    };
    let pid = sv.child.id();
    sv.client().call(json!({"op": "list"}));
    let (fds0, threads0) = (fds(pid), threads(pid));
    // Over three times the 16 clients it takes at once: a leaked one would lock others out.
    for _ in 0..50 {
        let mut c = sv.client();
        assert_eq!(c.call(json!({"op": "list"}))["ok"], true);
    }
    until("each client's thread and socket to go", || {
        (fds(pid) <= fds0 && threads(pid) <= threads0).then_some(())
    });
}

#[test]
fn a_shared_or_unusable_runtime_dir_is_refused() {
    let d = private_dir();
    std::fs::set_permissions(d.path(), std::fs::Permissions::from_mode(0o755)).unwrap();
    let out = supervisor_cmd(d.path()).output().unwrap();
    assert!(!out.status.success());
    let err = String::from_utf8_lossy(&out.stderr);
    assert!(err.contains("not private"), "{err}");
    assert!(!d.path().join("supervisor.sock").exists());

    let parent = private_dir();
    let file = parent.path().join("a-file");
    std::fs::write(&file, "").unwrap();
    let out = supervisor_cmd(&file.join("rt")).output().unwrap();
    assert!(!out.status.success());
    assert!(String::from_utf8_lossy(&out.stderr).contains("runtime directory"));

    let out = supervisor_cmd(Path::new("relative/dir")).output().unwrap();
    assert!(!out.status.success());
    assert!(String::from_utf8_lossy(&out.stderr).contains("not absolute"));
}

#[test]
fn a_second_supervisor_for_the_same_dir_is_refused() {
    let dir = private_dir();
    let sv = Supervisor::start(dir.path());
    let out = supervisor_cmd(dir.path()).output().unwrap();
    assert_eq!(out.status.code(), Some(3));
    assert!(String::from_utf8_lossy(&out.stderr).contains("already running"));
    // The first one is untouched.
    let mut c = sv.client();
    assert_eq!(c.hello()["pid"], sv.child.id());
}

#[test]
fn bad_frames_and_versions_are_refused_without_disturbing_sessions() {
    let dir = private_dir();
    let sv = Supervisor::start(dir.path());
    let mut owner = sv.client();
    let id = owner.launch("scratch-frames", "echo ready; cat")["id"]
        .as_str()
        .unwrap()
        .to_string();
    owner.await_output(&id, "ready", 1);

    // Malformed JSON: an error, and the connection stays usable.
    let mut c = Client::connect(&sv.sock).unwrap();
    c.send_raw(b"{not json");
    let r = c.recv().unwrap();
    assert_eq!(r["ok"], false);
    assert!(r["error"].as_str().unwrap().contains("bad request"), "{r}");
    c.send_raw(br#"{"op":"frobnicate"}"#);
    assert_eq!(c.recv().unwrap()["ok"], false);
    assert_eq!(c.hello()["ok"], true);

    // Anything but hello first: refused and closed.
    let mut c = Client::connect(&sv.sock).unwrap();
    let r = c.call(json!({"op": "list"}));
    assert_eq!(r["error"], "hello first");
    assert!(c.recv().is_none());

    // Oversized: refused before reading the body, and closed.
    let mut c = Client::connect(&sv.sock).unwrap();
    c.0.write_all(&(16u32 * 1024 * 1024).to_be_bytes()).unwrap();
    let r = c.recv().unwrap();
    assert_eq!(r["error"], "frame too large");
    assert!(c.recv().is_none());

    // Wrong version: refused with what is supported, and closed.
    let mut c = Client::connect(&sv.sock).unwrap();
    let r = c.call(json!({"op": "hello", "version": 999}));
    assert_eq!(r["ok"], false);
    assert_eq!(r["supported"], 1);
    assert!(r["pid"].is_u64(), "{r}");
    assert!(c.recv().is_none());

    // Bad launches change nothing.
    let mut c = sv.client();
    for bad in [
        json!({"op": "launch", "argv": [], "cwd": "/", "label": "x"}),
        json!({"op": "launch", "argv": ["sh"], "cwd": "relative", "label": "x"}),
        json!({"op": "launch", "argv": ["sh"], "cwd": "/", "label": "a;b"}),
        json!({"op": "write", "id": id, "bytes": vec![b'x'; 5000]}),
    ] {
        assert_eq!(c.call(bad.clone())["ok"], false, "{bad}");
    }

    // The live session still answers, from a fresh client.
    let mut d = sv.client();
    assert_eq!(d.session(&id).unwrap()["state"], "running");
    let w = d.call(json!({"op": "write", "id": id, "bytes": b"still\n".to_vec()}));
    assert_eq!(w["ok"], true);
    d.await_output(&id, "still", 2);
    d.stop(&id);
    drop(owner);
}

fn pidfd_open(pid: u32) -> OwnedFd {
    // SAFETY: a plain syscall; the result is checked.
    let fd = unsafe { libc::syscall(libc::SYS_pidfd_open, pid as libc::pid_t, 0) };
    assert!(fd >= 0, "pidfd_open: {}", std::io::Error::last_os_error());
    // SAFETY: a fresh descriptor we now own.
    unsafe { OwnedFd::from_raw_fd(fd as i32) }
}

/// The process behind `pidfd` has exited.
fn exited(pidfd: &OwnedFd) -> bool {
    let mut p = libc::pollfd {
        fd: pidfd.as_raw_fd(),
        events: libc::POLLIN,
        revents: 0,
    };
    // SAFETY: one valid pollfd.
    unsafe { libc::poll(&mut p, 1, 0) == 1 }
}

#[test]
fn a_crash_reports_lost_ownership_and_never_adopts_the_orphan() {
    let dir = private_dir();
    let sv = Supervisor::start(dir.path());
    let mut c = sv.client();
    // Ignores the hangup the crash causes, so an orphan really is left behind.
    let r = c.launch("scratch-orphan", "trap '' HUP; echo ready; exec sleep 600");
    let id = r["id"].as_str().unwrap().to_string();
    let pid = r["pid"].as_u64().unwrap() as u32;
    c.await_output(&id, "ready", 1);
    // Still running, so unreaped: this pid is our child's, and the pidfd pins it.
    assert_eq!(c.session(&id).unwrap()["state"], "running");
    let orphan = pidfd_open(pid);
    drop(c);
    sv.crash();

    let sv = Supervisor::start(dir.path());
    let mut c = sv.client();
    assert_eq!(c.hello()["generation"], 2);
    assert!(
        !exited(&orphan),
        "the orphan should still be alive for this test"
    );
    let l = c.call(json!({"op": "list"}));
    let lost = l["lost"].as_array().unwrap();
    assert!(
        lost.iter().any(|s| s["id"] == id
            && s["generation"] == 1
            && s["state"] == "lost"
            && s["cwd"] == "/"),
        "{l}"
    );
    assert!(
        l["sessions"]
            .as_array()
            .unwrap()
            .iter()
            .all(|s| s["pid"] != pid && s["id"] != id),
        "{l}"
    );
    let r = c.call(json!({"op": "read", "id": id}));
    assert!(r["error"].as_str().unwrap().starts_with("lost"), "{r}");
    let r = c.call(json!({"op": "stop", "id": id}));
    assert!(r["error"].as_str().unwrap().starts_with("lost"), "{r}");
    assert!(
        !exited(&orphan),
        "stop on a lost id must not signal anything"
    );

    // Clean up the orphan we launched, through the pidfd taken while it was ours.
    // SAFETY: a plain syscall on our own pidfd.
    let rc = unsafe {
        libc::syscall(
            libc::SYS_pidfd_send_signal,
            orphan.as_raw_fd(),
            libc::SIGKILL,
            std::ptr::null::<libc::siginfo_t>(),
            0,
        )
    };
    assert_eq!(rc, 0);
    until("the orphan to exit", || exited(&orphan).then_some(()));
}

#[test]
fn detach_starts_a_supervisor_in_its_own_session() {
    let dir = private_dir();
    let out = supervisor_cmd(dir.path())
        .arg("--detach")
        .stdin(Stdio::null())
        .output()
        .unwrap();
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    let info: Value = serde_json::from_slice(&out.stdout).unwrap();
    let pid = info["pid"].as_u64().unwrap() as u32;
    // The pid answered hello on our socket before --detach returned, so it is ours.
    let daemon = pidfd_open(pid);
    let mut c = Client::connect(&dir.path().join("supervisor.sock")).unwrap();
    assert_eq!(c.hello()["pid"], pid);

    // Its own session and process group, nothing of ours on its stdio.
    let stat = std::fs::read_to_string(format!("/proc/{pid}/stat")).unwrap();
    let fields: Vec<&str> = stat
        .rsplit_once(')')
        .unwrap()
        .1
        .split_whitespace()
        .collect();
    assert_eq!(fields[2], pid.to_string(), "pgrp");
    assert_eq!(fields[3], pid.to_string(), "session");
    assert_eq!(
        std::fs::read_link(format!("/proc/{pid}/fd/0")).unwrap(),
        Path::new("/dev/null")
    );

    let id = c.launch("scratch-detach", "echo ready; cat")["id"]
        .as_str()
        .unwrap()
        .to_string();
    c.await_output(&id, "ready", 1);
    c.stop(&id);
    drop(c);

    // SAFETY: a plain syscall on our own pidfd.
    let rc = unsafe {
        libc::syscall(
            libc::SYS_pidfd_send_signal,
            daemon.as_raw_fd(),
            libc::SIGTERM,
            std::ptr::null::<libc::siginfo_t>(),
            0,
        )
    };
    assert_eq!(rc, 0);
    until("the detached supervisor to exit", || {
        exited(&daemon).then_some(())
    });
}
