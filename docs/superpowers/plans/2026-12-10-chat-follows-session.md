# Chat Follows the Running Session Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An agent's chat always shows the session that is running in its terminal now, including after the person quits Claude and starts it again, or runs `/clear`, in the same terminal.

**Architecture:** Claude Code writes `~/.claude/sessions/<pid>.json` (`{"pid", "sessionId", "cwd", ...}`) for each running process. pocketd maps the terminal's foreground pid (hc `foreground.pid`) to its `sessionId`, then to `~/.claude/projects/<slug(cwd)>/<sessionId>.jsonl`. The timestamp guess stays as the fallback. pocketd re-checks that binding on each chat poll and moves the subscription to the new log when it changes. The app takes a delta whose `cursor.file` differs from the one it holds as a new session and replaces its events.

**Tech Stack:** Rust (pocketd `agents` and `pocketd` crates), Flutter/Dart (app `chat_repository`).

**Spec:** Phone test of 2026-12-10, findings "Chat vs terminal" and "Sessions mixed" (`/tmp/claude-1000/s/356255252682/scratchpad/phone-test-results.md`). Evidence: terminal pid 129584 was session `c01999d3`, then pid 130717 was session `b9975380` in the same terminal. The chat stayed on `c01999d3`.

"Sessions mixed": a new agent started in a folder that already has one of the same kind shows the old agent's history. The cause is in two places:
- The Claude and Codex locators fall back to the newest-modified log in the folder (`claude/locate.rs:59–62`, `codex/locate.rs:46–49`) while the new session has no log yet.
- `taken` (`serve.rs:1449`) holds only logs of chats opened on the phone. An agent whose chat was never opened doesn't protect its log.

The bind is then cached forever in `self.logs`. agy is not affected: its locator only takes conversations dated after the terminal started.

## Global Constraints

- The session file is read-only input: never write, lock or delete anything under `~/.claude`.
- A `sessionId` is used in a path only if it matches `^[A-Za-z0-9-]{1,64}$`; anything else is ignored (fallback).
- Without `~/.claude/sessions/` the Claude fallback keeps today's behaviour (its existing `locate.rs` tests stay green). With it, no guessing (Task 1).
- Re-checks run only for open chat subscriptions, inside the existing `poll_chats` tick: no new timer.
- Conventional Commits, no trailers (CLAUDE.md).

## Review Focus

- A session file for a pid that has exited and been reused by another process. Expect: ignored unless its `cwd` matches the terminal's foreground cwd, and the log file exists.
- `/clear` in the same process: same pid, new `sessionId`. Expect the chat to move to the new log.
- Two Claudes in the same folder in two terminals. Expect each chat to stay on its own log: binding is by pid, so neither steals the other's.
- A session file present but its `.jsonl` not yet written (first seconds of a session). Expect "no session log found for this agent yet", then a bind once it appears. Never a fallback to the old session's log.
- An app resuming with a cursor from the old file after a reconnect. Expect a full replace, not old events mixed with new.

---

### Task 1: Find the log by pid

**Files:**
- Modify: `pocketd/crates/agents/src/claude/locate.rs`
- Test: same file, `#[cfg(test)] mod tests`

**Interfaces:**
- Produces: `pub fn session_log(home: &Path, pid: i32, cwd: &str) -> Option<PathBuf>`. It returns the log for that pid's session if the session file exists, its `cwd` equals `cwd`, the id is valid and the `.jsonl` exists. Otherwise `None`.
- `locate()` calls `session_log` first, when `t.foreground` is `Some`, and returns its result whenever it is `Some`. It skips the result if the path is in `taken`.
- `locate()` never guesses (the newest-modified fallback) while `~/.claude/sessions/` exists and the terminal has a foreground pid: it returns `None` until that pid's session file and log appear. The session file can lag a new process by a moment, and a guess then binds another agent's log (finding "Sessions mixed"). The timestamp rule and the guess are kept only for a machine with no `~/.claude/sessions/` directory, which means an older Claude Code.

- [x] **Step 1: Write the failing tests** (temp dir as `home`):
  - `session_log_by_pid`: write `.claude/sessions/130717.json` with `sessionId "b9975380-..."` and `cwd "/w"`, plus both `c01999d3-....jsonl` (older) and `b9975380-....jsonl` under `projects/-w/`. Assert `session_log(home, 130717, "/w")` ends with `b9975380-....jsonl`.
  - `session_log_wrong_cwd_is_none`: the same file, called with `cwd "/other"`. Expect `None`.
  - `session_log_bad_id_is_none`: `sessionId "../x"`. Expect `None`.
  - `locate_prefers_pid_over_first_started`: a terminal whose `foreground.pid = 130717` and `created_ms` is before both logs. Expect the b9975380 log; today's rule picks c01999d3.
  - `locate_waits_when_session_log_missing`: a session file exists but its `.jsonl` does not. Expect `None` even though an older log exists.
  - `new_agent_never_gets_neighbours_log`: `sessions/` exists, but there is no file for pid 200 yet, and another agent's log in the same folder was modified a second ago. Expect `None` from both `locate` and `locate_started`.
- [x] **Step 2:** Run `cd pocketd && cargo test -p agents claude::locate`. Expect the new tests to FAIL (`session_log` not defined).
- [x] **Step 3:** Implement as above, parsing the session file with `serde_json::Value`.
- [x] **Step 4:** Run `cargo test -p agents`. Expect all PASS, the old locate tests unchanged.
- [x] **Step 5:** Commit: `fix(chat): find a claude log by the pid running in the terminal`.

### Task 2: Move an open chat when its session changes

**Files:**
- Modify: `pocketd/crates/pocketd/src/serve.rs`: `chat_source` (~1420–1468) and `poll_chats` (~1334)
- Test: `pocketd/crates/pocketd/tests/` (new `chat_rebind.rs`, using `tests/common/mod.rs` like the other tests)

**Interfaces:**
- Consumes: `agents::claude::locate::session_log` (Task 1).
- Produces: on a change, the subscription's `ChatSource` is rebuilt from the start of the new log, and `self.logs[terminal]` is updated. The next `chat.events` notification carries `cursor.file` = the new path and the new log's events from offset 0.

- [x] **Step 1: Write the failing test** `chat_moves_to_new_session`. A fake hc reports a Claude terminal with foreground pid 1, whose session file names log A. Subscribe and receive A's events. Then change the session file to name log B, which already has one user message "hello b". Poll. Assert the next `chat.events` has a `cursor.file` ending in B and contains "hello b".
- [x] **Step 2:** Run `cargo test -p pocketd --test chat_rebind`. Expect FAIL (the events still come from A).
- [x] **Step 3:** In `poll_chats`, before `source.poll()`, for each Claude subscription without a subagent: compute `session_log(home, fg.pid, fg.cwd)`. If it is `Some(p)` and `p != self.logs[terminal]`, replace the source with `ChatSource::new(p, ClaudeMapper::new())` and update `self.logs`. Subagent subscriptions follow their parent's new path the same way through `subagent_log`.
- [x] **Step 4:** Run `cargo test -p pocketd`. Expect PASS.
- [x] **Step 5:** Commit: `fix(chat): follow the claude session into a new log`.

### Task 3: App replaces the chat on a new log file

**Files:**
- Modify: `app/lib/data/repositories/chat_repository.dart` (the `allChatEvents` listener, ~213)
- Test: `app/test/chat_repository_test.dart`

**Interfaces:**
- Consumes: `ChatDelta.cursor.file` (exists).
- Produces: if a delta's `cursor.file` differs from the file of the cursor held, the `ChatState` events are replaced by the delta's events, not appended. Older-page state in `ChatViewModel` (`_older`, `_olderStart`) is cleared when `ChatState`'s first cursor file changes.

- [x] **Step 1: Write the failing test** `newLogFileReplacesEvents`. Feed delta 1 (file `a.jsonl`, message "old"), then delta 2 (file `b.jsonl`, message "new"). Expect the state's events to be exactly ["new"].
- [x] **Step 2:** Run `~/development/flutter/bin/flutter test test/chat_repository_test.dart` (in `app/`). Expect FAIL (["old","new"]).
- [x] **Step 3:** Implement the replace in the repository, and the older-page reset in `ChatViewModel._open`'s listener.
- [x] **Step 4:** Run `FLUTTER=~/development/flutter/bin/flutter tool/check.sh --quick`. Expect all green.
- [x] **Step 5:** Commit: `fix(chat): show the new session when the agent starts a new log`.

### Task 4: Codex never borrows a neighbour's log

**Files:**
- Modify: `pocketd/crates/agents/src/codex/locate.rs:46–49`
- Modify: `pocketd/crates/pocketd/src/serve.rs:1449` (how `taken` is built)
- Test: `codex/locate.rs` tests, and `pocketd/crates/pocketd/tests/chat_rebind.rs`

**Interfaces:**
- The Codex newest-modified guess applies only if the candidate was modified after `t.created_ms`, and no other live Codex terminal in the same cwd started after the candidate's first timestamp. Otherwise it returns `None` (the chat says "no session log found for this agent yet" and binds once the rollout appears).
- `taken` = the logs of every live agent terminal of the same kind, located with `locate_started` (strict, never a guess), not only the open chats. It is computed in `chat_source` and cached per poll tick.
- A bind made by a guess is marked `guessed` in `self.logs`. On each `poll_chats` tick, a guessed bind is replaced if `locate_started` now finds a log for the terminal (same rebind as Task 2).

- [x] **Step 1: Write the failing tests:**
  - `codex_new_terminal_waits_not_guesses`: an older Codex terminal's rollout in the same cwd was modified a second ago, and the new terminal's `created_ms` is after that rollout started. Expect `None`.
  - `taken_includes_unopened_chats`: two Claude terminals in `/w` (no session dir, so the fallback rules apply). Only the second terminal's chat is opened. Expect it not to bind the first terminal's log.
  - `guessed_bind_is_replaced`: bind by guess, then the terminal's own log appears. Expect the next `chat.events` to come from the own log.
- [x] **Step 2:** Run `cargo test -p agents codex::locate && cargo test -p pocketd --test chat_rebind`. Expect FAIL.
- [x] **Step 3:** Implement.
- [x] **Step 4:** Run `cargo test` and `cargo clippy`. Expect PASS.
- [x] **Step 5:** Commit: `fix(chat): a new agent never shows another agent's history`.

### Task 5: Verify on the real phone

- [ ] With a Claude agent already running in `~/ph-test/a` and holding history, start a second Claude in `~/ph-test/a` from the phone. Expect its chat to be empty, or "no session log yet" until its first message, and never the first agent's history. Repeat with Codex. *(Phone check, open: docs/TODO.md §1.)*

- [ ] In a scratch terminal in `~/ph-test/a`, start Claude from the phone and send "say A". Quit Claude at the desk, start `claude` again in the same terminal, and send "say B" from the phone. *(Phone check, open: docs/TODO.md §1.)*
      Expect the chat to show only the new session, with "B", within one poll. Then run `/clear` and send "say C". Expect a chat showing "C" only.
- [ ] Record the result in the phone-test results log, and add a line on this fact to `docs/answering.md` § Facts. *(Phone check, open: docs/TODO.md §1.)*
