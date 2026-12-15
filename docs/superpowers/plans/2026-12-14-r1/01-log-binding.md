# 01 — A chat never binds a log it cannot tie to its agent

Release plan §1, the two new `chat_rebind` cases and the `open_source` fix.

**Scope:** `pocketd/crates/pocketd/tests/chat_rebind.rs`, `pocketd/crates/agents/src/proc.rs`,
`pocketd/crates/pocketd/src/serve.rs` (only the function `open_source`).
Do not touch anything else. Do not commit.

**Prerequisites:** none. Check that you start from a clean build:

```sh
(cd pocketd && cargo test -p pocketd --test chat_rebind)
```

## What was found (checked by running the tests below on a copy of the repo)

- Case (a), a chat opened and closed before its log appears: **already passes**. Add it as a
  regression test only. No production change for (a).
- Case (b), an agent whose start time cannot be read: **fails today**. The chat shows the
  previous agent's log. The release plan says the guess (`written_since`) accepts it; in fact the
  match comes one line earlier, from `locator.locate_started(&me, ...)`: `me.created_ms` is the
  terminal's creation time (the start time could not be read), and the previous agent's log began
  after that. So the fix must skip `locate_started` too, not only the guess.
- Every `Phone::start` test sets `POCKET_PROC_ROOT` to a folder that does not exist, so in those
  tests no start time is ever readable. A fix that refuses every unanchored agent breaks
  `codex_chat_moves_to_the_rollout_a_new_session_begins` and others. So the fix applies only when
  `/proc` itself is readable (it has its `stat` file with the boot time) but this pid has no entry.
  A machine with no `/proc` at all behaves as today.
- `open_source` keeps building its own `Proc::system()`. The tests inject `/proc` with
  `POCKET_PROC_ROOT`, so no `Proc` parameter is needed.

## Rules

1. `Proc::available()` is true when `<root>/stat` is a file, false otherwise.
2. In `open_source`, an agent is **unanchored** when all three hold: `proc.available()`; the
   terminal has a foreground and `proc.started_ms(foreground.pid)` is `None`; and
   `agents::resumed(t)` is false.
3. An unanchored agent gets no `locate_started` match and no guess. The only log it may get is
   Claude's own session log named by its pid: `session_log(&self.home, fg.pid, &fg.cwd)`, and only
   when that path is not in `taken`. Every other kind gets nothing: `NO_LOG`, and the chat waits.
4. Anything that is not unanchored behaves exactly as today.
5. A chat that was unsubscribed is never sent a `chat.events` (already true; test only).

## Tests (copy the style of `a_new_agent_in_the_terminal_never_shows_the_last_ones_chat` in the same file)

All helpers used below already exist in `chat_rebind.rs` or `tests/common/mod.rs`:
`codex_terminal`, `rollout`, `codex_user`, `append`, `claude_log`, `claude_terminal`,
`user_line`, `texts`, `fake_proc`, `written_at`, `with_pid`, `log`, `running`, `OLD`, `NEW`, `T1`.
Do not add new helpers.

| Test | Rule | Today | After step 4 |
|---|---|---|---|
| `a_chat_closed_before_its_log_appears_gets_nothing` | 5 | passes | passes |
| `an_agent_without_a_start_time_never_shows_the_last_agents_log` | 2, 3 | **fails** (`waiting` is false, shows "from the previous agent") | passes |
| `a_claude_without_a_start_time_still_gets_the_log_its_session_names` | 3 | passes | passes (catches a fix that refuses Claude too) |

## Steps

- [x] 1. Append this test at the end of `pocketd/crates/pocketd/tests/chat_rebind.rs`:

```rust

/// A chat opened and closed while its agent had no log: the log that then appears is
/// sent to no one (only open chats look for theirs).
#[test]
fn a_chat_closed_before_its_log_appears_gets_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/closed";
    let other = "/w/other";
    let open = claude_log(dir.path(), other, &[&user_line("u1", "hello other")]);
    let hc = FakeHc::start(
        dir.path(),
        vec![
            codex_terminal("t1", cwd, T1),
            claude_terminal("t2", other, "idle"),
        ],
    );
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let closed = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert_eq!(closed["result"]["waiting"], true, "{closed}");
    let closed_sub = closed["result"]["sub"].clone();
    let r = phone.call("chat.unsubscribe", json!({"sub": closed_sub}));
    assert_eq!(r["result"], json!({}), "{r}");
    // Another chat stays open, so pocketd keeps polling.
    let kept = phone.call("chat.subscribe", json!({"terminal": "t2"}));
    assert_eq!(texts(&kept["result"]["events"]), ["hello other"], "{kept}");

    // t1's log appears, then the open chat gains a line: the poll that sends that line
    // has also looked for waiting logs.
    let late = rollout(
        dir.path(),
        "rollout-late.jsonl",
        cwd,
        "2026-12-09T11:34:00.000Z",
    );
    append(&late, &codex_user("late"));
    append(&open, &user_line("u2", "after"));
    let pushed = phone.notification("chat.events");
    assert_eq!(pushed["params"]["sub"], kept["result"]["sub"], "{pushed}");
    assert_eq!(texts(&pushed["params"]["events"]), ["after"], "{pushed}");
    let stray: Vec<&serde_json::Value> = phone
        .backlog
        .iter()
        .filter(|v| v["method"] == "chat.events" && v["params"]["sub"] == closed_sub)
        .collect();
    assert!(stray.is_empty(), "{stray:?}");
}
```

  Check (it already passes; that is expected, make no production change for it):

```sh
(cd pocketd && cargo test -p pocketd --test chat_rebind a_chat_closed_before_its_log_appears_gets_nothing)
```

- [x] 2. Append these two tests at the end of the same file:

```rust

/// The terminal's previous agent began its log after the terminal was made. The agent
/// running now has no start time in /proc: nothing ties that log to it, so its chat waits.
#[test]
fn an_agent_without_a_start_time_never_shows_the_last_agents_log() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/nostart";
    let proc_root = dir.path().join("proc");
    // /proc has its boot time but no entry for pid 12.
    fake_proc(&proc_root, &[]);
    let previous = rollout(
        dir.path(),
        "rollout-previous.jsonl",
        cwd,
        "2026-12-09T11:34:00.000Z",
    );
    append(&previous, &codex_user("from the previous agent"));
    written_at(&previous, T1 + 60_000);
    let hc = FakeHc::start(
        dir.path(),
        vec![with_pid(codex_terminal("t1", cwd, T1), 12)],
    );
    let root = proc_root.to_string_lossy().into_owned();
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert_eq!(sub["result"]["waiting"], true, "{sub}");
    assert_eq!(sub["result"]["events"], json!([]), "{sub}");
}

/// Without a start time, a log that names the process still binds: Claude Code's
/// session file for its pid.
#[test]
fn a_claude_without_a_start_time_still_gets_the_log_its_session_names() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/nostart-claude";
    let proc_root = dir.path().join("proc");
    fake_proc(&proc_root, &[]);
    log(
        dir.path(),
        cwd,
        OLD,
        &[&user_line("u1", "the previous agent's")],
    );
    log(dir.path(), cwd, NEW, &[&user_line("u2", "its own")]);
    running(dir.path(), cwd, NEW);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", cwd, "idle")]);
    let root = proc_root.to_string_lossy().into_owned();
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    phone.hello();
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert_eq!(texts(&sub["result"]["events"]), ["its own"], "{sub}");
}
```

  Check: `an_agent_without_a_start_time_never_shows_the_last_agents_log` must FAIL now (left
  `false`, right `true`), the Claude one must pass. If the first one passes, stop and report.

```sh
(cd pocketd && cargo test -p pocketd --test chat_rebind without_a_start_time)
```

- [x] 3. In `pocketd/crates/agents/src/proc.rs`, inside `impl Proc`, add this method right after
  `pub fn at(...)` (before `/// Field 22 of`):

```rust
    /// Whether this `/proc` can be read at all: it holds the boot time. Without one (another
    /// system, or a test without a fake `/proc`) no start time is ever known.
    pub fn available(&self) -> bool {
        self.root.join("stat").is_file()
    }
```

  Check: `(cd pocketd && cargo build -p agents)`

- [x] 4. In `pocketd/crates/pocketd/src/serve.rs`, function `open_source`, find this code:

```rust
                let own = locator.locate_started(&me, &taken, &self.home);
                // A guess only for an agent alone in its folder: with a neighbour, a guess
                // may be the neighbour's conversation.
                // Nor, unless it resumes one, a log last written before this agent started:
                // the last agent's in its terminal, or an older one's in its folder.
                let guess = if own.is_none() && !strict && !shared {
```

  Replace it with:

```rust
                // /proc is there but this agent's start time cannot be read: the terminal's
                // creation is no anchor (an earlier agent in it began its log after that).
                // Only a log that names this process binds it; otherwise the chat waits.
                let unanchored = proc.available()
                    && t.foreground
                        .as_ref()
                        .is_some_and(|f| proc.started_ms(f.pid).is_none())
                    && !agents::resumed(t);
                let own = if unanchored {
                    match (kind, t.foreground.as_ref()) {
                        (AgentKind::Claude, Some(fg)) => {
                            session_log(&self.home, fg.pid, &fg.cwd).filter(|p| !taken.contains(p))
                        }
                        _ => None,
                    }
                } else {
                    locator.locate_started(&me, &taken, &self.home)
                };
                // A guess only for an agent alone in its folder: with a neighbour, a guess
                // may be the neighbour's conversation.
                // Nor, unless it resumes one, a log last written before this agent started:
                // the last agent's in its terminal, or an older one's in its folder.
                let guess = if own.is_none() && !strict && !shared && !unanchored {
```

  `proc`, `t`, `kind` and `taken` are already defined above in the same block; `session_log` is
  already imported at the top of `serve.rs`. Change nothing else in the function.
  Why `proc.available()`: without it every test that runs without a fake `/proc` stops finding
  logs. Do not remove it.

  Check:

```sh
(cd pocketd && cargo test -p pocketd --test chat_rebind)
(cd pocketd && cargo test -p pocketd --test serve --test send_confirm --test activity)
```

  All must pass. If an existing test fails, the edit went beyond the lines above: compare and
  undo the extra change.

- [x] 5. Format and lint:

```sh
(cd pocketd && cargo fmt && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
```

  If `cargo fmt --check` complains, run `cargo fmt` again. Fix every clippy warning in the code
  you wrote. Never add `#[allow(...)]`.

## Final check

```sh
set -e
(cd pocketd && cargo test -p pocketd --test chat_rebind)
(cd pocketd && cargo test -p pocketd --test serve --test send_confirm --test activity)
(cd pocketd && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
grep -q 'fn a_chat_closed_before_its_log_appears_gets_nothing' pocketd/crates/pocketd/tests/chat_rebind.rs
grep -q 'fn an_agent_without_a_start_time_never_shows_the_last_agents_log' pocketd/crates/pocketd/tests/chat_rebind.rs
grep -q 'fn a_claude_without_a_start_time_still_gets_the_log_its_session_names' pocketd/crates/pocketd/tests/chat_rebind.rs
grep -q 'pub fn available(&self) -> bool' pocketd/crates/agents/src/proc.rs
grep -q '&& !unanchored' pocketd/crates/pocketd/src/serve.rs
if grep -n 'allow(' pocketd/crates/agents/src/proc.rs; then echo "no #[allow] in proc.rs"; exit 1; fi
echo "01 OK"
```
