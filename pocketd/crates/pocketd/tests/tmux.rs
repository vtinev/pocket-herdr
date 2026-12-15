//! tmux as a backend, from the outside: `pocketd backends` with fake `hc` and `tmux`
//! binaries on a temporary `PATH`, and (only with `POCKET_TEST_TMUX=1`) a real tmux on a
//! private socket.

mod common;

use common::*;
use serde_json::{json, Value};
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command;

/// An executable `name` in `dir` running `body` with `sh`. It is run once before it is
/// returned, until the kernel lets it run: while another test's child still holds the file
/// open for writing, running it fails with "Text file busy" (error 26).
fn fake_bin(dir: &Path, name: &str, body: &str) {
    fs::create_dir_all(dir).unwrap();
    let path = dir.join(name);
    let script = format!("#!/bin/sh\n[ -n \"$FAKE_PROBE\" ] && exit 0\n{body}\n");
    fs::write(&path, script).unwrap();
    fs::set_permissions(&path, fs::Permissions::from_mode(0o755)).unwrap();
    loop {
        match Command::new(&path).env("FAKE_PROBE", "1").status() {
            Err(e) if e.raw_os_error() == Some(26) => std::thread::yield_now(),
            other => break assert!(other.unwrap().success()),
        }
    }
}

/// A fake tmux 3.5a in `dir` that writes each call's arguments to `dir/tmux.log`;
/// `list_sessions` is the shell code run for `list-sessions`.
fn fake_tmux(dir: &Path, list_sessions: &str) {
    let log = dir.join("tmux.log");
    fake_bin(
        dir,
        "tmux",
        &format!(
            "printf '%s\\n' \"$*\" >> '{}'
case \"$1\" in
  -V) echo 'tmux 3.5a' ;;
  list-sessions) {list_sessions} ;;
  *) echo \"unexpected: $*\" >&2; exit 1 ;;
esac",
            log.display()
        ),
    );
}

const SERVER: &str = "echo 'pocket: 1 windows (created Tue Dec 15 10:00:00 2026)'";
const NO_SERVER: &str = "echo 'no server running on /tmp/tmux-1000/default' >&2; exit 1";

/// Every call the fake tmux in `dir` got, one line of arguments each.
fn tmux_calls(dir: &Path) -> Vec<String> {
    fs::read_to_string(dir.join("tmux.log"))
        .unwrap_or_default()
        .lines()
        .map(str::to_string)
        .collect()
}

/// `pocketd backends` with only `bin` on `PATH`, `home` as `HOME` and `socket` as
/// herdr-core's socket; its one line of output, parsed.
fn backends(bin: &Path, home: &Path, socket: &Path, env: &[(&str, &str)]) -> Value {
    let out = Command::new(env!("CARGO_BIN_EXE_pocketd"))
        .arg("backends")
        .env_clear()
        .env("PATH", bin)
        .env("HOME", home)
        .env("POCKET_HC_SOCKET", socket)
        .envs(env.iter().copied())
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    let text = String::from_utf8(out.stdout).unwrap();
    assert_eq!(text.lines().count(), 1, "{text:?}");
    assert!(text.ends_with('\n'), "{text:?}");
    serde_json::from_str(&text).unwrap()
}

fn none() -> Value {
    json!({"installed": false, "server": false, "version": null})
}

#[test]
fn neither_backend_is_found() {
    let dir = tempfile::tempdir().unwrap();
    let bin = dir.path().join("bin");
    fs::create_dir_all(&bin).unwrap();
    let found = backends(&bin, dir.path(), &dir.path().join("none.sock"), &[]);
    assert_eq!(
        found,
        json!({"hc": {"installed": false, "running": false}, "tmux": none()})
    );
}

#[test]
fn herdr_core_alone_is_found_installed_and_running() {
    let dir = tempfile::tempdir().unwrap();
    let bin = dir.path().join("bin");
    fake_bin(&bin, "hc", "exit 0");
    let hc = FakeHc::start(dir.path(), vec![]);
    let found = backends(&bin, dir.path(), &hc.path, &[]);
    assert_eq!(
        found,
        json!({"hc": {"installed": true, "running": true}, "tmux": none()})
    );
}

#[test]
fn herdr_core_in_its_install_folder_counts_without_running() {
    let dir = tempfile::tempdir().unwrap();
    let bin = dir.path().join("bin");
    fs::create_dir_all(&bin).unwrap();
    fake_bin(&dir.path().join(".local/bin"), "hc", "exit 0");
    let found = backends(&bin, dir.path(), &dir.path().join("none.sock"), &[]);
    assert_eq!(found["hc"], json!({"installed": true, "running": false}));
}

#[test]
fn tmux_alone_is_found_with_and_without_a_server() {
    let dir = tempfile::tempdir().unwrap();
    let bin = dir.path().join("bin");
    let socket = dir.path().join("none.sock");

    fake_tmux(&bin, NO_SERVER);
    let found = backends(&bin, dir.path(), &socket, &[]);
    assert_eq!(
        found,
        json!({"hc": {"installed": false, "running": false},
               "tmux": {"installed": true, "server": false, "version": "3.5a"}})
    );
    // Only these two questions: nothing that starts a server.
    assert_eq!(tmux_calls(&bin), ["-V", "list-sessions"]);

    fake_tmux(&bin, SERVER);
    let found = backends(&bin, dir.path(), &socket, &[]);
    assert_eq!(
        found["tmux"],
        json!({"installed": true, "server": true, "version": "3.5a"})
    );
    assert_eq!(
        tmux_calls(&bin),
        ["-V", "list-sessions", "-V", "list-sessions"]
    );
}

#[test]
fn both_backends_are_found() {
    let dir = tempfile::tempdir().unwrap();
    let bin = dir.path().join("bin");
    fake_bin(&bin, "hc", "exit 0");
    fake_tmux(&bin, SERVER);
    let hc = FakeHc::start(dir.path(), vec![]);
    let found = backends(&bin, dir.path(), &hc.path, &[]);
    assert_eq!(
        found,
        json!({"hc": {"installed": true, "running": true},
               "tmux": {"installed": true, "server": true, "version": "3.5a"}})
    );
    assert_eq!(tmux_calls(&bin), ["-V", "list-sessions"]);
}

#[test]
fn a_tmux_that_hangs_is_installed_without_a_version_or_a_server() {
    let dir = tempfile::tempdir().unwrap();
    let bin = dir.path().join("bin");
    let log = bin.join("tmux.log");
    fake_bin(
        &bin,
        "tmux",
        &format!(
            "printf '%s\\n' \"$*\" >> '{}'\nexec /bin/sleep 600",
            log.display()
        ),
    );
    let found = backends(
        &bin,
        dir.path(),
        &dir.path().join("none.sock"),
        &[("POCKET_TMUX_TIMEOUT_MS", "200")],
    );
    assert_eq!(
        found["tmux"],
        json!({"installed": true, "server": false, "version": null})
    );
    // `-V` did not answer: `list-sessions` is not asked.
    assert_eq!(tmux_calls(&bin), ["-V"]);
}

/// Real tmux tests run only with `POCKET_TEST_TMUX=1`, and fail when it is set and tmux
/// is missing.
fn real_tmux() -> bool {
    if std::env::var("POCKET_TEST_TMUX").as_deref() != Ok("1") {
        return false;
    }
    let ok = Command::new("tmux")
        .arg("-V")
        .output()
        .is_ok_and(|o| o.status.success());
    assert!(ok, "POCKET_TEST_TMUX=1 but tmux cannot be run");
    true
}

/// A tmux server of this test's own, on a socket under `tmpdir`; `kill-server` on that
/// socket when dropped. The person's own tmux server is never touched.
struct PrivateTmux {
    tmpdir: PathBuf,
}

impl PrivateTmux {
    fn tmux(&self, args: &[&str]) -> std::process::Output {
        Command::new("tmux")
            .args(["-f", "/dev/null"])
            .args(args)
            .env_remove("TMUX")
            .env("TMUX_TMPDIR", &self.tmpdir)
            .output()
            .unwrap()
    }
}

impl Drop for PrivateTmux {
    fn drop(&mut self) {
        let _ = self.tmux(&["kill-server"]);
    }
}

#[test]
fn a_real_tmux_is_found_and_no_server_is_started() {
    if !real_tmux() {
        return;
    }
    let dir = tempfile::tempdir().unwrap();
    let private = PrivateTmux {
        tmpdir: dir.path().join("tmux"),
    };
    fs::create_dir_all(&private.tmpdir).unwrap();
    let version = String::from_utf8(private.tmux(&["-V"]).stdout).unwrap();
    let version = version.trim().strip_prefix("tmux ").unwrap().to_string();
    let path = std::env::var("PATH").unwrap();
    let tmpdir = private.tmpdir.to_string_lossy().into_owned();
    let env = [("TMUX_TMPDIR", tmpdir.as_str())];
    let socket = dir.path().join("none.sock");

    let found = backends(Path::new(&path), dir.path(), &socket, &env);
    assert_eq!(
        found["tmux"],
        json!({"installed": true, "server": false, "version": version})
    );
    // Still no server: `list-sessions` did not start one.
    assert!(!private.tmux(&["list-sessions"]).status.success());

    let started = private.tmux(&["new-session", "-d", "-s", "pocket-test"]);
    assert!(started.status.success(), "{started:?}");
    let found = backends(Path::new(&path), dir.path(), &socket, &env);
    assert_eq!(found["tmux"]["server"], true);
}

/// `pocketd serve --backend <backend>` with a fake tmux that has no server (`POCKET_TMUX`)
/// and herdr-core's socket at `socket`; the fake logs its calls to `<dir>/bin/tmux.log`.
fn serve_with(dir: &Path, socket: &Path, backend: &str) -> Phone {
    let bin = dir.join("bin");
    fake_tmux(&bin, NO_SERVER);
    let tmux = bin.join("tmux").to_string_lossy().into_owned();
    Phone::start_serve(
        dir,
        socket,
        &["--backend", backend],
        &[("POCKET_TMUX", tmux.as_str())],
    )
}

#[test]
fn tmux_alone_says_hello_without_herdr_core() {
    let dir = tempfile::tempdir().unwrap();
    let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), "tmux");
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["error"]["code"], -32002, "{r}");

    let r = phone.hello();
    assert_eq!(r["result"]["backend"], "tmux", "{r}");
    assert_eq!(r["result"]["hc_version"], Value::Null);
    assert_eq!(r["result"]["launch"], Value::Null);
    assert_eq!(r["result"]["down"], json!([]));
    assert_eq!(r["result"]["pocketd_version"], VERSION);

    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["result"]["agents"], json!([]), "{r}");
    // A herdr-core terminal cannot be read: there is no herdr-core on this link.
    let r = phone.call("screen.read", json!({"terminal": "t1"}));
    assert_eq!(r["error"]["code"], -32030, "{r}");
    assert_eq!(r["error"]["message"], "herdr-core is not connected");
}

#[test]
fn both_without_herdr_core_says_hello_with_herdr_core_down() {
    let dir = tempfile::tempdir().unwrap();
    let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), "both");
    let r = phone.hello();
    assert_eq!(r["result"]["backend"], "both", "{r}");
    assert_eq!(r["result"]["down"], json!(["hc"]));
    assert_eq!(r["result"]["hc_version"], Value::Null);
    assert_eq!(r["result"]["launch"], Value::Null);
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["result"]["agents"], json!([]), "{r}");
    // A second hello still finds it down, and says so once.
    let r = phone.hello();
    assert_eq!(r["result"]["down"], json!(["hc"]), "{r}");
}

#[test]
fn both_with_herdr_core_serves_its_agents() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/a", "working")]);
    let mut phone = serve_with(dir.path(), &hc.path, "both");
    let r = phone.hello();
    assert_eq!(r["result"]["backend"], "both", "{r}");
    assert_eq!(r["result"]["down"], json!([]));
    assert_eq!(r["result"]["hc_version"], "0.1.23");
    assert_eq!(r["result"]["launch"], "hc");
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["result"]["agents"][0]["terminal"], "t1", "{r}");
}

#[test]
fn herdr_core_is_the_default_backend() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    let r = phone.hello();
    assert_eq!(r["result"]["backend"], "hc", "{r}");
    assert_eq!(r["result"]["launch"], "hc");
    assert_eq!(r["result"]["down"], json!([]));
    assert_eq!(r["result"]["hc_version"], "0.1.23");

    // Without herdr-core it fails at hello, as before.
    let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), "hc");
    let r = phone.hello();
    assert_eq!(r["error"]["code"], -32030, "{r}");
}

/// `pocketd serve --session <session> --backend <backend>` with stdin closed and no
/// `POCKET_HC_SOCKET`: whether it ran (and stopped at end of input) or refused to start.
fn serve_session(session: &str, backend: &str) -> bool {
    Command::new(env!("CARGO_BIN_EXE_pocketd"))
        .args(["serve", "--session", session, "--backend", backend])
        .stdin(std::process::Stdio::null())
        .env_remove("POCKET_HC_SOCKET")
        .output()
        .unwrap()
        .status
        .success()
}

#[test]
fn tmux_alone_never_looks_for_a_herdr_core_socket() {
    // An unsafe session name is refused only where herdr-core's socket is looked for.
    assert!(serve_session("a b", "tmux"));
    assert!(!serve_session("a b", "both"));
    assert!(!serve_session("a b", "hc"));
}

/// `UNSUPPORTED` for `capability`, as a tmux pane answers until its backend can do it.
fn assert_unsupported(r: &Value, capability: &str) {
    assert_eq!(r["error"]["code"], -32045, "{r}");
    assert_eq!(r["error"]["message"], "Not available for tmux yet", "{r}");
    assert_eq!(r["error"]["data"], json!({"capability": capability}), "{r}");
}

#[test]
fn a_tmux_pane_cannot_be_read_yet() {
    let dir = tempfile::tempdir().unwrap();
    for backend in ["tmux", "both"] {
        let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), backend);
        phone.hello();
        let r = phone.call("screen.read", json!({"terminal": "tmux-3"}));
        assert_unsupported(&r, "screen");
    }
    // A herdr-core terminal is still read from herdr-core.
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/a", "working")]);
    let mut phone = serve_with(dir.path(), &hc.path, "both");
    phone.hello();
    let r = phone.call("screen.read", json!({"terminal": "t1"}));
    assert!(r["result"]["text"].is_string(), "{r}");
    assert_eq!(hc.reads(), [("t1".to_string(), 0)]);
}

#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {
    let dir = tempfile::tempdir().unwrap();
    let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), "tmux");
    phone.hello();
    let r = phone.call("agent.interrupt", json!({"terminal": "tmux-3"}));
    assert_unsupported(&r, "interrupt");
    let r = phone.call("agent.end", json!({"terminal": "tmux-3"}));
    assert_unsupported(&r, "end");

    // With herdr-core too, its own terminals still stop and end there.
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/a", "working")]);
    let mut phone = serve_with(dir.path(), &hc.path, "both");
    phone.hello();
    let r = phone.call("agent.end", json!({"terminal": "tmux-3"}));
    assert_unsupported(&r, "end");
    let r = phone.call("agent.interrupt", json!({"terminal": "t1"}));
    assert_eq!(r["result"], json!({}), "{r}");
    assert!(hc.calls().iter().any(|c| c == "terminal.interrupt"));
    let r = phone.call("agent.end", json!({"terminal": "t1"}));
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(hc.kills(), vec![json!({"terminal": "t1"})]);
}
