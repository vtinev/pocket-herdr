# 05. `pocketd backends`: what this machine has, as one JSON line

**Scope:** `pocketd/crates/pocketd/src/backend.rs`, `pocketd/crates/pocketd/src/main.rs`,
`pocketd/crates/pocketd/tests/tmux.rs` (new).
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §A, fourth checkbox. Names come from
`00-contracts.md` ("CLI" and "`pocketd backends` output" rows).

**Prerequisites:** plans 01 and 04 are done (must print `ok`):

```sh
grep -q 'pub async fn run(&self, args: &\[&str\]) -> Result<String, TmuxError>' pocketd/crates/pocketd/src/tmux.rs && grep -q 'pub enum Backend' pocketd/crates/pocketd/src/backend.rs && ! test -e pocketd/crates/pocketd/tests/tmux.rs && echo ok
```

## Rules

1. `pocketd backends [--session S]` (default `default`) prints exactly one line and exits 0:
   `{"hc":{"installed":bool,"running":bool},"tmux":{"installed":bool,"server":bool,"version":"3.5a"|null}}`
   (`serde_json`'s map is sorted, which gives exactly this key order).
2. `hc.installed`: an executable file `hc` in some absolute folder of `PATH`, or
   `$HOME/.local/bin/hc`, or `$HOME/.cargo/bin/hc` (the same places the app checks today in
   `link_session.dart`).
3. `hc.running`: herdr-core's socket (`POCKET_HC_SOCKET` if set, else `hc::socket_path(session, ..)`)
   accepts a connection, which is closed at once. No request is sent. An unsafe session name
   gives `false`.
4. tmux goes through `Tmux::from_env()` (plan 04), so only by argv and bounded in time:
   - `tmux -V` → `Missing`: `installed: false, server: false, version: null`.
   - `tmux -V` → any other error (a hang is `Timeout`): `installed: true, version: null,
     server: false`, and nothing more is asked.
   - `tmux -V` → `Ok("tmux 3.5a\n")`: `installed: true`, `version` is the text after `tmux `
     (trimmed); then `tmux list-sessions`: `Ok` → `server: true`, any error → `false`.
5. Nothing else is ever run: `-V` and `list-sessions` never start a tmux server (measured).

## Tests

`pocketd/crates/pocketd/tests/tmux.rs` runs the real binary with `env_clear()`, `PATH` = a temp
folder of fake `hc` / `tmux` shell scripts, `HOME` = a temp folder, `POCKET_HC_SOCKET` = a
`FakeHc` socket (running) or a path with nothing there (not running). The fake tmux appends the
arguments of every call to `tmux.log`, so the tests prove only `-V` and `list-sessions` were
asked. The hang case uses `POCKET_TMUX_TIMEOUT_MS=200` and `exec /bin/sleep 600`; no test sleeps.
The helper `fake_bin` runs each new script once with `FAKE_PROBE=1` until it no longer fails
with "Text file busy" (see plan 04); keep that loop.

The last test drives a REAL tmux on a private socket (`TMUX_TMPDIR` = a temp folder,
`-f /dev/null`, `kill-server` on that socket only, from `Drop`). It runs only with
`POCKET_TEST_TMUX=1` and fails if that is set and tmux is missing; without it, it returns at once.

| Case | Expected |
|---|---|
| empty `PATH` folder, no socket | `{"hc":{"installed":false,"running":false},"tmux":{"installed":false,"server":false,"version":null}}` |
| `hc` on `PATH`, FakeHc socket | `hc` installed and running; tmux all false/null |
| `hc` only in `$HOME/.local/bin`, no socket | `hc`: installed `true`, running `false` |
| tmux, no server | tmux `{"installed":true,"server":false,"version":"3.5a"}`; calls `["-V","list-sessions"]` |
| tmux, a server | tmux `server: true` |
| both | all true, version `"3.5a"` |
| tmux `-V` hangs | tmux `{"installed":true,"server":false,"version":null}`; calls `["-V"]` |

## Steps

- [ ] 1. **Add the failing tests.** Create `pocketd/crates/pocketd/tests/tmux.rs` with exactly:

```rust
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
```

  Check: it compiles and the six fake-binary tests fail (today `pocketd backends` is an unknown
  subcommand, so `assert!(out.status.success())` fires); the real-tmux test passes because it
  returns at once without `POCKET_TEST_TMUX=1`:

```sh
(cd pocketd && cargo test -p pocketd --test tmux) ; echo "exit=$?  (expected: non-zero, 6 failed)"
```

- [ ] 2. **Detection.** In `pocketd/crates/pocketd/src/backend.rs`:

  a. Right after the line `#![allow(dead_code)]` (keep that line and the comment above it;
  plan 06 removes them), add:

```rust

use crate::tmux::{Tmux, TmuxError};
use serde_json::{json, Value};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
```

  b. Insert right BEFORE the line `#[cfg(test)]`, after the closing `}` of `impl Backend`:

```rust
/// herdr-core's socket for `session`: `POCKET_HC_SOCKET` (tests), else the usual path.
pub fn hc_socket(session: &str) -> Result<PathBuf, hc::HcError> {
    match std::env::var_os("POCKET_HC_SOCKET") {
        Some(p) => Ok(PathBuf::from(p)),
        None => hc::socket_path(session, &hc::Env::from_process()),
    }
}

/// An executable file at `path`.
fn executable(path: &Path) -> bool {
    std::fs::metadata(path).is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
}

/// `hc` on `PATH`, or where its installer puts it (the app's own check, the same places).
fn hc_installed() -> bool {
    let on_path = std::env::var_os("PATH").is_some_and(|path| {
        std::env::split_paths(&path)
            .filter(|dir| dir.is_absolute())
            .any(|dir| executable(&dir.join("hc")))
    });
    let home = std::env::var_os("HOME").map(PathBuf::from);
    on_path
        || home.is_some_and(|h| {
            executable(&h.join(".local/bin/hc")) || executable(&h.join(".cargo/bin/hc"))
        })
}

/// `pocketd backends`: what this machine has, as one JSON value. Changes nothing: herdr-core
/// is only connected to (and hung up on), tmux is asked `-V` and `list-sessions`, which
/// never start a server.
pub async fn detect(session: &str) -> Value {
    let hc_running = hc_socket(session)
        .is_ok_and(|socket| std::os::unix::net::UnixStream::connect(socket).is_ok());
    let tmux = Tmux::from_env();
    let (installed, version, server) = match tmux.run(&["-V"]).await {
        Err(TmuxError::Missing) => (false, None, false),
        // There, but not answering: no version, and no second question.
        Err(_) => (true, None, false),
        Ok(out) => {
            let version = out.trim().strip_prefix("tmux ").map(str::to_string);
            let server = tmux.run(&["list-sessions"]).await.is_ok();
            (true, version, server)
        }
    };
    json!({
        "hc": {"installed": hc_installed(), "running": hc_running},
        "tmux": {"installed": installed, "server": server, "version": version},
    })
}
```

  Check: `(cd pocketd && cargo build -p pocketd)` succeeds.

- [ ] 3. **The subcommand.** In `pocketd/crates/pocketd/src/main.rs`:

  a. In `enum Command`, right before the line `    /// Work with mods.`, add:

```rust
    /// Print what this machine has (herdr-core, tmux) as one JSON line; changes nothing.
    Backends {
        /// The herdr-core session to look for.
        #[arg(long, default_value = "default")]
        session: String,
    },
```

  b. In `fn main`, right before the line `        Command::Serve { session } => {`, add:

```rust
        Command::Backends { session } => {
            let runtime = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
                .expect("tokio runtime");
            println!("{}", runtime.block_on(backend::detect(&session)));
        }
```

  Check: the tests pass, also with a real tmux if this machine has one (`tmux -V` works):

```sh
(cd pocketd && cargo test -p pocketd --test tmux)
if tmux -V >/dev/null 2>&1; then (cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux); fi
```

- [ ] 4. **Format and lint.** Run `(cd pocketd && cargo fmt)` then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`. If clippy complains about code
  this plan added, fix the code; never add `#[allow(...)]` (the one at the top of `backend.rs`
  and of `tmux.rs` stay as they are). Also run `(cd pocketd && cargo test -p pocketd --test cli)`.

## Final check

```sh
set -e
(cd pocketd && cargo test -p pocketd --test tmux --test cli)
if tmux -V >/dev/null 2>&1; then (cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux); fi
(cd pocketd && cargo test -p pocketd --bin pocketd)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
test "$(cd pocketd && cargo test -p pocketd --test tmux 2>&1 | grep -c '\.\.\. ok$')" -eq 7
grep -q 'pub async fn detect(session: &str) -> Value' pocketd/crates/pocketd/src/backend.rs
grep -q 'pub fn hc_socket(session: &str) -> Result<PathBuf, hc::HcError>' pocketd/crates/pocketd/src/backend.rs
grep -q 'Command::Backends { session }' pocketd/crates/pocketd/src/main.rs
d=$(mktemp -d) && mkdir "$d/bin" && out=$(env -i PATH="$d/bin" HOME="$d" POCKET_HC_SOCKET="$d/x.sock" pocketd/target/debug/pocketd backends) && rm -rf "$d"
test "$out" = '{"hc":{"installed":false,"running":false},"tmux":{"installed":false,"server":false,"version":null}}'
echo "plan 05 ok"
```
