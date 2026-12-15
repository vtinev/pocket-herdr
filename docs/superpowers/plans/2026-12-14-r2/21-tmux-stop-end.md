# 21. Stopping and ending the agent in a tmux pane

**Scope:** `pocketd/crates/pocketd/src/tmux.rs`, `pocketd/crates/pocketd/src/serve.rs`,
`pocketd/crates/pocketd/tests/tmux.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §C ("interrupt sends the agent's own interrupt
key through the fixed key mapping; end kills only the pane the phone names, after a hold on the
phone and a matching `run_id`, with `kill-pane -t <pane id>`, and never a session or the server.
Tests ...: the neighbouring pane and its window survive an end; a stale `run_id` ends nothing")
with `00-contracts.md` ("Stop key", "Operations": `kill`, "Grants": `interrupt`, `end`). The hold
is the phone's (release 1); `agent.interrupt` and `agent.end` already call `check_run` first.

**Prerequisites:** plan 20 is done (must print `ok`):

```sh
grep -q '"send", "answer"\];' pocketd/crates/pocketd/src/tmux.rs && grep -q 'unsupported("end")' pocketd/crates/pocketd/src/serve.rs && ! grep -q 'pub async fn kill' pocketd/crates/pocketd/src/tmux.rs && echo ok
```

## Rules

1. `Tmux::kill(pane)` runs `kill-pane -t %<pane>` and nothing else (tmux closes a window when
   its last pane goes; pocketd never names a window, a session or the server).
2. `term_interrupt(t)` for a pane: the agent's kind from the table (not listed →
   `NO_SUCH_TERMINAL`), then `term_type(t, tmux::stop_key(kind))`: Ctrl-C (`03`) for `shell` and
   `other`, Esc (`1b`) for every agent kind. `term_type` checks the pane is still the listed
   one before typing (plan 19b).
3. `term_kill(t)` for a pane: its `PaneId`, THEN `tmux.check` (another server or process at that
   id → `NO_SUCH_TERMINAL`, nothing killed), THEN `tmux.kill`. Errors through `tmux_error`.
4. `GRANTS` becomes `["screen", "history", "keys", "send", "answer", "interrupt", "end"]`
   (everything but `model`; `launch` is the machine's); `GRANTED` in the tests too.
5. The old test `a_tmux_pane_cannot_be_stopped_or_ended_yet` becomes
   `a_pane_that_is_not_listed_cannot_be_stopped_or_ended` (`-32040`), and the unused
   `assert_unsupported` helper goes (step 1 does both).
6. `#![allow(dead_code)]` stays at the top of `tmux.rs`: `address_of` is first used by plan 22,
   which removes it. Step 2 updates the comment above it to say so.

## Test table

| Test | Expected |
|---|---|
| `kill(7)` with a fake | one call `kill-pane -t %7`; `can't find pane` → `Err(NoPane)` |
| real: interrupt a recorder (`shell`) and the same recorder started as `claude`, each with its `run_id` | `{}` each; the shell's pane gets `03`, Claude's `1b` |
| real: window 0 = `%0` + `%1`, window 1 = `%2`; end `tmux-0` with `run_id: "t1"` | `-32044`, `%0` alive |
| real: end `tmux-0` with its `run_id` | `{}`; `%0` gone; `%1`, `%2`, windows 0 and 1 stay; the only kill pocketd ran is `kill-pane -t %0` |
| real: server restarted after the list; end with the old `run_id`; end and interrupt without | `-32044`; `-32040`; `-32040`; the new `%0` alive |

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

apply(TMUX, [
    (
        """    /// A program for a pane that puts its terminal in raw mode, then writes every byte it""",
        r'''    #[tokio::test]
    async fn kill_names_only_the_pane() {
        let dir = tempfile::tempdir().unwrap();
        let t = typist(dir.path(), "exit 0");
        assert_eq!(t.kill(7).await, Ok(()));
        assert_eq!(calls(dir.path()), ["kill-pane -t %7 "]);
        let t = typist(dir.path(), "echo \"can't find pane: %7\" >&2; exit 1");
        assert_eq!(t.kill(7).await, Err(TmuxError::NoPane));
    }

    /// A program for a pane that puts its terminal in raw mode, then writes every byte it''',
        1,
    ),
])

apply(TESTS, [
    (
        """const GRANTED: &[&str] = &["screen", "history", "keys", "send", "answer"];
""",
        """const GRANTED: &[&str] = &["screen", "history", "keys", "send", "answer", "interrupt", "end"];
""",
        1,
    ),
    # The old "cannot be stopped yet" test: an unlisted pane is no terminal; herdr-core's
    # terminals still stop and end there.
    (
        """#[test]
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
""",
        """#[test]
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
""",
        1,
    ),
    (
        """/// `UNSUPPORTED` for `capability`, as a tmux pane answers until its backend can do it.
fn assert_unsupported(r: &Value, capability: &str) {
    assert_eq!(r["error"]["code"], -32045, "{r}");
    assert_eq!(r["error"]["message"], "Not available for tmux yet", "{r}");
    assert_eq!(r["error"]["data"], json!({"capability": capability}), "{r}");
}

""",
        "",
        1,
    ),
    # Real stop and end, at the end of the file.
    (
        """    assert_eq!(fs::read(&file).unwrap(), b"1");
}
""",
        r'''    assert_eq!(fs::read(&file).unwrap(), b"1");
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
    private.run(&["new-session", "-d", "-s", "b", "-c", &cwd, "--", "bash", "-c", "exec -a claude python3 -c \"$1\" \"$0\"", &file_arg, RECORDER]);
    until(|| claude_file.exists());
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let agents = &r["result"]["agents"];
    assert_eq!((agents[0]["kind"].clone(), agents[1]["kind"].clone()), (json!("shell"), json!("claude")), "{r}");
    assert_eq!(agents[0]["capabilities"], json!(GRANTED));

    let r = phone.call("agent.interrupt", json!({"terminal": "tmux-0", "run_id": agents[0]["run_id"]}));
    assert_eq!(r["result"], json!({}), "{r}");
    let r = phone.call("agent.interrupt", json!({"terminal": "tmux-1", "run_id": agents[1]["run_id"]}));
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
    private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "sleep", "100011"]);
    private.run(&["split-window", "-t", "=a:0", "-c", &cwd, "--", "sleep", "100012"]);
    private.run(&["new-window", "-d", "-t", "=a:", "-c", &cwd, "--", "sleep", "100013"]);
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
    let kills: Vec<String> = private.calls().into_iter().filter(|c| c.starts_with("kill")).collect();
    assert_eq!(kills, ["kill-pane -t %0"]);
}

#[test]
fn real_a_restart_between_list_and_end_ends_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "sleep", "100014"]);
    private.wait_for("%0", "sleep");
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let run_id = r["result"]["agents"][0]["run_id"].clone();
    // The server restarts: `%0` is another pane, which the phone has not seen.
    private.stop();
    private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "sleep", "100015"]);
    private.wait_for("%0", "sleep");
    let r = phone.call("agent.end", json!({"terminal": "tmux-0", "run_id": run_id}));
    assert_eq!(r["error"]["code"], -32044, "{r}");
    let r = phone.call("agent.end", json!({"terminal": "tmux-0"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");
    let r = phone.call("agent.interrupt", json!({"terminal": "tmux-0"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");
    assert!(alive(&private, "%0"));
}
''',
        1,
    ),
])

write_all()
PY
```

  Check: eight tests of `tests/tmux.rs` fail now (five on the capability list, three new):

```sh
(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux 2>&1 | grep -c '^test .* FAILED$') ; echo "(expected: 8)"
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

apply(TMUX, [
    # Only `address_of` is unused now; plan 22 (launch) uses it and removes the allow.
    (
        "// Used from plan 04 on; the last of these items is used by plan 21, which removes this line.\n",
        "// Used from plan 04 on; the last of these items is used by plan 22, which removes this line.\n",
        1,
    ),
    (
        """pub const GRANTS: &[&str] = &["screen", "history", "keys", "send", "answer"];
""",
        """pub const GRANTS: &[&str] = &["screen", "history", "keys", "send", "answer", "interrupt", "end"];
""",
        1,
    ),
    # Tmux::kill, after `type_bytes`.
    (
        """                let landed = n > 0 || e == TmuxError::Timeout;
                return Err((e, landed));
            }
        }
        Ok(())
    }
""",
        """                let landed = n > 0 || e == TmuxError::Timeout;
                return Err((e, landed));
            }
        }
        Ok(())
    }

    /// Closes pane `pane` and what runs in it: that pane only, never its window, its
    /// session or the server (tmux closes a window when its last pane goes).
    pub async fn kill(&self, pane: u32) -> Result<(), TmuxError> {
        let target = format!("%{pane}");
        self.run(&["kill-pane", "-t", &target]).await.map(|_| ())
    }
""",
        1,
    ),
])

apply(SERVE, [
    # term_interrupt: the agent's own stop key, typed like any other byte.
    (
        """        if t.starts_with("tmux-") {
            return Err(unsupported("interrupt"));
        }
""",
        """        if t.starts_with("tmux-") {
            let kind = self
                .table
                .agent(t)
                .ok_or_else(|| RpcError::new(NO_SUCH_TERMINAL, format!("no agent on {t}")))?
                .kind;
            return self
                .term_type(t, crate::tmux::stop_key(kind))
                .await
                .map_err(|(e, _)| e);
        }
""",
        1,
    ),
    # term_kill: that pane only, and only while it is still the listed one.
    (
        """        if t.starts_with("tmux-") {
            return Err(unsupported("end"));
        }
""",
        """        if t.starts_with("tmux-") {
            let pane = self.pane_id(t)?;
            self.tmux.check(&pane).await.map_err(tmux_error)?;
            return self.tmux.kill(pane.pane).await.map_err(tmux_error);
        }
""",
        1,
    ),
])

write_all()
PY
```

  Check: it builds with no warning and the tests pass:

```sh
(cd pocketd && cargo build -p pocketd 2>&1 | grep -E '^(warning|error)' ; true)
(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux && POCKET_TEST_TMUX=1 cargo test -p pocketd --bin pocketd tmux::)
```

  The first command must print nothing. Never change a test, never add a sleep.

- [ ] 3. **Format, lint, whole suite.** Run `(cd pocketd && cargo fmt)`, then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then `(cd pocketd && cargo test)`.

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
out="$(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux 2>&1)"
echo "$out" | tail -3
echo "$out" | grep -q '^test result: ok'
for t in real_stop_presses_the_agents_own_key real_end_closes_only_its_pane real_a_restart_between_list_and_end_ends_nothing a_pane_that_is_not_listed_cannot_be_stopped_or_ended; do echo "$out" | grep -q "^test $t ... ok$"; done
(cd pocketd && cargo test -p pocketd --bin pocketd kill_names_only_the_pane 2>&1 | grep -q 'test result: ok. 1 passed')
grep -A9 'pub const GRANTS' pocketd/crates/pocketd/src/tmux.rs | grep -q '"interrupt",'
grep -A9 'pub const GRANTS' pocketd/crates/pocketd/src/tmux.rs | grep -q '"end",'
! grep -A9 'pub const GRANTS' pocketd/crates/pocketd/src/tmux.rs | grep -q '"model"'
grep -q 'pub async fn kill(&self, pane: u32) -> Result<(), TmuxError>' pocketd/crates/pocketd/src/tmux.rs
! grep -q 'unsupported("interrupt")\|unsupported("end")' pocketd/crates/pocketd/src/serve.rs
! grep -q 'fn assert_unsupported' pocketd/crates/pocketd/tests/tmux.rs
echo "plan 21 ok"
```
