# 04. The tmux runner: `Tmux::run`, bounded, by argv

**Scope:** `pocketd/crates/pocketd/src/tmux.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §B ("tokio process argv ... Bound reads,
timeouts and stderr"). Names come from `00-contracts.md` ("Runner" and "Errors" rows):
`pub struct Tmux`, `Tmux::from_env()`, `pub async fn run(&self, args: &[&str]) -> Result<String, TmuxError>`,
`pub enum TmuxError { Missing, NoServer, NoPane, Failed(String), Timeout }`, `TMUX_TIMEOUT`, `MAX_OUTPUT`.

**Prerequisites:** plan 01 is done (must print `ok`):

```sh
grep -q 'pub fn stop_key(kind: AgentKind)' pocketd/crates/pocketd/src/tmux.rs && ! grep -q 'pub struct Tmux' pocketd/crates/pocketd/src/tmux.rs && echo ok
```

## What tmux says (measured, tmux 3.5a, 2026-12-15)

| Situation | exit | stderr, first line |
|---|---|---|
| no server, default socket | 1 | `no server running on /tmp/tmux-1000/default` |
| no server, socket file gone | 1 | `error connecting to /tmp/tmux-1000/x (No such file or directory)` |
| `capture-pane -t %99` / `kill-pane -t %99` | 1 | `can't find pane: %99` |

## Rules

1. `Tmux::from_env()` reads `POCKET_TMUX` (the binary; unset or empty → `tmux`, found on
   `PATH`) and `POCKET_TMUX_TIMEOUT_MS` (a whole number > 0 of milliseconds; unset, `0`, negative
   or not a number → `TMUX_TIMEOUT`, 3 s). The env-free part is `fn from_vars`, which the tests
   call, so no test changes the process environment.
2. `run(args)` starts the binary with `args` as separate arguments (never a shell string),
   stdin closed (`Stdio::null()`), stdout and stderr piped, `kill_on_drop(true)`.
3. Spawn fails with "not found" → `Missing`; any other spawn error → `Failed("cannot run tmux: <error>")`.
4. stdout and stderr are read at the same time. stdout over `MAX_OUTPUT` (4 MiB) bytes →
   `Failed("tmux printed more than 4194304 bytes")` and the process is killed (dropped).
5. The whole run (reading and waiting) is bounded by the timeout → `Timeout`, and the process is
   killed (dropping the future drops the child; `kill_on_drop` ends it).
6. Exit 0 → `Ok(stdout)` (lossy UTF-8). Otherwise look at the first line of stderr, trimmed:
   starts with `no server running on` or `error connecting to` → `NoServer`; starts with
   `can't find pane` → `NoPane`; empty → `Failed("tmux failed (<exit status>)")`, e.g.
   `tmux failed (exit status: 3)`; else `Failed(<that line cut to 200 characters>)`.

## Tests: fake tmux binaries

Each test writes a `#!/bin/sh` script named `tmux` into a temp dir and runs it through
`Tmux::from_vars`. Writing an executable and running it at once can fail with "Text file busy"
(error 26) when another test thread forks at that moment; the helper `fake` therefore runs the
script once with `FAKE_PROBE=1` (which makes it exit 0 at once) until that error is gone. That
loop is part of the test code below; copy it as it is. The hang test uses a 200 ms timeout and
`exec sleep 600` (killed by the timeout); it takes no fixed sleep.

## Steps

- [ ] 1. **Add the failing tests.** In `pocketd/crates/pocketd/src/tmux.rs` the `mod tests`
  block is the end of the file: its last line is a lone `}`. Right BEFORE that last `}` (after
  the closing `}` of `fn the_stop_key_is_esc_for_agents_and_ctrl_c_for_shells`), insert:

```rust

    /// An executable `tmux` in `dir` running `body` with `sh`. It is run once before it is
    /// returned, until the kernel lets it run: while another test's child still holds the
    /// file open for writing, running it fails with "Text file busy".
    fn fake(dir: &std::path::Path, body: &str) -> OsString {
        use std::os::unix::fs::PermissionsExt;
        let path = dir.join("tmux");
        let script = format!("#!/bin/sh\n[ -n \"$FAKE_PROBE\" ] && exit 0\n{body}\n");
        std::fs::write(&path, script).unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).unwrap();
        loop {
            match std::process::Command::new(&path)
                .env("FAKE_PROBE", "1")
                .status()
            {
                Err(e) if e.raw_os_error() == Some(26) => std::thread::yield_now(),
                other => break assert!(other.unwrap().success()),
            }
        }
        path.into_os_string()
    }

    fn tmux(dir: &std::path::Path, body: &str) -> Tmux {
        Tmux::from_vars(Some(fake(dir, body)), None)
    }

    #[tokio::test]
    async fn arguments_reach_tmux_one_by_one_and_stdout_comes_back() {
        let dir = tempfile::tempdir().unwrap();
        let t = tmux(dir.path(), r#"printf '%s\n' "$@""#);
        let out = t.run(&["list-panes", "-F", "#{pane_id} x;$(y)"]).await;
        assert_eq!(out, Ok("list-panes\n-F\n#{pane_id} x;$(y)\n".to_string()));
    }

    #[tokio::test]
    async fn stdin_is_closed() {
        let dir = tempfile::tempdir().unwrap();
        let t = tmux(dir.path(), "cat; echo done");
        assert_eq!(t.run(&[]).await, Ok("done\n".to_string()));
    }

    #[tokio::test]
    async fn a_missing_binary_is_missing() {
        let dir = tempfile::tempdir().unwrap();
        let t = Tmux::from_vars(Some(dir.path().join("nothing").into_os_string()), None);
        assert_eq!(t.run(&["-V"]).await, Err(TmuxError::Missing));
    }

    #[tokio::test]
    async fn stderr_says_which_error_it_is() {
        let dir = tempfile::tempdir().unwrap();
        let cases = [
            (
                "no server running on /tmp/tmux-1000/default",
                TmuxError::NoServer,
            ),
            (
                "error connecting to /tmp/tmux-1000/default (No such file or directory)",
                TmuxError::NoServer,
            ),
            ("can't find pane: %99", TmuxError::NoPane),
            (
                "unknown command: frobnicate",
                TmuxError::Failed("unknown command: frobnicate".into()),
            ),
        ];
        for (stderr, want) in cases {
            let t = tmux(
                dir.path(),
                &format!("echo \"{stderr}\" >&2; echo second >&2; exit 1"),
            );
            assert_eq!(t.run(&["x"]).await, Err(want), "{stderr}");
        }
        let t = tmux(dir.path(), "exit 3");
        assert_eq!(
            t.run(&[]).await,
            Err(TmuxError::Failed("tmux failed (exit status: 3)".into()))
        );
    }

    #[tokio::test]
    async fn a_long_stderr_line_is_cut() {
        let dir = tempfile::tempdir().unwrap();
        let t = tmux(dir.path(), "head -c 300 /dev/zero | tr '\\0' x >&2; exit 1");
        assert_eq!(t.run(&[]).await, Err(TmuxError::Failed("x".repeat(200))));
    }

    #[tokio::test]
    async fn a_tmux_that_hangs_times_out() {
        let dir = tempfile::tempdir().unwrap();
        let t = Tmux::from_vars(Some(fake(dir.path(), "exec sleep 600")), Some("200".into()));
        assert_eq!(t.run(&["list-sessions"]).await, Err(TmuxError::Timeout));
    }

    #[tokio::test]
    async fn endless_output_is_cut_off() {
        let dir = tempfile::tempdir().unwrap();
        let t = tmux(dir.path(), "exec yes xxxxxxxxxxxxxxx");
        assert_eq!(
            t.run(&[]).await,
            Err(TmuxError::Failed(format!(
                "tmux printed more than {MAX_OUTPUT} bytes"
            )))
        );
    }

    #[test]
    fn the_environment_names_the_binary_and_the_timeout() {
        let t = Tmux::from_vars(None, None);
        assert_eq!(
            (t.program.as_os_str(), t.timeout),
            ("tmux".as_ref(), TMUX_TIMEOUT)
        );
        let t = Tmux::from_vars(Some("/x/tmux".into()), Some("250".into()));
        assert_eq!(
            (t.program.as_os_str(), t.timeout),
            ("/x/tmux".as_ref(), Duration::from_millis(250))
        );
        for bad in ["", "0", "-5", "soon"] {
            assert_eq!(
                Tmux::from_vars(None, Some(bad.into())).timeout,
                TMUX_TIMEOUT
            );
        }
        assert_eq!(Tmux::from_vars(Some("".into()), None).program, "tmux");
    }
```

  Check: the tests do not compile yet (`Tmux`, `TmuxError`, `MAX_OUTPUT` are missing):

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd -- tmux::) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **Imports.** At the top of `pocketd/crates/pocketd/src/tmux.rs`, replace the two lines

```rust
use agents::AgentKind;
use std::collections::HashMap;
```

  with:

```rust
use agents::AgentKind;
use std::collections::HashMap;
use std::ffi::OsString;
use std::process::Stdio;
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncReadExt};
```

- [ ] 3. **The runner.** In the same file, insert right BEFORE the line `#[cfg(test)]` (after
  the closing `}` of `pub fn stop_key`), leaving one blank line on each side:

```rust
/// How long one tmux command may take; `POCKET_TMUX_TIMEOUT_MS` changes it (tests).
pub const TMUX_TIMEOUT: Duration = Duration::from_secs(3);
/// The most stdout one tmux command may print (a long scrollback read).
pub const MAX_OUTPUT: usize = 4 * 1024 * 1024;
/// The most of stderr's first line kept for an error message, in characters.
const STDERR_LINE: usize = 200;

/// Why a tmux command gave no answer.
#[derive(Debug, Clone, PartialEq)]
pub enum TmuxError {
    /// The tmux binary is not there.
    Missing,
    /// No tmux server is running (nothing to list; never started by pocketd).
    NoServer,
    /// The pane named is gone.
    NoPane,
    /// tmux said something else went wrong: its first line of stderr.
    Failed(String),
    /// No answer within the timeout; the command was killed.
    Timeout,
}

/// Runs the tmux binary by argv, bounded in time and output. Never through a shell.
pub struct Tmux {
    program: OsString,
    timeout: Duration,
}

impl Tmux {
    /// `tmux` from `PATH`; `POCKET_TMUX` names another binary and `POCKET_TMUX_TIMEOUT_MS`
    /// another timeout (tests).
    pub fn from_env() -> Tmux {
        Tmux::from_vars(
            std::env::var_os("POCKET_TMUX"),
            std::env::var("POCKET_TMUX_TIMEOUT_MS").ok(),
        )
    }

    fn from_vars(program: Option<OsString>, timeout_ms: Option<String>) -> Tmux {
        let timeout = timeout_ms
            .and_then(|ms| ms.parse::<u64>().ok())
            .filter(|ms| *ms > 0)
            .map_or(TMUX_TIMEOUT, Duration::from_millis);
        Tmux {
            program: program
                .filter(|p| !p.is_empty())
                .unwrap_or_else(|| "tmux".into()),
            timeout,
        }
    }

    /// Run `tmux <args>` and return its stdout. stdin is closed; the process is killed
    /// when the timeout passes or stdout goes past [`MAX_OUTPUT`].
    pub async fn run(&self, args: &[&str]) -> Result<String, TmuxError> {
        let mut child = tokio::process::Command::new(&self.program)
            .args(args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true)
            .spawn()
            .map_err(|e| match e.kind() {
                std::io::ErrorKind::NotFound => TmuxError::Missing,
                _ => TmuxError::Failed(format!("cannot run tmux: {e}")),
            })?;
        let (Some(stdout), Some(stderr)) = (child.stdout.take(), child.stderr.take()) else {
            return Err(TmuxError::Failed("no pipes to tmux".into()));
        };
        let work = async {
            let (out, err) = tokio::join!(
                read_capped(stdout, MAX_OUTPUT),
                read_capped(stderr, 64 * 1024)
            );
            let out = out.ok_or_else(|| {
                TmuxError::Failed(format!("tmux printed more than {MAX_OUTPUT} bytes"))
            })?;
            let status = child
                .wait()
                .await
                .map_err(|e| TmuxError::Failed(e.to_string()))?;
            if status.success() {
                return Ok(String::from_utf8_lossy(&out).into_owned());
            }
            Err(classify(&err.unwrap_or_default(), status))
        };
        // On a timeout `work` is dropped with the child: kill_on_drop ends it.
        tokio::time::timeout(self.timeout, work)
            .await
            .unwrap_or(Err(TmuxError::Timeout))
    }
}

/// Everything `r` gives until it ends, or `None` once it gives more than `cap` bytes.
async fn read_capped(r: impl AsyncRead + Unpin, cap: usize) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    r.take(cap as u64 + 1).read_to_end(&mut out).await.ok()?;
    (out.len() <= cap).then_some(out)
}

/// What a failed tmux command's stderr means.
fn classify(stderr: &[u8], status: std::process::ExitStatus) -> TmuxError {
    let text = String::from_utf8_lossy(stderr);
    let line = text.lines().next().unwrap_or("").trim();
    if line.starts_with("no server running on") || line.starts_with("error connecting to") {
        TmuxError::NoServer
    } else if line.starts_with("can't find pane") {
        TmuxError::NoPane
    } else if line.is_empty() {
        TmuxError::Failed(format!("tmux failed ({status})"))
    } else {
        TmuxError::Failed(line.chars().take(STDERR_LINE).collect())
    }
}
```

  Check: all tmux tests pass (6 from plan 01, 8 new):

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd -- tmux::)
```

- [ ] 4. **Format and lint.** Run `(cd pocketd && cargo fmt)` then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`. The `#![allow(dead_code)]` at the
  top of `tmux.rs` stays (plan 01 put it there; nothing calls `Tmux` until plan 05). Add no other
  `allow`. If clippy complains about code this plan added, fix the code.

## Final check

```sh
set -e
(cd pocketd && cargo test -p pocketd --bin pocketd)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
test "$(cd pocketd && cargo test -p pocketd --bin pocketd -- tmux:: 2>&1 | grep -c '^test tmux::tests::.* ok$')" -eq 14
grep -q 'pub async fn run(&self, args: &\[&str\]) -> Result<String, TmuxError>' pocketd/crates/pocketd/src/tmux.rs
grep -q 'pub const TMUX_TIMEOUT: Duration = Duration::from_secs(3);' pocketd/crates/pocketd/src/tmux.rs
grep -q 'pub const MAX_OUTPUT: usize = 4 \* 1024 \* 1024;' pocketd/crates/pocketd/src/tmux.rs
grep -q 'kill_on_drop(true)' pocketd/crates/pocketd/src/tmux.rs
grep -q 'POCKET_TMUX_TIMEOUT_MS' pocketd/crates/pocketd/src/tmux.rs
test "$(grep -c 'allow(' pocketd/crates/pocketd/src/tmux.rs)" -eq 1
echo "plan 04 ok"
```
