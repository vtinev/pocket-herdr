# 12. Reading a tmux pane: `screen.read`, the chat's live part and its history

**Scope:** `pocketd/crates/pocketd/src/tmux.rs`, `pocketd/crates/pocketd/src/serve.rs`,
`pocketd/crates/pocketd/src/wire_io.rs`, `pocketd/crates/pocketd/tests/tmux.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §B ("read a screen with `capture-pane -p -e
-t <pane id>` ... Revalidate server lifetime, pane and process before exposing output ... Test
... replacement mid-subscription") with `00-contracts.md` ("Operations": `capture`,
`identity`; "Error codes": `TMUX_ERROR`). Typing, keys, stop and end stay `UNSUPPORTED`.

**Prerequisites:** plan 11 is done (must print `ok`):

```sh
grep -q 'async fn publish(&mut self)' pocketd/crates/pocketd/src/serve.rs && grep -q 'fn a_tmux_pane_cannot_be_read_yet' pocketd/crates/pocketd/tests/tmux.rs && ! grep -q 'TMUX_ERROR' pocketd/crates/pocketd/src/wire_io.rs && tmux -V && echo ok
```

`serve.rs` is about 3,000 lines: never read it whole. Every change to the source files is made
by the script in step 2, which checks each piece of old text first and writes nothing unless all
match.

## Measured (tmux 3.5a, 2026-12-15)

| Fact | Consequence |
|---|---|
| `display-message -p -t %9 '#{pid} #{start_time} #{pane_id} #{pane_pid}'` for a pane that does not exist: exit 0, prints `<pid> <start>  ` (pane fields empty) | the identity query asks `#{pane_id}` too and must get `%<n>` back, else the pane is gone |
| `capture-pane -t %9`, `send-keys -t %9`, `kill-pane -t %9`: exit 1, `can't find pane: %9` | `NoPane` |
| `respawn-pane -k` keeps the pane id and starts another process | the `tmux-pane-pid` label catches it |
| `capture-pane -p -t %0 -S -5` on a pane without history: the 24 visible lines | `lines` > 0 adds history above the screen when there is some |

## Rules

1. `IDENTITY_FORMAT = "#{pid} #{start_time} #{pane_id} #{pane_pid}"`. `parse_identity(text, pane)`
   reads the first line: not 4 space-separated fields → `Failed("unreadable pane identity: <line>")`;
   field 3 not `%<pane>` (empty, or another pane) → `NoPane`; pid, start or pane pid not a
   number (pids > 0) → `Failed(..)`; else `(Server, pane_pid)`.
2. `PaneId { pane, server, pane_pid }` is who a listed pane is: `PaneId::of(record)` takes the
   address's pane number and the `tmux-server` / `tmux-pane-pid` labels; `None` for any other
   record (a herdr-core one).
3. `Tmux::capture(pane, lines, escapes)` runs `capture-pane -p -t %<pane>`, then `-e` when
   `escapes`, then `-S -<lines>` when `lines` > 0. `identity(pane)` runs
   `display-message -p -t %<pane> IDENTITY_FORMAT`. `check(id)`: `Ok` only when the server's
   label and the pane pid equal the record's, else `NoPane`. `read(id, lines, escapes)`:
   FIRST capture, THEN check, so text of a pane replaced meanwhile is never shown as the listed
   one's. `Tmux` derives `Clone`.
4. `term_read` for a `tmux-` address: the pane's `PaneId` from the table (not listed →
   `NO_SUCH_TERMINAL`, "no pane tmux-<n>"), then `tmux.read(id, lines, false)`. Errors through
   `tmux_error`: `NoPane` → `NO_SUCH_TERMINAL` ("this pane is gone or was replaced");
   `Missing`/`NoServer`/`Failed(m)`/`Timeout` → `TMUX_ERROR` (-32051, new in `wire_io.rs`) with
   data `{"kind": "missing" | "no_server" | "failed" | "timeout"}` and the messages "tmux is not
   installed", "tmux is not running", `m`, "tmux did not answer". `screen.read`, prompts and
   guards all read through `term_read`, so they now work on panes.
5. The chat's live part (`poll_live`): for a record with a `PaneId`, the spawned task reads
   `tmux.read(id, LIVE_READ_LINES, false)` instead of herdr-core. tmux reports no phase, so an
   agent counts as possibly mid-turn (`live_phase`) when it is `Working`, or `Unknown` in a tmux
   pane; `live_text` then decides from the screen. `live_read` uses the same test.
6. Chat history needs nothing new: the record's foreground (plan 10) finds the agent's log.
   When the pane's agent is replaced (the server restarted, `%0` is another process), the next
   poll forgets the log and the open chat is emptied, as for herdr-core.
7. The old test `a_tmux_pane_cannot_be_read_yet` becomes `a_pane_that_is_not_listed_is_no_terminal`
   (step 1 does it): a pane that is not in the list is `-32040`.

## Test table

| Test | Expected |
|---|---|
| `parse_identity("9 100 %3 55\n", 3)` | `Ok((9-100, 55))` |
| `parse_identity("9 100  \n", 3)`, `("9 100 %4 55\n", 3)` | `Err(NoPane)` |
| `parse_identity("x 100 %3 55\n", 3)` | `Err(Failed("unreadable pane identity: x 100 %3 55"))` |
| `read(id, 120, true)` with a fake | calls `capture-pane -p -t %3 -e -S -120`, then `display-message -p -t %3 <IDENTITY_FORMAT>` |
| identity `9 100 %3 56` / `8 100 %3 55` / `9 101 %3 55` / `9 100  ` for a record `9-100`, 55 | `Err(NoPane)` |
| fake tmux that answers only `list-panes`; `screen.read tmux-1` | `-32051`, `{"kind": "failed"}`, "unexpected: capture-pane -p -t %1" |
| real: listed pane read; respawned; other server, same `%0`; `tmux-5` | text; `-32040`; `-32040`; `-32040` |
| real: `bash -c 'exec -a claude sleep …'` with `~/.claude/sessions/<pid>.json` | kind claude; `chat.subscribe` gives the log's message |
| real: server restarted under an open chat, new agent at `%0` | `chat.events` with `events: []`, cursor file `""` |
| real: fake Claude printed `fixtures/claude/live/04-status-reading.txt` | `chat.live` text = `live_text(Claude, fixture)` |

## Steps

- [ ] 1. **Add the failing tests.** Run this from the repo root exactly as written. If it
  stops with "expected N match(es), found M; nothing written", the files are not in the state
  this plan expects: stop and report; do not edit around it.

```sh
python3 -I - <<'PY'
import pathlib, sys

DONE = {}


def apply(path, edits):
    # Checks every edit first; nothing is written unless all of them, in every file, match.
    path = pathlib.Path(path)
    text = DONE.get(path, path.read_text())
    for n, (old, new, count) in enumerate(edits, 1):
        found = text.count(old)
        if found != count:
            sys.exit(f"{path} edit {n}: expected {count} match(es), found {found}; nothing written:\n{old}")
        text = text.replace(old, new)
    DONE[path] = text


def write_all():
    for path, text in DONE.items():
        path.write_text(text)
        print(f"{path}: written")

TMUX = "pocketd/crates/pocketd/src/tmux.rs"
TESTS = "pocketd/crates/pocketd/tests/tmux.rs"

# Unit tests: the identity line, the capture arguments, the check.
apply(TMUX, [
    (
        """    /// A fake `/proc` entry for `pid`: its `stat` (process group `tpgid` in front of its""",
        r'''    #[test]
    fn the_identity_line_must_name_the_pane_asked_for() {
        let server = Server { pid: 9, start: 100 };
        assert_eq!(parse_identity("9 100 %3 55\n", 3), Ok((server, 55)));
        // A pane that is gone: tmux still answers, with the pane's fields empty.
        assert_eq!(parse_identity("9 100  \n", 3), Err(TmuxError::NoPane));
        assert_eq!(parse_identity("9 100 %4 55\n", 3), Err(TmuxError::NoPane));
        assert_eq!(
            parse_identity("x 100 %3 55\n", 3),
            Err(TmuxError::Failed("unreadable pane identity: x 100 %3 55".into()))
        );
        assert_eq!(
            parse_identity("", 3),
            Err(TmuxError::Failed("unreadable pane identity: ".into()))
        );
    }

    #[test]
    fn a_pane_id_comes_from_a_tmux_record_only() {
        let dir = tempfile::tempdir().unwrap();
        let t = terminal(&row(3, 55, false), None, &Proc::at(dir.path()));
        assert_eq!(
            PaneId::of(&t),
            Some(PaneId {
                pane: 3,
                server: "9-100".into(),
                pane_pid: "55".into()
            })
        );
        let mut hc = t.clone();
        hc.address = "t3".into();
        assert_eq!(PaneId::of(&hc), None);
        let mut unlabelled = t;
        unlabelled.labels.remove("tmux-server");
        assert_eq!(PaneId::of(&unlabelled), None);
    }

    #[tokio::test]
    async fn a_read_captures_then_checks_the_pane_is_still_the_listed_one() {
        let dir = tempfile::tempdir().unwrap();
        let log = dir.path().join("calls");
        let t = tmux(
            dir.path(),
            &format!(
                "printf '%s ' \"$@\" >> '{}'; echo >> '{}'
case \"$1\" in
  capture-pane) echo 'screen text' ;;
  display-message) cat '{}' ;;
esac",
                log.display(),
                log.display(),
                dir.path().join("identity").display()
            ),
        );
        let id = PaneId {
            pane: 3,
            server: "9-100".into(),
            pane_pid: "55".into(),
        };
        std::fs::write(dir.path().join("identity"), "9 100 %3 55\n").unwrap();
        assert_eq!(t.read(&id, 0, false).await, Ok("screen text\n".into()));
        assert_eq!(t.read(&id, 120, true).await, Ok("screen text\n".into()));
        assert_eq!(
            calls(dir.path()),
            [
                "capture-pane -p -t %3 ".to_string(),
                format!("display-message -p -t %3 {IDENTITY_FORMAT} "),
                "capture-pane -p -t %3 -e -S -120 ".to_string(),
                format!("display-message -p -t %3 {IDENTITY_FORMAT} "),
            ]
        );
        // Respawned (another process) or another server: not the listed pane.
        for other in ["9 100 %3 56\n", "8 100 %3 55\n", "9 101 %3 55\n", "9 100  \n"] {
            std::fs::write(dir.path().join("identity"), other).unwrap();
            assert_eq!(t.read(&id, 0, false).await, Err(TmuxError::NoPane), "{other}");
        }
    }

    /// A fake `/proc` entry for `pid`: its `stat` (process group `tpgid` in front of its''',
        1,
    ),
])

apply(TESTS, [
    # The old "cannot be read yet" test: a pane not in the list is no terminal at all.
    (
        """#[test]
fn a_tmux_pane_cannot_be_read_yet() {
    let dir = tempfile::tempdir().unwrap();
    for backend in ["tmux", "both"] {
        let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), backend);
        phone.hello();
        let r = phone.call("screen.read", json!({"terminal": "tmux-3"}));
        assert_unsupported(&r, "screen");
    }
""",
        """#[test]
fn a_pane_that_is_not_listed_is_no_terminal() {
    let dir = tempfile::tempdir().unwrap();
    for backend in ["tmux", "both"] {
        let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), backend);
        phone.hello();
        let r = phone.call("screen.read", json!({"terminal": "tmux-3"}));
        assert_eq!(r["error"]["code"], -32040, "{r}");
    }
""",
        1,
    ),
    # The harness for real tmux behind pocketd, after `impl Drop for PrivateTmux`.
    (
        """impl Drop for PrivateTmux {
    fn drop(&mut self) {
        let _ = self.tmux(&["kill-server"]);
    }
}
""",
        r'''impl Drop for PrivateTmux {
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
''',
        1,
    ),
    # The new tests, before the stop/end test.
    (
        """#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {""",
        r'''#[test]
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
    private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "sh", "-c", &first]);
    private.wait_text("%0", "first-pane");
    // No poll: the phone's list stays the one hello took.
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("screen.read", json!({"terminal": "tmux-0"}));
    assert!(r["result"]["text"].as_str().unwrap().contains("first-pane"), "{r}");
    assert_eq!(r["result"]["screen_hash"].as_str().unwrap().len(), 16, "{r}");

    // The same pane, another process (respawned): never read as the listed one.
    let again = shown("respawned");
    private.run(&["respawn-pane", "-k", "-t", "%0", "--", "sh", "-c", &again]);
    private.wait_text("%0", "respawned");
    let r = phone.call("screen.read", json!({"terminal": "tmux-0"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");

    // Another server, whose first pane has the same id.
    private.stop();
    let other = shown("other-server");
    private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "sh", "-c", &other]);
    private.wait_text("%0", "other-server");
    let r = phone.call("screen.read", json!({"terminal": "tmux-0"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");
    let r = phone.call("screen.read", json!({"terminal": "tmux-5"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");

    // Listed again: the new pane is read.
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("screen.read", json!({"terminal": "tmux-0", "lines": 50}));
    assert!(r["result"]["text"].as_str().unwrap().contains("other-server"), "{r}");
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
    private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "bash", "-c", "exec -a claude sleep 100003"]);
    let pid = private.wait_for("%0", "claude");
    claude_session(dir.path(), pid, &cwd, "s1", &[&user_line("u1", "hello from the pane")]);
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["result"]["agents"][0]["kind"], "claude", "{r}");
    assert_eq!(r["result"]["agents"][0]["terminal"], "tmux-0");
    let r = phone.call("chat.subscribe", json!({"terminal": "tmux-0"}));
    assert_eq!(texts(&r["result"]["events"]), ["hello from the pane"], "{r}");
}

#[test]
fn real_a_new_agent_under_a_reused_pane_id_empties_the_open_chat() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "bash", "-c", "exec -a claude sleep 100004"]);
    let pid = private.wait_for("%0", "claude");
    claude_session(dir.path(), pid, &cwd, "s1", &[&user_line("u1", "the first agent")]);
    let mut phone = serve_real(dir.path(), &private, "tmux", "20");
    phone.hello();
    let r = phone.call("chat.subscribe", json!({"terminal": "tmux-0"}));
    assert_eq!(texts(&r["result"]["events"]), ["the first agent"], "{r}");

    // The server restarts; its first pane is `%0` again, with another agent in it.
    private.stop();
    private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "bash", "-c", "exec -a claude sleep 100005"]);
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
        "new-session", "-d", "-s", "a", "-x", "200", "-y", "120", "-c", &cwd, "--", "bash", "-c",
        "cat \"$0\"; exec -a claude sleep 100006", &file,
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

#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {''',
        1,
    ),
])

write_all()
PY
```

  Check: it does not compile yet (`parse_identity`, `PaneId`, `read` are missing):

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd tmux:: 2>&1 | grep -c '^error') ; echo "(expected: a number above 0)"
```

- [ ] 2. **Apply the changes.** Run this from the repo root exactly as written (same rule as
  step 1):

```sh
python3 -I - <<'PY'
import pathlib, sys

DONE = {}


def apply(path, edits):
    # Checks every edit first; nothing is written unless all of them, in every file, match.
    path = pathlib.Path(path)
    text = DONE.get(path, path.read_text())
    for n, (old, new, count) in enumerate(edits, 1):
        found = text.count(old)
        if found != count:
            sys.exit(f"{path} edit {n}: expected {count} match(es), found {found}; nothing written:\n{old}")
        text = text.replace(old, new)
    DONE[path] = text


def write_all():
    for path, text in DONE.items():
        path.write_text(text)
        print(f"{path}: written")

TMUX = "pocketd/crates/pocketd/src/tmux.rs"
SERVE = "pocketd/crates/pocketd/src/serve.rs"
WIRE = "pocketd/crates/pocketd/src/wire_io.rs"

apply(TMUX, [
    # 1. The identity format, after TITLE_FORMAT.
    (
        """pub const TITLE_FORMAT: &str = "#{pane_id} #{pane_title}";
""",
        """pub const TITLE_FORMAT: &str = "#{pane_id} #{pane_title}";
/// A pane's server and process, with the pane id to prove tmux found it: for a pane that
/// is gone `display-message` still answers (exit 0), with the pane's fields empty.
pub const IDENTITY_FORMAT: &str = "#{pid} #{start_time} #{pane_id} #{pane_pid}";
""",
        1,
    ),
    # 2. Parsing it, and who a listed pane is: after `parse_titles`.
    (
        """/// The terminal record of a pane, so everything built on herdr-core's records works on""",
        """/// One line of `display-message -p IDENTITY_FORMAT` asked of pane `pane`: its server and
/// its process. `NoPane` when the line names no pane or another one.
fn parse_identity(text: &str, pane: u32) -> Result<(Server, i32), TmuxError> {
    let line = text.lines().next().unwrap_or("");
    let unreadable = || {
        let shown: String = line.chars().take(STDERR_LINE).collect();
        TmuxError::Failed(format!("unreadable pane identity: {shown}"))
    };
    let f: Vec<&str> = line.split(' ').collect();
    if f.len() != 4 {
        return Err(unreadable());
    }
    if pane_number(f[2]) != Some(pane) {
        return Err(TmuxError::NoPane);
    }
    let pid: i32 = f[0].parse().ok().filter(|p| *p > 0).ok_or_else(unreadable)?;
    let start: u64 = f[1].parse().map_err(|_| unreadable())?;
    let pane_pid: i32 = f[3].parse().ok().filter(|p| *p > 0).ok_or_else(unreadable)?;
    Ok((Server { pid, start }, pane_pid))
}

/// Who a listed pane is: its number, and the server and process its record names (the
/// `tmux-server` and `tmux-pane-pid` labels).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PaneId {
    pub pane: u32,
    pub server: String,
    pub pane_pid: String,
}

impl PaneId {
    /// The identity a tmux pane's record names; `None` for any other record.
    pub fn of(t: &Terminal) -> Option<PaneId> {
        Some(PaneId {
            pane: pane_of(&t.address)?,
            server: t.labels.get("tmux-server")?.clone(),
            pane_pid: t.labels.get("tmux-pane-pid")?.clone(),
        })
    }
}

/// The terminal record of a pane, so everything built on herdr-core's records works on""",
        1,
    ),
    # 3. Tmux is cloned into reads done off the session loop.
    (
        """/// Runs the tmux binary by argv, bounded in time and output. Never through a shell.
pub struct Tmux {""",
        """/// Runs the tmux binary by argv, bounded in time and output. Never through a shell.
#[derive(Clone)]
pub struct Tmux {""",
        1,
    ),
    # 4. capture, identity, check and read: after `list`.
    (
        """                terminal(r, title, proc)
            })
            .collect())
    }
}
""",
        """                terminal(r, title, proc)
            })
            .collect())
    }

    /// The text of pane `pane`: its visible screen, with the last `lines` of history above
    /// it when `lines` > 0; colours and attributes as escape sequences when `escapes`.
    pub async fn capture(&self, pane: u32, lines: u64, escapes: bool) -> Result<String, TmuxError> {
        let target = format!("%{pane}");
        let start = format!("-{lines}");
        let mut args = vec!["capture-pane", "-p", "-t", target.as_str()];
        if escapes {
            args.push("-e");
        }
        if lines > 0 {
            args.extend(["-S", start.as_str()]);
        }
        self.run(&args).await
    }

    /// The server and the process of pane `pane` now.
    pub async fn identity(&self, pane: u32) -> Result<(Server, i32), TmuxError> {
        let target = format!("%{pane}");
        let text = self
            .run(&["display-message", "-p", "-t", &target, IDENTITY_FORMAT])
            .await?;
        parse_identity(&text, pane)
    }

    /// `Ok` while pane `id.pane` is still the one its record names: the same server (not
    /// restarted) and the same process (not respawned). Else `NoPane`.
    pub async fn check(&self, id: &PaneId) -> Result<(), TmuxError> {
        let (server, pane_pid) = self.identity(id.pane).await?;
        if server.label() == id.server && pane_pid.to_string() == id.pane_pid {
            Ok(())
        } else {
            Err(TmuxError::NoPane)
        }
    }

    /// [`Tmux::capture`] of the pane `id` names, checked after the capture: text of a pane
    /// replaced meanwhile is never shown as this one's (`NoPane`).
    pub async fn read(&self, id: &PaneId, lines: u64, escapes: bool) -> Result<String, TmuxError> {
        let text = self.capture(id.pane, lines, escapes).await?;
        self.check(id).await?;
        Ok(text)
    }
}
""",
        1,
    ),
])

apply(WIRE, [
    (
        "pub const UNSUPPORTED: i64 = -32045;\n",
        "pub const UNSUPPORTED: i64 = -32045;\n"
        "/// tmux failed: data `{\"kind\": \"missing\" | \"no_server\" | \"failed\" | \"timeout\"}`.\n"
        "pub const TMUX_ERROR: i64 = -32051;\n",
        1,
    ),
])

apply(SERVE, [
    # 5. Imports.
    (
        "use crate::tmux::Tmux;\n",
        "use crate::tmux::{PaneId, Tmux, TmuxError};\n",
        1,
    ),
    # 6. term_read reads a pane through tmux, checked against its record.
    (
        """        if t.starts_with("tmux-") {
            return Err(unsupported("screen"));
        }
""",
        """        if t.starts_with("tmux-") {
            let pane = self.pane_id(t)?;
            return self.tmux.read(&pane, lines, false).await.map_err(tmux_error);
        }
""",
        1,
    ),
    (
        """    /// Types `bytes` into `t`. A failure says whether they may have landed""",
        """    /// Who the pane at `t` is, as the list last said (tmux is not asked here).
    fn pane_id(&self, t: &str) -> Result<PaneId, RpcError> {
        self.table
            .terminal(t)
            .and_then(PaneId::of)
            .ok_or_else(|| RpcError::new(NO_SUCH_TERMINAL, format!("no pane {t}")))
    }

    /// Types `bytes` into `t`. A failure says whether they may have landed""",
        1,
    ),
    # 7. The live part: a tmux pane is read through tmux, off the session loop too.
    (
        """            match self.table.agent(&terminal) {
                Some(a) if a.phase == Phase::Working && agents::live::has_live(a.kind) => {
                    if reading {
                        continue;
                    }
                    if let Some(sub) = self.subs.get_mut(&id) {
                        sub.live_reading = true;
                    }
                    let (kind, socket, input) = (a.kind, self.socket.clone(), self.input.clone());
                    tokio::spawn(async move {
                        let text = match Hc::connect(&socket).await {
                            Ok(hc) => match hc
                                .call::<hc::types::ReadResult>(
                                    "terminal.read",
                                    json!({"terminal": terminal, "lines": LIVE_READ_LINES}),
                                )
                                .await
                            {
                                Ok(r) => agents::live::live_text(kind, &r.text),
                                Err(e) => {
                                    // Old text would stay up as if it were current.
                                    eprintln!(
                                        "pocketd: reading the screen of {terminal} failed: {e}"
                                    );
                                    None
                                }
                            },
                            Err(_) => None,
                        };
                        let _ = input.send(Input::Live { sub: id, text });
                    });
                }
""",
        """            match self.table.agent(&terminal) {
                Some(a) if live_phase(a) && agents::live::has_live(a.kind) => {
                    if reading {
                        continue;
                    }
                    if let Some(sub) = self.subs.get_mut(&id) {
                        sub.live_reading = true;
                    }
                    let (kind, socket, input) = (a.kind, self.socket.clone(), self.input.clone());
                    // A tmux pane is read through tmux, checked against its record.
                    let pane = self
                        .table
                        .terminal(&terminal)
                        .and_then(PaneId::of)
                        .map(|p| (self.tmux.clone(), p));
                    tokio::spawn(async move {
                        let text = match pane {
                            Some((tmux, pane)) => {
                                match tmux.read(&pane, LIVE_READ_LINES, false).await {
                                    Ok(text) => agents::live::live_text(kind, &text),
                                    Err(e) => {
                                        eprintln!(
                                            "pocketd: reading the screen of {terminal} failed: {e:?}"
                                        );
                                        None
                                    }
                                }
                            }
                            None => match Hc::connect(&socket).await {
                                Ok(hc) => match hc
                                    .call::<hc::types::ReadResult>(
                                        "terminal.read",
                                        json!({"terminal": terminal, "lines": LIVE_READ_LINES}),
                                    )
                                    .await
                                {
                                    Ok(r) => agents::live::live_text(kind, &r.text),
                                    Err(e) => {
                                        // Old text would stay up as if it were current.
                                        eprintln!(
                                            "pocketd: reading the screen of {terminal} failed: {e}"
                                        );
                                        None
                                    }
                                },
                                Err(_) => None,
                            },
                        };
                        let _ = input.send(Input::Live { sub: id, text });
                    });
                }
""",
        1,
    ),
    (
        """            self.table
                .agent(&s.terminal)
                .is_some_and(|a| a.phase == Phase::Working)
        });
""",
        """            self.table.agent(&s.terminal).is_some_and(live_phase)
        });
""",
        1,
    ),
    # 8. Free functions, next to `unsupported`.
    (
        """/// What a tmux pane cannot do yet: `UNSUPPORTED`, naming the capability.""",
        """/// Whether an agent may be mid-turn, so its screen may have a live part: working, or in
/// a tmux pane, which reports no phase (the screen itself then says if there is one).
fn live_phase(a: &agents::Agent) -> bool {
    a.phase == Phase::Working
        || (a.phase == Phase::Unknown && a.backend.as_deref() == Some("tmux"))
}

/// What a failed tmux command means to the phone: a pane that is gone, or is not the one
/// listed, is `NO_SUCH_TERMINAL`; anything else `TMUX_ERROR` with its kind.
fn tmux_error(e: TmuxError) -> RpcError {
    let (kind, message) = match e {
        TmuxError::NoPane => {
            return RpcError::new(NO_SUCH_TERMINAL, "this pane is gone or was replaced")
        }
        TmuxError::Missing => ("missing", "tmux is not installed".to_string()),
        TmuxError::NoServer => ("no_server", "tmux is not running".to_string()),
        TmuxError::Failed(m) => ("failed", m),
        TmuxError::Timeout => ("timeout", "tmux did not answer".to_string()),
    };
    RpcError::new(TMUX_ERROR, message).with_data(json!({"kind": kind}))
}

/// What a tmux pane cannot do yet: `UNSUPPORTED`, naming the capability.""",
        1,
    ),
])

write_all()
PY
```

  Check: it builds with no warning; the unit tests and the tmux tests pass, with and without
  real tmux:

```sh
(cd pocketd && cargo build -p pocketd 2>&1 | grep -E '^(warning|error)' ; true)
(cd pocketd && cargo test -p pocketd --bin pocketd tmux:: && cargo test -p pocketd --test tmux)
(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --bin pocketd tmux:: && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux)
```

  The first command must print nothing. If a `real_` test fails, read its message; never
  change a test, never add a sleep, never add `#[allow(...)]`.

- [ ] 3. **Format, lint, whole suite.** Run `(cd pocketd && cargo fmt)`, then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then `(cd pocketd && cargo test)`.
  Every existing test must pass unchanged.

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
out="$(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux 2>&1)"
echo "$out" | tail -3
echo "$out" | grep -q '^test result: ok'
for t in real_a_pane_is_read_only_while_it_is_the_one_listed real_the_chat_of_an_agent_in_a_pane_is_its_log real_a_new_agent_under_a_reused_pane_id_empties_the_open_chat real_the_live_part_of_an_agent_in_a_pane_is_read a_tmux_that_fails_a_read_says_so a_pane_that_is_not_listed_is_no_terminal; do echo "$out" | grep -q "^test $t ... ok$"; done
(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --bin pocketd tmux:: 2>&1 | grep -q '^test result: ok')
grep -q 'pub const TMUX_ERROR: i64 = -32051;' pocketd/crates/pocketd/src/wire_io.rs
grep -q 'pub const IDENTITY_FORMAT: &str = "#{pid} #{start_time} #{pane_id} #{pane_pid}";' pocketd/crates/pocketd/src/tmux.rs
grep -q 'fn tmux_error(e: TmuxError) -> RpcError' pocketd/crates/pocketd/src/serve.rs
! grep -q 'unsupported("screen")' pocketd/crates/pocketd/src/serve.rs
echo "plan 12 ok"
```
