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
        // A supervisor directory of the test's own, where none runs.
        .env("POCKET_SUPERVISOR_DIR", home.join("no-supervisor"))
        .envs(env.iter().copied())
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    let text = String::from_utf8(out.stdout).unwrap();
    assert_eq!(text.lines().count(), 1, "{text:?}");
    assert!(text.ends_with('\n'), "{text:?}");
    let mut found: Value = serde_json::from_str(&text).unwrap();
    // Whether a logout ends Ovchar's sessions is this host's own (`ovchar::logout`, unit
    // tested): checked for its shape here, then left out of the comparison.
    let ovchar = found["ovchar"].as_object_mut().unwrap();
    let logout = ovchar.remove("logout").unwrap();
    assert!(["keeps", "ends", "unknown"].contains(&logout.as_str().unwrap()));
    ovchar.remove("logout_reason");
    found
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
        json!({"hc": {"installed": false, "running": false}, "tmux": none(), "ovchar": {"running": false}})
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
        json!({"hc": {"installed": true, "running": true}, "tmux": none(), "ovchar": {"running": false}})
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
               "tmux": {"installed": true, "server": false, "version": "3.5a"},
               "ovchar": {"running": false}})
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
               "tmux": {"installed": true, "server": true, "version": "3.5a"},
               "ovchar": {"running": false}})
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

impl PrivateTmux {
    /// A private tmux folder `<dir>/tmux`, and a wrapper for pocketd at
    /// `<dir>/tmux/bin/tmux` that logs each call to `<dir>/tmux/calls.log`, drops `TMUX`
    /// (it names the person's own server) and sets `TMUX_TMPDIR`. `None` unless real tmux
    /// tests are asked for.
    fn start(dir: &Path) -> Option<PrivateTmux> {
        if !real_tmux() {
            return None;
        }
        let tmpdir = dir.join("tmux");
        fs::create_dir_all(&tmpdir).unwrap();
        let path = std::env::var_os("PATH").unwrap_or_default();
        let real = std::env::split_paths(&path)
            .map(|d| d.join("tmux"))
            .find(|p| p.is_file())
            .unwrap();
        fake_bin(
            &tmpdir.join("bin"),
            "tmux",
            &format!(
                "printf '%s\\n' \"$*\" >> '{t}/calls.log'\nunset TMUX\nTMUX_TMPDIR='{t}' exec '{r}' -f /dev/null \"$@\"",
                t = tmpdir.display(),
                r = real.display()
            ),
        );
        Some(PrivateTmux { tmpdir })
    }

    /// The wrapper pocketd runs as its tmux (`POCKET_TMUX`).
    fn wrapper(&self) -> String {
        self.tmpdir.join("bin/tmux").to_string_lossy().into_owned()
    }

    /// `tmux <args>` on the private server; its stdout. A failure fails the test.
    fn run(&self, args: &[&str]) -> String {
        let out = self.tmux(args);
        assert!(out.status.success(), "tmux {args:?}: {out:?}");
        String::from_utf8(out.stdout).unwrap()
    }

    /// Every call pocketd made through the wrapper, one line of arguments each.
    fn calls(&self) -> Vec<String> {
        fs::read_to_string(self.tmpdir.join("calls.log"))
            .unwrap_or_default()
            .lines()
            .map(str::to_string)
            .collect()
    }

    /// Waits until pane `pane` (`%n`) runs `program` as its argv[0]; its pid.
    fn wait_for(&self, pane: &str, program: &str) -> i32 {
        let pid: i32 = self
            .run(&["display-message", "-p", "-t", pane, "#{pane_pid}"])
            .trim()
            .parse()
            .unwrap();
        until(|| {
            fs::read(format!("/proc/{pid}/cmdline"))
                .is_ok_and(|c| c.split(|b| *b == 0).next() == Some(program.as_bytes()))
        });
        pid
    }

    /// Waits until pane `pane` shows `text`.
    fn wait_text(&self, pane: &str, text: &str) {
        until(|| self.run(&["capture-pane", "-p", "-t", pane]).contains(text));
    }

    /// Stops the private server and waits until it is gone.
    fn stop(&self) {
        self.run(&["kill-server"]);
        until(|| !self.tmux(&["list-sessions"]).status.success());
    }
}

/// Polls `done` until it holds; fails after `WAIT`.
fn until(done: impl Fn() -> bool) {
    let start = std::time::Instant::now();
    while !done() {
        assert!(start.elapsed() < WAIT, "condition not met within {WAIT:?}");
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
}

/// A folder of the test's own under `dir`, by its real path (as `/proc` gives it).
fn folder(dir: &Path, name: &str) -> String {
    let path = dir.join(name);
    fs::create_dir_all(&path).unwrap();
    path.canonicalize().unwrap().to_string_lossy().into_owned()
}

/// `pocketd serve --backend <backend>` on the private server, reading the real `/proc`,
/// asking tmux again every `poll_ms` while watched.
fn serve_real(dir: &Path, private: &PrivateTmux, backend: &str, poll_ms: &str) -> Phone {
    let tmux = private.wrapper();
    Phone::start_serve(
        dir,
        &dir.join("none.sock"),
        &["--backend", backend],
        &[
            ("POCKET_TMUX", tmux.as_str()),
            ("POCKET_PROC_ROOT", "/proc"),
            ("POCKET_TMUX_POLL_MS", poll_ms),
        ],
    )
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
    assert_eq!(r["result"]["launch"], "tmux");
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

#[test]
fn a_pane_that_is_not_listed_is_no_terminal() {
    let dir = tempfile::tempdir().unwrap();
    for backend in ["tmux", "both"] {
        let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), backend);
        phone.hello();
        let r = phone.call("screen.read", json!({"terminal": "tmux-3"}));
        assert_eq!(r["error"]["code"], -32040, "{r}");
    }
    // A herdr-core terminal is still read from herdr-core.
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/a", "working")]);
    let mut phone = serve_with(dir.path(), &hc.path, "both");
    phone.hello();
    let r = phone.call("screen.read", json!({"terminal": "t1"}));
    assert!(r["result"]["text"].is_string(), "{r}");
    assert_eq!(hc.reads(), [("t1".to_string(), 0)]);
}

/// A fake tmux in `dir/bin` that logs each call to `dir/bin/tmux.log` and answers
/// `list-panes` from the files `dir/bin/rows` (the list format) and `dir/bin/titles` (the
/// title format). While a file `dir/bin/fail` exists it fails, as a broken tmux would.
fn fake_panes(dir: &Path, rows: &str, titles: &str) -> String {
    let bin = dir.join("bin");
    set_panes(dir, rows, titles);
    fake_bin(
        &bin,
        "tmux",
        &format!(
            "b='{}'
printf '%s\\n' \"$*\" >> \"$b/tmux.log\"
[ -e \"$b/fail\" ] && {{ echo 'server exited unexpectedly' >&2; exit 1; }}
case \"$1 $4\" in
  'list-panes #{{pane_id}} #{{pane_pid}} #{{pane_dead}} #{{pid}} #{{start_time}}') cat \"$b/rows\" ;;
  'list-panes #{{pane_id}} #{{window_index}}.#{{pane_index}} #{{session_name}}:#{{pane_title}}') cat \"$b/titles\" ;;
  *) echo \"unexpected: $*\" >&2; exit 1 ;;
esac",
            bin.display()
        ),
    );
    bin.join("tmux").to_string_lossy().into_owned()
}

/// What the fake tmux of [`fake_panes`] lists from now on (each file replaced whole).
fn set_panes(dir: &Path, rows: &str, titles: &str) {
    let bin = dir.join("bin");
    fs::create_dir_all(&bin).unwrap();
    for (name, text) in [("rows", rows), ("titles", titles)] {
        fs::write(bin.join("next"), text).unwrap();
        fs::rename(bin.join("next"), bin.join(name)).unwrap();
    }
}

/// How many times tmux was asked for its panes' numbers.
fn pane_lists(dir: &Path) -> usize {
    tmux_calls(&dir.join("bin"))
        .iter()
        .filter(|c| c.starts_with("list-panes -a -F #{pane_id} #{pane_pid}"))
        .count()
}

/// A process in the fake `/proc` the served pocketd reads (`<dir>/no-proc`): `argv`,
/// running in `cwd`, with the process group `tpgid` in front of its terminal.
fn fake_proc(dir: &Path, pid: i32, tpgid: i32, argv: &[&str], cwd: &str) {
    let p = dir.join("no-proc").join(pid.to_string());
    fs::create_dir_all(&p).unwrap();
    let name = argv[0].trim_start_matches('-');
    fs::write(
        p.join("stat"),
        format!("{pid} ({name}) S 1 {pid} {pid} 34816 {tpgid} 4194560 0 0 0 0 0 0 0 0 20 0 1 0 500 0 0\n"),
    )
    .unwrap();
    fs::write(p.join("comm"), format!("{name}\n")).unwrap();
    let cmdline: String = argv.iter().map(|a| format!("{a}\0")).collect();
    fs::write(p.join("cmdline"), cmdline).unwrap();
    std::os::unix::fs::symlink(cwd, p.join("cwd")).unwrap();
}

/// Pane `%1`: a login zsh (pid 101) running Claude (pid 201) in `/w/a`. Pane `%2`: a zsh
/// at its prompt (pid 102) in `/w/b`.
fn two_panes(dir: &Path) {
    fake_proc(dir, 101, 201, &["-zsh"], "/w/a");
    fake_proc(dir, 201, 201, &["claude"], "/w/a");
    fake_proc(dir, 102, 102, &["-zsh"], "/w/b");
}

const ROWS: &str = "%1 101 0 9 100\n%2 102 0 9 100\n";
const TITLES: &str = "%1 0.0 work:fix the build\n%2 0.1 work:\n";

/// `pocketd serve --backend <backend>` with the fake tmux of [`fake_panes`], asked every
/// 20 ms while watched.
fn serve_panes(dir: &Path, socket: &Path, backend: &str, tmux: &str) -> Phone {
    Phone::start_serve(
        dir,
        socket,
        &["--backend", backend],
        &[("POCKET_TMUX", tmux), ("POCKET_TMUX_POLL_MS", "20")],
    )
}

fn terminals(agents: &Value) -> Vec<String> {
    agents
        .as_array()
        .unwrap()
        .iter()
        .map(|a| a["terminal"].as_str().unwrap().to_string())
        .collect()
}

/// What an agent in a tmux pane can do (`tmux::GRANTS`): everything an agent can.
const GRANTED: &[&str] = &[
    "screen",
    "history",
    "keys",
    "send",
    "answer",
    "interrupt",
    "end",
    "model",
];

#[test]
fn tmux_panes_are_listed_with_what_they_can_do() {
    let dir = tempfile::tempdir().unwrap();
    two_panes(dir.path());
    let tmux = fake_panes(dir.path(), ROWS, TITLES);
    let mut phone = serve_panes(dir.path(), &dir.path().join("none.sock"), "tmux", &tmux);
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let agents = &r["result"]["agents"];
    assert_eq!(terminals(agents), ["tmux-1", "tmux-2"], "{r}");
    let claude = &agents[0];
    assert_eq!(claude["kind"], "claude");
    assert_eq!(claude["title"], "fix the build");
    assert_eq!(claude["place"], "work:0.0");
    assert_eq!(claude["cwd"], "/w/a");
    assert_eq!(claude["backend"], "tmux");
    assert_eq!(claude["capabilities"], json!(GRANTED));
    assert!(
        claude["unavailable_reasons"].is_null(),
        "nothing refused: {r}"
    );
    let shell = &agents[1];
    assert_eq!(shell["kind"], "shell");
    assert_eq!(shell["title"], "b");
    assert_eq!(shell["backend"], "tmux");
}

#[test]
fn both_lists_herdr_core_first_and_each_agent_once() {
    let dir = tempfile::tempdir().unwrap();
    // Pane %1 runs the very process herdr-core shows as t1 (pid 1): herdr-core's wins.
    fake_proc(dir.path(), 101, 1, &["-zsh"], "/w/a");
    fake_proc(dir.path(), 1, 1, &["claude"], "/w/a");
    fake_proc(dir.path(), 102, 102, &["-zsh"], "/w/b");
    // A herdr-core terminal named like a pane is left out.
    let mut odd = claude_terminal("tmux-9", "/w/c", "idle");
    odd["foreground"]["pid"] = json!(7);
    let hc = FakeHc::start(
        dir.path(),
        vec![claude_terminal("t1", "/w/a", "working"), odd],
    );
    let tmux = fake_panes(dir.path(), ROWS, TITLES);
    let mut phone = serve_panes(dir.path(), &hc.path, "both", &tmux);
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let agents = &r["result"]["agents"];
    assert_eq!(terminals(agents), ["t1", "tmux-2"], "{r}");
    // herdr-core's agent is sent as in release 1: no backend, no capabilities.
    assert!(agents[0].get("backend").is_none(), "{r}");
    assert!(agents[0].get("capabilities").is_none(), "{r}");
    assert_eq!(agents[1]["backend"], "tmux");
}

#[test]
fn a_change_in_tmux_reaches_the_watching_phone() {
    let dir = tempfile::tempdir().unwrap();
    two_panes(dir.path());
    let tmux = fake_panes(dir.path(), ROWS, TITLES);
    let mut phone = serve_panes(dir.path(), &dir.path().join("none.sock"), "tmux", &tmux);
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    set_panes(
        dir.path(),
        "%1 101 0 9 100\n",
        "%1 0.0 work:fix the build\n",
    );
    // A busy machine may first send pane 2's settled phase; the removal follows.
    let removed = (0..5)
        .map(|_| phone.notification("agents.changed"))
        .find(|n| n["params"]["removed"] != json!([]))
        .expect("pane 2's removal");
    assert_eq!(removed["params"]["removed"], json!(["tmux-2"]), "{removed}");
}

#[test]
fn tmux_is_asked_only_while_its_panes_are_watched() {
    let dir = tempfile::tempdir().unwrap();
    two_panes(dir.path());
    let tmux = fake_panes(dir.path(), ROWS, TITLES);
    let mut phone = Phone::start_serve(
        dir.path(),
        &dir.path().join("none.sock"),
        &["--backend", "tmux"],
        &[("POCKET_TMUX", tmux.as_str()), ("POCKET_TMUX_POLL_MS", "1")],
    );
    let round_trips = |phone: &mut Phone| {
        for _ in 0..20 {
            assert!(phone.call("mods.list", json!({}))["result"].is_object());
        }
    };
    phone.hello();
    // hello lists once; nothing is watched, so nothing more is asked.
    assert_eq!(pane_lists(dir.path()), 1);
    round_trips(&mut phone);
    assert_eq!(pane_lists(dir.path()), 1);

    // An open chat is watched (its agent has no log yet: the chat waits).
    let r = phone.call("chat.subscribe", json!({"terminal": "tmux-1"}));
    let sub = r["result"]["sub"].clone();
    assert_eq!(r["result"]["waiting"], true, "{r}");
    let start = std::time::Instant::now();
    while pane_lists(dir.path()) < 3 {
        assert!(start.elapsed() < WAIT, "tmux was not asked again");
        std::thread::yield_now();
    }
    // Closed: no more questions.
    phone.call("chat.unsubscribe", json!({"sub": sub}));
    let asked = pane_lists(dir.path());
    round_trips(&mut phone);
    assert_eq!(pane_lists(dir.path()), asked);

    // The list is watched.
    phone.call("agents.subscribe", json!({}));
    let start = std::time::Instant::now();
    while pane_lists(dir.path()) < asked + 2 {
        assert!(start.elapsed() < WAIT, "tmux was not asked again");
        std::thread::yield_now();
    }
}

#[test]
fn a_failing_tmux_keeps_its_panes_dimmed_with_the_reason() {
    let dir = tempfile::tempdir().unwrap();
    two_panes(dir.path());
    let tmux = fake_panes(dir.path(), ROWS, TITLES);
    let mut phone = serve_panes(dir.path(), &dir.path().join("none.sock"), "tmux", &tmux);
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    fs::write(dir.path().join("bin/fail"), "").unwrap();
    let n = phone.notification("agents.changed");
    let upsert = &n["params"]["upsert"];
    assert_eq!(terminals(upsert), ["tmux-1", "tmux-2"], "{n}");
    assert_eq!(n["params"]["removed"], json!([]));
    let why = "tmux isn't answering: this is the last state seen";
    assert_eq!(upsert[0]["capabilities"], json!([]));
    assert_eq!(upsert[0]["unavailable_reasons"]["screen"], why);
    assert_eq!(upsert[0]["unavailable_reasons"]["end"], why);
    assert!(upsert[0]["unavailable_reasons"].get("launch").is_none());
    // tmux answers again: the panes can do what they could.
    fs::remove_file(dir.path().join("bin/fail")).unwrap();
    let n = phone.notification("agents.changed");
    assert_eq!(
        n["params"]["upsert"][0]["capabilities"],
        json!(GRANTED),
        "{n}"
    );
}

#[test]
fn herdr_core_stopping_keeps_tmux_going_in_both() {
    let dir = tempfile::tempdir().unwrap();
    two_panes(dir.path());
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/x", "working")]);
    let tmux = fake_panes(dir.path(), ROWS, TITLES);
    let mut phone = serve_panes(dir.path(), &hc.path, "both", &tmux);
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    hc.close_subscribers();
    let n = phone.notification("agents.changed");
    let upsert = &n["params"]["upsert"];
    assert_eq!(terminals(upsert), ["t1"], "{n}");
    assert_eq!(upsert[0]["capabilities"], json!([]));
    assert_eq!(
        upsert[0]["unavailable_reasons"]["send"],
        "herdr-core stopped: reconnect to see its agents"
    );
    // The link is still up and tmux's panes are still served.
    set_panes(
        dir.path(),
        "%1 101 0 9 100\n",
        "%1 0.0 work:fix the build\n",
    );
    let n = phone.notification("agents.changed");
    assert_eq!(n["params"]["removed"], json!(["tmux-2"]), "{n}");
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(terminals(&r["result"]["agents"]), ["t1", "tmux-1"], "{r}");
}

#[test]
fn herdr_core_stopping_still_ends_a_herdr_core_link() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/x", "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    hc.close_subscribers();
    let status = phone.child.wait().unwrap();
    assert_eq!(status.code(), Some(1));
}

#[test]
fn a_tmux_that_fails_a_read_says_so() {
    let dir = tempfile::tempdir().unwrap();
    two_panes(dir.path());
    // The fake answers only `list-panes`: the capture fails.
    let tmux = fake_panes(dir.path(), ROWS, TITLES);
    let mut phone = serve_panes(dir.path(), &dir.path().join("none.sock"), "tmux", &tmux);
    phone.hello();
    let r = phone.call("screen.read", json!({"terminal": "tmux-1"}));
    assert_eq!(r["error"]["code"], -32051, "{r}");
    assert_eq!(r["error"]["data"], json!({"kind": "failed"}));
    assert_eq!(r["error"]["message"], "unexpected: capture-pane -p -t %1");
}

/// Claude Code's files for its session `id`, run as `pid` in `cwd`:
/// `~/.claude/sessions/<pid>.json` and the session's log holding `lines`.
fn claude_session(home: &Path, pid: i32, cwd: &str, id: &str, lines: &[&str]) {
    let sessions = home.join(".claude/sessions");
    fs::create_dir_all(&sessions).unwrap();
    fs::write(
        sessions.join(format!("{pid}.json")),
        json!({"pid": pid, "sessionId": id, "cwd": cwd}).to_string(),
    )
    .unwrap();
    let slug: String = cwd
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
        .collect();
    let dir = home.join(".claude/projects").join(slug);
    fs::create_dir_all(&dir).unwrap();
    let text: String = lines.iter().map(|l| format!("{l}\n")).collect();
    fs::write(dir.join(format!("{id}.jsonl")), text).unwrap();
}

#[test]
fn real_a_pane_is_read_only_while_it_is_the_one_listed() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let shown = |word: &str| format!("echo {word}; exec sleep 100000");
    let first = shown("first-pane");
    private.run(&[
        "new-session",
        "-d",
        "-s",
        "a",
        "-c",
        &cwd,
        "--",
        "sh",
        "-c",
        &first,
    ]);
    private.wait_text("%0", "first-pane");
    // No poll: the phone's list stays the one hello took.
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("screen.read", json!({"terminal": "tmux-0"}));
    assert!(
        r["result"]["text"].as_str().unwrap().contains("first-pane"),
        "{r}"
    );
    assert_eq!(
        r["result"]["screen_hash"].as_str().unwrap().len(),
        16,
        "{r}"
    );

    // The same pane, another process (respawned): never read as the listed one.
    let again = shown("respawned");
    private.run(&["respawn-pane", "-k", "-t", "%0", "--", "sh", "-c", &again]);
    private.wait_text("%0", "respawned");
    let r = phone.call("screen.read", json!({"terminal": "tmux-0"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");

    // Another server, whose first pane has the same id.
    private.stop();
    let other = shown("other-server");
    private.run(&[
        "new-session",
        "-d",
        "-s",
        "a",
        "-c",
        &cwd,
        "--",
        "sh",
        "-c",
        &other,
    ]);
    private.wait_text("%0", "other-server");
    let r = phone.call("screen.read", json!({"terminal": "tmux-0"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");
    let r = phone.call("screen.read", json!({"terminal": "tmux-5"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");

    // Listed again: the new pane is read.
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("screen.read", json!({"terminal": "tmux-0", "lines": 50}));
    assert!(
        r["result"]["text"]
            .as_str()
            .unwrap()
            .contains("other-server"),
        "{r}"
    );
    // Reading never attaches, resizes or selects anything.
    for c in private.calls() {
        let ok = ["list-panes ", "capture-pane ", "display-message "]
            .iter()
            .any(|p| c.starts_with(p));
        assert!(ok, "{c}");
    }
}

#[test]
fn real_the_chat_of_an_agent_in_a_pane_is_its_log() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    private.run(&[
        "new-session",
        "-d",
        "-s",
        "a",
        "-c",
        &cwd,
        "--",
        "bash",
        "-c",
        "exec -a claude sleep 100003",
    ]);
    let pid = private.wait_for("%0", "claude");
    claude_session(
        dir.path(),
        pid,
        &cwd,
        "s1",
        &[&user_line("u1", "hello from the pane")],
    );
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["result"]["agents"][0]["kind"], "claude", "{r}");
    assert_eq!(r["result"]["agents"][0]["terminal"], "tmux-0");
    let r = phone.call("chat.subscribe", json!({"terminal": "tmux-0"}));
    assert_eq!(
        texts(&r["result"]["events"]),
        ["hello from the pane"],
        "{r}"
    );
}

#[test]
fn real_a_new_agent_under_a_reused_pane_id_empties_the_open_chat() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    private.run(&[
        "new-session",
        "-d",
        "-s",
        "a",
        "-c",
        &cwd,
        "--",
        "bash",
        "-c",
        "exec -a claude sleep 100004",
    ]);
    let pid = private.wait_for("%0", "claude");
    claude_session(
        dir.path(),
        pid,
        &cwd,
        "s1",
        &[&user_line("u1", "the first agent")],
    );
    let mut phone = serve_real(dir.path(), &private, "tmux", "20");
    phone.hello();
    let r = phone.call("chat.subscribe", json!({"terminal": "tmux-0"}));
    assert_eq!(texts(&r["result"]["events"]), ["the first agent"], "{r}");

    // The server restarts; its first pane is `%0` again, with another agent in it.
    private.stop();
    private.run(&[
        "new-session",
        "-d",
        "-s",
        "a",
        "-c",
        &cwd,
        "--",
        "bash",
        "-c",
        "exec -a claude sleep 100005",
    ]);
    private.wait_for("%0", "claude");
    // The chat is emptied: the first agent's conversation is not shown as the new one's.
    let n = phone.notification("chat.events");
    assert_eq!(n["params"]["events"], json!([]), "{n}");
    assert_eq!(n["params"]["cursor"]["file"], "");
}

#[test]
fn real_the_live_part_of_an_agent_in_a_pane_is_read() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let rel = "claude/live/04-status-reading.txt";
    let file = format!("{}/../../../fixtures/{rel}", env!("CARGO_MANIFEST_DIR"));
    // A fake Claude (argv[0] `claude`) that printed a captured working screen.
    private.run(&[
        "new-session",
        "-d",
        "-s",
        "a",
        "-x",
        "200",
        "-y",
        "120",
        "-c",
        &cwd,
        "--",
        "bash",
        "-c",
        "cat \"$0\"; exec -a claude sleep 100006",
        &file,
    ]);
    private.wait_for("%0", "claude");
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("chat.subscribe", json!({"terminal": "tmux-0"}));
    assert_eq!(r["result"]["waiting"], true, "{r}");
    let want = agents::live::live_text(agents::AgentKind::Claude, &fixture_screen(rel));
    assert!(want.is_some());
    let n = phone.notification("chat.live");
    assert_eq!(n["params"]["text"].as_str(), want.as_deref(), "{n}");
}

/// A fake agent for a pane, started with argv[0] `program`: it waits for a line on its
/// terminal, then prints the captured screen `fixtures/<rel>` and waits for ever, reading
/// what is typed.
fn fake_agent(program: &str, rel: &str) -> Vec<String> {
    let file = format!("{}/../../../fixtures/{rel}", env!("CARGO_MANIFEST_DIR"));
    let script = "import sys\nsys.stdin.readline()\nsys.stdout.write(open(sys.argv[1]).read())\nsys.stdout.flush()\nsys.stdin.read()\n";
    [
        "bash".to_string(),
        "-c".into(),
        format!("exec -a {program} python3 -c \"$1\" \"$0\""),
        file,
        script.into(),
    ]
    .to_vec()
}

const BASH_PROMPT: &str = "claude/bash-permission/screens/05-blocked.txt";

#[test]
fn real_a_prompt_on_screen_blocks_a_tmux_agent_and_carries_its_ask() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let claude = fake_agent("claude", BASH_PROMPT);
    let shell = fake_agent("sh", BASH_PROMPT);
    let mut args = vec![
        "new-session",
        "-d",
        "-s",
        "a",
        "-x",
        "200",
        "-y",
        "120",
        "-c",
        &cwd,
        "--",
    ];
    args.extend(claude.iter().map(String::as_str));
    private.run(&args);
    let mut args = vec!["split-window", "-t", "=a:", "-c", &cwd, "--"];
    args.extend(shell.iter().map(String::as_str));
    private.run(&args);
    private.wait_for("%0", "claude");
    private.wait_for("%1", "sh");
    let mut phone = serve_real(dir.path(), &private, "tmux", "20");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let agents = &r["result"]["agents"];
    assert_eq!(agents[0]["kind"], "claude", "{r}");
    assert_eq!(agents[0]["phase"], "unknown");
    assert!(agents[0]["ask"].is_null());

    // The agent shows its prompt: the next poll finds it.
    private.run(&["send-keys", "-t", "%0", "Enter"]);
    let n = phone.notification("agents.changed");
    let agent = &n["params"]["upsert"][0];
    assert_eq!(agent["terminal"], "tmux-0", "{n}");
    assert_eq!(agent["phase"], "needs_you");
    assert_eq!(agent["ask"]["command"], "touch marker.txt && ls -la");
    assert_eq!(agent["ask"]["kind"], "permission");
    assert_eq!(agent["ask"]["choices"].as_array().unwrap().len(), 4);
    let since = agent["phase_since_ms"].clone();

    // The same prompt stays: same time, nothing new to tell.
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["result"]["agents"][0]["phase_since_ms"], since, "{r}");

    // The same text in a pane that runs no agent is no prompt.
    private.run(&["send-keys", "-t", "%1", "Enter"]);
    private.wait_text("%1", "Do you want to proceed?");
    let r = phone.call("screen.read", json!({"terminal": "tmux-1"}));
    assert!(r["result"]["text"]
        .as_str()
        .unwrap()
        .contains("Do you want to proceed?"));
    let r = phone.call("agents.subscribe", json!({}));
    let shell = &r["result"]["agents"][1];
    assert_eq!(shell["kind"], "shell", "{r}");
    assert!(shell["ask"].is_null(), "{r}");
    assert_ne!(shell["phase"], "needs_you");
}

#[test]
fn real_a_working_screen_makes_a_tmux_agent_working() {
    a_working_screen_makes_a_tmux_agent_working("claude/live/04-status-reading.txt");
}

#[test]
fn real_a_claude_streaming_without_a_status_line_is_working() {
    // Claude 2.1.348 streaming a long answer: only its footer says it is busy.
    a_working_screen_makes_a_tmux_agent_working("claude/live/09-streaming-no-status-line.txt");
}

fn a_working_screen_makes_a_tmux_agent_working(screen: &str) {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let claude = fake_agent("claude", screen);
    let mut args = vec![
        "new-session",
        "-d",
        "-s",
        "a",
        "-x",
        "200",
        "-y",
        "120",
        "-c",
        &cwd,
        "--",
    ];
    args.extend(claude.iter().map(String::as_str));
    private.run(&args);
    private.wait_for("%0", "claude");
    let mut phone = serve_real(dir.path(), &private, "tmux", "20");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["result"]["agents"][0]["phase"], "unknown", "{r}");
    // Named as tmux's status line names it, so it is told apart from a twin in the folder.
    assert_eq!(r["result"]["agents"][0]["place"], "a:0.0", "{r}");

    // Its status line shows: the next poll says it works, so the phone offers Stop.
    private.run(&["send-keys", "-t", "%0", "Enter"]);
    let n = phone.notification("agents.changed");
    let agent = &n["params"]["upsert"][0];
    assert_eq!(agent["terminal"], "tmux-0", "{n}");
    assert_eq!(agent["phase"], "working", "{n}");
    assert!(agent["ask"].is_null());
    let since = agent["phase_since_ms"].clone();

    // Still working: the same time.
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["result"]["agents"][0]["phase_since_ms"], since, "{r}");
}

fn unbase64(s: &str) -> Vec<u8> {
    let val = |c: u8| match c {
        b'A'..=b'Z' => c - b'A',
        b'a'..=b'z' => c - b'a' + 26,
        b'0'..=b'9' => c - b'0' + 52,
        b'+' => 62,
        _ => 63,
    };
    let mut out = Vec::new();
    for chunk in s.trim_end_matches('=').as_bytes().chunks(4) {
        let mut n = 0u32;
        for (i, c) in chunk.iter().enumerate() {
            n |= u32::from(val(*c)) << (18 - 6 * i);
        }
        out.extend_from_slice(&n.to_be_bytes()[1..=chunk.len() - 1]);
    }
    out
}

/// The next `screen.data` of `sub` that shows `text`: its seq and its bytes as text.
fn screen_with(phone: &mut Phone, sub: &Value, text: &str) -> (Value, String) {
    loop {
        let n = phone.notification("screen.data");
        if n["params"]["sub"] != *sub {
            continue;
        }
        let shown =
            String::from_utf8_lossy(&unbase64(n["params"]["b64"].as_str().unwrap())).into_owned();
        if shown.contains(text) {
            return (n["params"]["seq"].clone(), shown);
        }
    }
}

#[test]
fn real_a_viewed_pane_streams_full_redraws_and_stops_with_its_viewer() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    for (session, word) in [("a", "first-line"), ("b", "other-pane")] {
        let script = format!("echo {word}; exec cat");
        private.run(&[
            "new-session",
            "-d",
            "-s",
            session,
            "-x",
            "100",
            "-y",
            "30",
            "-c",
            &cwd,
            "--",
            "sh",
            "-c",
            &script,
        ]);
    }
    private.wait_text("%0", "first-line");
    private.wait_text("%1", "other-pane");
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("screen.subscribe", json!({"terminal": "tmux-0"}));
    assert_eq!(
        (r["result"]["cols"].clone(), r["result"]["rows"].clone()),
        (json!(100), json!(30)),
        "{r}"
    );
    let sub = r["result"]["sub"].clone();

    // A full redraw, then the hash `screen.read` gives for that screen.
    let (seq, shown) = screen_with(&mut phone, &sub, "first-line");
    assert!(shown.starts_with("\x1b[0m\x1b[H\x1b[2J"), "{shown:?}");
    let h = phone.notification("screen.hash");
    assert_eq!(
        (&h["params"]["sub"], &h["params"]["seq"]),
        (&sub, &seq),
        "{h}"
    );
    let read = phone.call("screen.read", json!({"terminal": "tmux-0"}));
    assert_eq!(h["params"]["hash"], read["result"]["screen_hash"]);

    // The desk types: the next redraw has both lines.
    private.run(&["send-keys", "-t", "%0", "-l", "second-line"]);
    let (_, shown) = screen_with(&mut phone, &sub, "second-line");
    assert!(shown.contains("first-line"), "{shown:?}");

    // The desk resizes its window: the phone is told, then gets a redraw.
    private.run(&["resize-window", "-t", "=a:", "-x", "120", "-y", "40"]);
    let n = phone.notification("screen.resize");
    assert_eq!(n["params"], json!({"sub": sub, "cols": 120, "rows": 40}));

    // Closed: pane %0 is not captured any more. Proven by watching the other pane change
    // twice; between the two, not one more capture of %0.
    phone.call("screen.unsubscribe", json!({"sub": sub}));
    let r = phone.call("screen.subscribe", json!({"terminal": "tmux-1"}));
    let other = r["result"]["sub"].clone();
    screen_with(&mut phone, &other, "other-pane");
    let captures = || {
        private
            .calls()
            .iter()
            .filter(|c| c.starts_with("capture-pane") && c.contains("-t %0"))
            .count()
    };
    private.run(&["send-keys", "-t", "%1", "-l", "one"]);
    screen_with(&mut phone, &other, "one");
    let before = captures();
    private.run(&["send-keys", "-t", "%1", "-l", "two"]);
    screen_with(&mut phone, &other, "onetwo");
    assert_eq!(captures(), before);

    // A pane that goes away closes its stream.
    private.run(&["kill-pane", "-t", "%1"]);
    let n = phone.notification("screen.closed");
    assert_eq!(n["params"], json!({"sub": other, "reason": "gone"}));

    // Viewing only reads: nothing attached, resized or selected.
    for c in private.calls() {
        let ok = ["list-panes ", "capture-pane ", "display-message "]
            .iter()
            .any(|p| c.starts_with(p));
        assert!(ok, "{c}");
    }
}

/// A program for a pane that puts its terminal in raw mode, then writes every byte it
/// reads to the file named by its argument (created once raw mode is on).
const RECORDER: &str = "import os, sys, tty\ntty.setraw(0)\nout = open(sys.argv[1], 'wb', buffering=0)\nwhile True:\n    b = os.read(0, 4096)\n    if not b:\n        break\n    out.write(b)\n";

/// Starts a session `session` whose pane records what is typed into `file`; waits until
/// the recorder is in raw mode.
fn recorder(private: &PrivateTmux, session: &str, cwd: &str, file: &Path) {
    let arg = file.to_string_lossy().into_owned();
    private.run(&[
        "new-session",
        "-d",
        "-s",
        session,
        "-c",
        cwd,
        "--",
        "python3",
        "-c",
        RECORDER,
        &arg,
    ]);
    until(|| file.exists());
}

/// What `agent.send` types into a shell for `text` (no control characters in it).
fn pasted(text: &str) -> Vec<u8> {
    [b"\x1b[200~", text.as_bytes(), b"\x1b[201~\r"].concat()
}

/// Waits until `file` holds at least `want`'s length, then checks it holds exactly `want`.
fn typed(file: &Path, want: &[u8]) {
    until(|| fs::read(file).is_ok_and(|got| got.len() >= want.len()));
    assert_eq!(
        String::from_utf8_lossy(&fs::read(file).unwrap()),
        String::from_utf8_lossy(want)
    );
}

#[test]
fn real_what_the_phone_types_into_a_pane_arrives_exactly() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let file = dir.path().join("typed");
    recorder(&private, "a", &cwd, &file);
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let agent = r["result"]["agents"][0].clone();
    assert_eq!(agent["kind"], "shell", "{r}");
    assert_eq!(agent["capabilities"], json!(GRANTED));
    let run_id = agent["run_id"].clone();
    assert!(run_id.is_string(), "{r}");

    // A leading dash, quotes, a semicolon, `$( )`, UTF-8 and a tab: as they are.
    let text = "-n 'q' \"d\";$(x) é漢\tz";
    let r = phone.call(
        "agent.send",
        json!({"terminal": "tmux-0", "text": text, "run_id": run_id}),
    );
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    let r = phone.call(
        "agent.keys",
        json!({"terminal": "tmux-0", "keys": ["up", "esc", "space", "tab", "enter"]}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    let mut want = pasted(text);
    want.extend(b"\x1b[A\x1b \t\r");
    typed(&file, &want);

    // A run the phone no longer sees: refused, nothing typed.
    let r = phone.call(
        "agent.send",
        json!({"terminal": "tmux-0", "text": "stale", "run_id": "t1"}),
    );
    assert_eq!(r["error"]["code"], -32044, "{r}");
    // A shell has no model picker: refused, nothing typed (checked below).
    let r = phone.call("agent.models", json!({"terminal": "tmux-0"}));
    assert!(
        r["error"]["message"]
            .as_str()
            .unwrap()
            .contains("can't be switched"),
        "{r}"
    );
    let r = phone.call("agent.send", json!({"terminal": "tmux-0", "text": "last"}));
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    want.extend(pasted("last"));
    typed(&file, &want);
}

#[test]
fn real_a_pane_replaced_after_the_list_gets_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    recorder(&private, "a", &cwd, &dir.path().join("first"));
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    // The server restarts: `%0` is another pane, which the phone has not seen.
    private.stop();
    let second = dir.path().join("second");
    recorder(&private, "a", &cwd, &second);
    let r = phone.call(
        "agent.send",
        json!({"terminal": "tmux-0", "text": "not for you"}),
    );
    assert_eq!(r["error"]["code"], -32040, "{r}");
    let r = phone.call(
        "agent.keys",
        json!({"terminal": "tmux-0", "keys": ["enter"]}),
    );
    assert_eq!(r["error"]["code"], -32040, "{r}");
    // Listed again, the new pane takes what is sent to it, and nothing before it.
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call(
        "agent.send",
        json!({"terminal": "tmux-0", "text": "for you"}),
    );
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    typed(&second, &pasted("for you"));
}

#[test]
fn real_nothing_is_typed_again_after_a_reconnect() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let file = dir.path().join("typed");
    recorder(&private, "a", &cwd, &file);
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    phone.send("agent.send", json!({"terminal": "tmux-0", "text": "once"}));
    typed(&file, &pasted("once"));
    // The link drops before the answer is read.
    drop(phone);
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    let r = phone.call("agent.send", json!({"terminal": "tmux-0", "text": "after"}));
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    typed(&file, &[pasted("once"), pasted("after")].concat());
}

#[test]
fn real_a_prompt_on_screen_refuses_typing() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let claude = fake_agent("claude", BASH_PROMPT);
    let mut args = vec![
        "new-session",
        "-d",
        "-s",
        "a",
        "-x",
        "200",
        "-y",
        "120",
        "-c",
        &cwd,
        "--",
    ];
    args.extend(claude.iter().map(String::as_str));
    private.run(&args);
    private.wait_for("%0", "claude");
    private.run(&["send-keys", "-t", "%0", "Enter"]);
    private.wait_text("%0", "Do you want to proceed?");
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    // A readable prompt is answered from its card, never typed over.
    let r = phone.call("agent.send", json!({"terminal": "tmux-0", "text": "yes"}));
    assert_eq!(r["error"]["code"], -32024, "{r}");
    let r = phone.call(
        "agent.keys",
        json!({"terminal": "tmux-0", "keys": ["enter"]}),
    );
    assert_eq!(r["error"]["code"], -32024, "{r}");
}

/// A fake agent for a pane, started with argv[0] `program`: it waits for a line, prints
/// the captured screen `fixtures/<rel>`, then puts its terminal in raw mode and writes every
/// byte typed into it to `file` (created once raw mode is on).
fn fake_agent_recording(program: &str, rel: &str, file: &Path) -> Vec<String> {
    let screen = format!("{}/../../../fixtures/{rel}", env!("CARGO_MANIFEST_DIR"));
    let script = "import os, sys, tty\nsys.stdin.readline()\nsys.stdout.write(open(sys.argv[1]).read())\nsys.stdout.flush()\ntty.setraw(0)\nout = open(sys.argv[2], 'wb', buffering=0)\nwhile True:\n    b = os.read(0, 4096)\n    if not b:\n        break\n    out.write(b)\n";
    [
        "bash".to_string(),
        "-c".into(),
        format!("exec -a {program} python3 -c \"$1\" \"$0\" \"$2\""),
        screen,
        script.into(),
        file.to_string_lossy().into_owned(),
    ]
    .to_vec()
}

#[test]
fn real_a_prompt_in_a_pane_is_answered_once_with_its_keys() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let file = dir.path().join("typed");
    let claude = fake_agent_recording("claude", BASH_PROMPT, &file);
    let mut args = vec![
        "new-session",
        "-d",
        "-s",
        "a",
        "-x",
        "200",
        "-y",
        "120",
        "-c",
        &cwd,
        "--",
    ];
    args.extend(claude.iter().map(String::as_str));
    private.run(&args);
    private.wait_for("%0", "claude");
    private.run(&["send-keys", "-t", "%0", "Enter"]);
    until(|| file.exists());
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let agent = r["result"]["agents"][0].clone();
    assert_eq!(agent["phase"], "needs_you", "{r}");
    assert_eq!(agent["capabilities"], json!(GRANTED));
    let ask = agent["ask"].clone();
    assert_eq!(ask["command"], "touch marker.txt && ls -la");

    // A prompt the person did not see: refused, nothing pressed.
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "tmux-0", "ask_id": "0000000000000000", "choice_id": "1", "run_id": agent["run_id"]}),
    );
    assert_eq!(r["error"]["code"], -32020, "{r}");
    // A run the phone no longer sees: refused, nothing pressed.
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "tmux-0", "ask_id": ask["id"], "choice_id": "1", "run_id": "p1-1"}),
    );
    assert_eq!(r["error"]["code"], -32044, "{r}");

    let r = phone.call(
        "ask.answer",
        json!({"terminal": "tmux-0", "ask_id": ask["id"], "choice_id": "1", "run_id": agent["run_id"]}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    // The cursor is on 1: Enter after a re-read, never the digit.
    typed(&file, b"\r");
    // Once only: the same prompt is not answered twice, though the screen still shows it.
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "tmux-0", "ask_id": ask["id"], "choice_id": "4", "run_id": agent["run_id"]}),
    );
    assert_eq!(r["error"]["code"], -32021, "{r}");
    assert_eq!(
        r["error"]["message"],
        "already answered; waiting for the agent"
    );
    let r = phone.call("agent.send", json!({"terminal": "tmux-0", "text": "x"}));
    assert_eq!(r["error"]["code"], -32024, "{r}");
    assert_eq!(fs::read(&file).unwrap(), b"\r");
}

#[test]
fn real_keys_go_only_to_the_screen_the_person_saw() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let file = dir.path().join("typed");
    // No prompt the phone can read, and tmux has no status: the phase is unknown.
    let claude = fake_agent_recording(
        "claude",
        "claude/bash-permission/screens/04-working.txt",
        &file,
    );
    let mut args = vec![
        "new-session",
        "-d",
        "-s",
        "a",
        "-x",
        "200",
        "-y",
        "120",
        "-c",
        &cwd,
        "--",
    ];
    args.extend(claude.iter().map(String::as_str));
    private.run(&args);
    private.wait_for("%0", "claude");
    private.run(&["send-keys", "-t", "%0", "Enter"]);
    until(|| file.exists());
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("screen.read", json!({"terminal": "tmux-0"}));
    let hash = r["result"]["screen_hash"].clone();
    assert!(hash.is_string(), "{r}");

    // Keys meant for another screen: refused, nothing typed.
    let r = phone.call(
        "agent.keys",
        json!({"terminal": "tmux-0", "keys": ["down"], "screen_hash": "0000000000000000"}),
    );
    assert_eq!(r["error"]["code"], -32023, "{r}");
    // The screen the person saw: typed.
    let r = phone.call(
        "agent.keys",
        json!({"terminal": "tmux-0", "keys": ["esc"], "screen_hash": hash}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    typed(&file, b"\x1b");
}

/// The pane `pane` is still there.
fn alive(private: &PrivateTmux, pane: &str) -> bool {
    private
        .run(&["list-panes", "-a", "-F", "#{pane_id}"])
        .lines()
        .any(|l| l == pane)
}

#[test]
fn real_stop_presses_the_agents_own_key() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    // %0: a plain program (a shell agent); %1: the same recorder started as `claude`.
    let shell_file = dir.path().join("shell");
    recorder(&private, "a", &cwd, &shell_file);
    let claude_file = dir.path().join("claude");
    let file_arg = claude_file.to_string_lossy().into_owned();
    private.run(&[
        "new-session",
        "-d",
        "-s",
        "b",
        "-c",
        &cwd,
        "--",
        "bash",
        "-c",
        "exec -a claude python3 -c \"$1\" \"$0\"",
        &file_arg,
        RECORDER,
    ]);
    until(|| claude_file.exists());
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let agents = &r["result"]["agents"];
    assert_eq!(
        (agents[0]["kind"].clone(), agents[1]["kind"].clone()),
        (json!("shell"), json!("claude")),
        "{r}"
    );
    assert_eq!(agents[0]["capabilities"], json!(GRANTED));

    let r = phone.call(
        "agent.interrupt",
        json!({"terminal": "tmux-0", "run_id": agents[0]["run_id"]}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    let r = phone.call(
        "agent.interrupt",
        json!({"terminal": "tmux-1", "run_id": agents[1]["run_id"]}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    typed(&shell_file, b"\x03");
    typed(&claude_file, b"\x1b");
}

#[test]
fn real_end_closes_only_its_pane() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    // Window 0 holds %0 and its neighbour %1; window 1 holds %2.
    private.run(&[
        "new-session",
        "-d",
        "-s",
        "a",
        "-c",
        &cwd,
        "--",
        "sleep",
        "100011",
    ]);
    private.run(&[
        "split-window",
        "-t",
        "=a:0",
        "-c",
        &cwd,
        "--",
        "sleep",
        "100012",
    ]);
    private.run(&[
        "new-window",
        "-d",
        "-t",
        "=a:",
        "-c",
        &cwd,
        "--",
        "sleep",
        "100013",
    ]);
    for p in ["%0", "%1", "%2"] {
        private.wait_for(p, "sleep");
    }
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let run_id = r["result"]["agents"][0]["run_id"].clone();
    assert!(run_id.is_string(), "{r}");

    // A run the phone no longer sees ends nothing.
    let r = phone.call("agent.end", json!({"terminal": "tmux-0", "run_id": "t1"}));
    assert_eq!(r["error"]["code"], -32044, "{r}");
    assert!(alive(&private, "%0"));

    let r = phone.call("agent.end", json!({"terminal": "tmux-0", "run_id": run_id}));
    assert_eq!(r["result"], json!({}), "{r}");
    until(|| !alive(&private, "%0"));
    // Its neighbour, its window, the other window and the session stay.
    assert!(alive(&private, "%1") && alive(&private, "%2"));
    let windows = private.run(&["list-windows", "-t", "=a", "-F", "#{window_index}"]);
    assert_eq!(windows.lines().collect::<Vec<_>>(), ["0", "1"]);
    // Only that pane was named: no window, session or server was killed.
    let kills: Vec<String> = private
        .calls()
        .into_iter()
        .filter(|c| c.starts_with("kill"))
        .collect();
    assert_eq!(kills, ["kill-pane -t %0"]);
}

#[test]
fn real_a_restart_between_list_and_end_ends_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    private.run(&[
        "new-session",
        "-d",
        "-s",
        "a",
        "-c",
        &cwd,
        "--",
        "sleep",
        "100014",
    ]);
    private.wait_for("%0", "sleep");
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let run_id = r["result"]["agents"][0]["run_id"].clone();
    // The server restarts: `%0` is another pane, which the phone has not seen.
    private.stop();
    private.run(&[
        "new-session",
        "-d",
        "-s",
        "a",
        "-c",
        &cwd,
        "--",
        "sleep",
        "100015",
    ]);
    private.wait_for("%0", "sleep");
    let r = phone.call("agent.end", json!({"terminal": "tmux-0", "run_id": run_id}));
    assert_eq!(r["error"]["code"], -32044, "{r}");
    let r = phone.call("agent.end", json!({"terminal": "tmux-0"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");
    let r = phone.call("agent.interrupt", json!({"terminal": "tmux-0"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");
    assert!(alive(&private, "%0"));
}

/// `pocketd serve` on the private server, as `serve_real`, whose login shell (`/bin/sh`,
/// reading `$HOME/.profile`) finds a fake `claude` in `$HOME/bin` and nothing else. The fake
/// writes the folder it started in to `$HOME/started`, then waits.
fn serve_launcher(home: &Path, private: &PrivateTmux, backend: &str) -> Phone {
    serve_launcher_with(home, private, backend, "", "600000")
}

/// [`serve_launcher`] whose login shell first runs `before` (shell code, in `.profile`),
/// polling tmux every `poll_ms`.
fn serve_launcher_with(
    home: &Path,
    private: &PrivateTmux,
    backend: &str,
    before: &str,
    poll_ms: &str,
) -> Phone {
    let bin = home.join("bin");
    fs::create_dir_all(&bin).unwrap();
    let claude = bin.join("claude");
    // Named `claude` once it runs, as the real one is.
    fs::write(
        &claude,
        "#!/bin/bash\npwd > \"$HOME/started\"\nexec -a claude sleep 100021\n",
    )
    .unwrap();
    fs::set_permissions(&claude, fs::Permissions::from_mode(0o755)).unwrap();
    fs::write(
        home.join(".profile"),
        format!("{before}\nexport PATH=\"$HOME/bin:$PATH\"\n"),
    )
    .unwrap();
    let tmux = private.wrapper();
    Phone::start_serve(
        home,
        &home.join("none.sock"),
        &["--backend", backend],
        &[
            ("POCKET_TMUX", tmux.as_str()),
            ("POCKET_PROC_ROOT", "/proc"),
            ("POCKET_TMUX_POLL_MS", poll_ms),
            ("SHELL", "/bin/sh"),
        ],
    )
}

#[test]
fn real_a_started_agent_is_never_listed_as_a_shell_while_it_starts() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let home = dir.path();
    let cwd = folder(home, "w");
    let out = Command::new(private.wrapper())
        .args(["new-session", "-d", "-s", "desk", "--", "sleep", "100024"])
        .env("HOME", home)
        .env("SHELL", "/bin/sh")
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    // The agent takes a while to start: until `go` exists, its pane runs a login shell
    // (only in a pane: the check that claude is installed reads the same profile).
    let mut phone = serve_launcher_with(
        home,
        &private,
        "tmux",
        "[ -n \"$TMUX_PANE\" ] && while [ ! -e \"$HOME/go\" ]; do sleep 0.05; done",
        "20",
    );
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    let r = phone.call("agent.start", json!({"kind": "claude", "cwd": cwd}));
    let t = r["result"]["terminal"].as_str().unwrap().to_string();
    // While it starts, polls go on: the pane is left out, never told as a shell (the phone
    // would open a terminal where it meant the chat).
    let r = phone.call("agents.subscribe", json!({}));
    let listed = r["result"]["agents"].as_array().unwrap();
    assert!(!listed.iter().any(|a| a["terminal"] == t.as_str()), "{r}");
    fs::write(home.join("go"), "").unwrap();
    // Then it shows up as what it is.
    loop {
        let n = phone.notification("agents.changed");
        let up = n["params"]["upsert"]
            .as_array()
            .cloned()
            .unwrap_or_default();
        assert!(
            !up.iter()
                .any(|a| a["terminal"] == t.as_str() && a["kind"] == "shell"),
            "{n}"
        );
        if let Some(a) = up.iter().find(|a| a["terminal"] == t.as_str()) {
            assert_eq!(a["kind"], "claude", "{n}");
            break;
        }
    }
}

#[test]
fn real_start_opens_a_window_in_session_pocket_and_leaves_the_desktop_alone() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let home = dir.path();
    let cwd = folder(home, "a $(touch pwned) 'q'");
    // The desktop's session, its second window in front. The server starts here, so its
    // panes get this HOME and SHELL: a login shell in them reads the test's profile only.
    let out = Command::new(private.wrapper())
        .args(["new-session", "-d", "-s", "desk", "--", "sleep", "100022"])
        .env("HOME", home)
        .env("SHELL", "/bin/sh")
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    private.run(&["new-window", "-t", "=desk:", "--", "sleep", "100023"]);
    let windows = [
        "list-windows",
        "-a",
        "-F",
        "#{session_name} #{window_index} #{window_active}",
    ];
    assert_eq!(private.run(&windows), "desk 0 0\ndesk 1 1\n");

    let mut phone = serve_launcher(home, &private, "tmux");
    let r = phone.hello();
    assert_eq!(r["result"]["launch"], "tmux", "{r}");
    let r = phone.call("agents.kinds", json!({}));
    assert_eq!(
        r["result"],
        json!({"agents": [{"kind": "claude", "label": "Claude Code"}], "templates": []}),
        "{r}"
    );

    let r = phone.call("agent.start", json!({"kind": "claude", "cwd": cwd}));
    assert_eq!(r["result"], json!({"terminal": "tmux-2"}), "{r}");
    until(|| fs::read_to_string(home.join("started")).is_ok_and(|s| s == format!("{cwd}\n")));
    // Listed as soon as it is the agent, never before as a shell: the chat the phone opens
    // next can read it.
    let r = phone.call("agents.subscribe", json!({}));
    let listed = r["result"]["agents"].as_array().unwrap();
    assert!(
        listed
            .iter()
            .filter(|a| a["terminal"] == "tmux-2")
            .all(|a| a["kind"] == "claude"),
        "{r}"
    );
    // The login shell, as herdr-core starts it for `shell`.
    let r = phone.call("agent.start", json!({"kind": "shell", "cwd": cwd}));
    assert_eq!(r["result"], json!({"terminal": "tmux-3"}), "{r}");

    // The desktop's front window did not change; the new ones opened behind.
    assert_eq!(
        private.run(&windows),
        "desk 0 0\ndesk 1 1\npocket 0 1\npocket 1 0\n"
    );
    assert!(!home.join("pwned").exists() && !Path::new(&cwd).join("pwned").exists());

    // Templates are herdr-core's; an agent not installed is refused.
    let r = phone.call("agent.start", json!({"template": "reviewer", "cwd": cwd}));
    assert_eq!(r["error"]["code"], -32602, "{r}");
    let r = phone.call("agent.start", json!({"kind": "codex", "cwd": cwd}));
    assert_eq!(r["error"]["code"], -32602, "{r}");
    // A file lands in pocketd's own folder for the pane, never over an earlier one.
    let files = home.join(".local/state/pocketdevdesk/files/tmux-2");
    for (want, data) in [("a.png", "AA=="), ("a-2.png", "AQ==")] {
        let r = phone.call(
            "agent.put",
            json!({"terminal": "tmux-2", "name": "a.png", "data": data}),
        );
        let path = files.join(want);
        assert_eq!(r["result"]["path"], json!(path), "{r}");
        assert_eq!(fs::read(&path).unwrap().len(), 1);
    }
    for (name, data) in [("../a.png", "AA=="), ("b.png", "not base64")] {
        let r = phone.call(
            "agent.put",
            json!({"terminal": "tmux-2", "name": name, "data": data}),
        );
        assert_eq!(r["error"]["code"], -32602, "{name}: {r}");
    }
    let panes = private.run(&["list-panes", "-a", "-F", "#{pane_id}"]);
    assert_eq!(panes, "%0\n%1\n%2\n%3\n");
}

#[test]
fn real_a_folder_named_like_a_tmux_format_is_just_a_folder() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let home = dir.path();
    // `#(...)` in tmux's `-c` would run: here it would drop `pwned` in the server's HOME.
    let cwd = folder(home, "x#(cd;touch pwned)");
    let out = Command::new(private.wrapper())
        .args(["new-session", "-d", "-s", "desk", "--", "sleep", "100031"])
        .env("HOME", home)
        .env("SHELL", "/bin/sh")
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    let mut phone = serve_launcher(home, &private, "tmux");
    phone.hello();
    let r = phone.call("agent.start", json!({"kind": "shell", "cwd": cwd}));
    let t = r["result"]["terminal"].as_str().unwrap().to_string();
    let pane = format!("%{}", t.trim_start_matches("tmux-"));
    until(|| {
        private
            .run(&["display-message", "-p", "-t", &pane, "#{pane_current_path}"])
            .trim()
            == cwd
    });
    assert!(!home.join("pwned").exists());
}

#[test]
fn a_file_for_an_unlisted_tmux_address_is_refused_and_writes_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), "tmux");
    phone.hello();
    let r = phone.call(
        "agent.put",
        json!({"terminal": "tmux-/../../.ssh", "name": "a.png", "data": "AA=="}),
    );
    assert_eq!(r["error"]["code"], -32040, "{r}");
    assert!(!dir.path().join(".local").exists());
}

#[test]
fn a_pane_that_is_not_listed_cannot_be_stopped_or_ended() {
    let dir = tempfile::tempdir().unwrap();
    let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), "tmux");
    phone.hello();
    let r = phone.call("agent.interrupt", json!({"terminal": "tmux-3"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");
    let r = phone.call("agent.end", json!({"terminal": "tmux-3"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");

    // With herdr-core too, its own terminals still stop and end there.
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/a", "working")]);
    let mut phone = serve_with(dir.path(), &hc.path, "both");
    phone.hello();
    let r = phone.call("agent.end", json!({"terminal": "tmux-3"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");
    let r = phone.call("agent.interrupt", json!({"terminal": "t1"}));
    assert_eq!(r["result"], json!({}), "{r}");
    assert!(hc.calls().iter().any(|c| c == "terminal.interrupt"));
    let r = phone.call("agent.end", json!({"terminal": "t1"}));
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(hc.kills(), vec![json!({"terminal": "t1"})]);
}
