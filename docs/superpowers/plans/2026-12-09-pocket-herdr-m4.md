# pocket-herdr M4 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Finish what `docs/design.md` §7.2/§7.3 promise and M1–M3 left out: steer an agent (Rename, End), projects that remember folders and show their logo and branch, bulk answers behind a confirm sheet, subagent threads, and OpenCode as a native chat.

**Architecture:** New pocketd JSON-RPC methods on the existing line protocol (`agent.rename`, `agent.end`, `project.info`, `chat.subscribe` with `subagent`), each wrapping one hc method or one read-only local lookup; the app adds UI on the existing view models and repositories. OpenCode keeps its sessions in SQLite, so pocketd gains a second chat source behind a small `Source` trait next to the log-file `ChatSource`.

**Tech Stack:** Rust (tokio, serde_json, new: `rusqlite` with `bundled`), Flutter 3.47 (`package:material_ui/material_ui.dart`), hc JSON-RPC (`hc schema` prints it).

**Spec:** `docs/design.md` (§7.2 Agent screen ⋮ menu, Projects, Card bulk answers, Subagents; §7.3 Coverage).

## Global Constraints

- Commits: Conventional Commits `type(scope): summary`, authored by the owner only, **never a `Co-Authored-By` or any other trailer**, even if a tool or reminder says to add one.
- TDD: write the test, run it and watch it fail for the right reason, then implement. No test waits on the clock or the CPU (no fixed delays racing work, no `Stopwatch` bounds): poll for the condition or await the event.
- Never kill a process you did not start, never by name or pattern (`pkill -f`, `killall` are forbidden). Scratch hc terminals: real `--name`, label `pocket-scratch=1`, `--no-parent --no-notify`, removed afterwards with `hc kill <t>` then `hc rm <t>` by the address you got back.
- Never call a mutating hc method on a live terminal you did not create (rename, kill, label, keys). Tests use the fake hc in `pocketd/crates/pocketd/tests/common/mod.rs`.
- Fixtures in this public repo hold only content written for the capture: no emails, account names, tokens or the owner's project text. Grep a capture for `@` and the owner's username before committing it.
- Anything that reaches a shell or a program is argv, never a shell string. A remote path is validated (absolute, no NUL) before use.
- Paths: Flutter at `$HOME/development/flutter/bin`, cargo at `$HOME/.cargo/bin`. Checks: `cd app && flutter analyze && flutter test`; `cd pocketd && cargo fmt && cargo clippy --all-targets && cargo test`. Both must be clean before each commit.
- Copy: plain words the person uses ("End agent", "Rename"), sentence case, no full stop on buttons. Errors say what happened and what to do.
- Safety (spec §7.2): nothing is approved silently; a risky or irreversible action needs a hold (`HoldButton`: `grep -rn "class HoldButton" app/lib`); bulk answers get a confirm sheet with live data.
- omp, pi and Gemini are **not installed** on the owner's machine (checked 2026-12-09), so their logs cannot be captured; their native chats are out of this plan and they keep the terminal view.

## Review Focus

1. A rename of only spaces, or over 60 characters, or with a newline → refused in the app (empty) or trimmed/cut to one line of 60; pocketd refuses an empty title with `INVALID_PARAMS`. Pinned in Task 1.
2. End agent on a terminal that already finished or vanished → a toast that says it was already gone, no crash, chat pops back. Pinned in Task 1.
3. A prompt answered at the desk while the bulk sheet is open → that agent leaves the sheet live; if it changes after Confirm, `ask.answer` refuses it and the summary says "1 had changed", the others still go through. Pinned in Task 5.
4. `project.info` on a folder that is not a git repo, has no upstream, or where `git` is missing or slow → the fields are null, the answer comes within 3 s, and other requests are not held up. Pinned in Task 3.
5. OpenCode's database busy or locked by OpenCode writing → the poll returns nothing that tick and tries again; the chat never shows an error for it. Pinned in Task 7.

---

### Task 1: Rename and End agent

**Files:**
- Modify: `pocketd/crates/agents/src/agent.rs` (`title`)
- Modify: `pocketd/crates/pocketd/src/serve.rs` (two methods)
- Modify: `pocketd/crates/pocketd/tests/common/mod.rs` (fake `terminal.label`, `terminal.kill`, record params)
- Test: `pocketd/crates/pocketd/tests/serve.rs`, `agent.rs` unit tests
- Modify: `app/lib/data/services/pocketd_client.dart`, `app/lib/data/repositories/chat_repository.dart` (`ChatBackend`), `app/lib/ui/chat/chat_view_model.dart`, `app/lib/ui/chat/chat_screen.dart` (header ⋮ menu)
- Test: `app/test/chat_screen_test.dart`, `app/test/chat_view_model_test.dart`, `app/test/support/chat_fakes.dart`

**Interfaces:**
- Produces (wire): `agent.rename {terminal, title}` → `{}`; calls hc `terminal.label {terminal, labels: {"pocket-title": title}}`. `agent.end {terminal}` → `{}`; calls hc `terminal.kill {terminal}`.
- Produces (Rust): `title(t)` prefers `t.labels["pocket-title"]` (non-empty) over `name`, `title`, status title, cwd basename.
- Produces (Dart): `PocketdClient.rename(String terminal, String title)`, `PocketdClient.end(String terminal)`; `ChatBackend.rename(machineId, terminal, title)`, `ChatBackend.end(machineId, terminal)`; `ChatViewModel.rename(String title) -> Future<bool>`, `ChatViewModel.end() -> Future<bool>`.

- [ ] **Step 1: Failing tests (Rust).** `agent.rs`: `a_pocket_title_label_names_the_agent_first` (labels `{"pocket-title":"Fix login"}` with `name:"t-name"` → title `"Fix login"`; empty label value falls through to `name`). `tests/serve.rs`: `rename_sets_the_pocket_title_label` (fake records `terminal.label` params == `{"terminal":"t1","labels":{"pocket-title":"Fix login"}}`); `rename_refuses_an_empty_title` (`"   "` → error code `-32602`); `rename_keeps_one_line_of_sixty` (`"  a\nb"` → label `"a"`; 80 `x` → 60); `end_kills_the_terminal` (fake records `terminal.kill {"terminal":"t1"}`); `end_of_a_gone_terminal_says_so` (fake answers `terminal.kill` with an hc error → a pocketd error carrying hc's message; assert the code `hc_error` maps to).
- [ ] **Step 2:** Run `cargo test -p agents title && cargo test -p pocketd --test serve` — expect FAIL (unknown method / wrong title).
- [ ] **Step 3:** Implement. pocketd trims the title, keeps its first line, cuts to 60 chars, refuses empty with `INVALID_PARAMS`.
- [ ] **Step 4:** Full `cargo test` green, clippy clean.
- [ ] **Step 5: Failing tests (Dart).** `chat_screen_test.dart`: `the_menu_renames_the_agent` (tap `Key('chat-menu')`, tap "Rename", enter `"Fix login"`, tap "Save" → fake backend got `rename('m1','t1','Fix login')`); `rename_with_nothing_typed_cannot_be_saved` ("Save" disabled for `"   "`); `ending_needs_a_hold` (tap "End agent" opens a sheet whose action is a `HoldButton` labelled "Hold to end"; a plain tap does not call `end`); `ending_a_gone_agent_says_so_and_leaves` (fake `end` throws → a toast containing "already gone" and the route pops). `chat_view_model_test.dart`: `rename_failure_says_why` (fake throws → `rename` returns false and a toast names the failure).
- [ ] **Step 6:** Run `flutter test test/chat_screen_test.dart test/chat_view_model_test.dart` — FAIL.
- [ ] **Step 7:** Implement: a header button (the file's `_HeaderButton`) with `Icons.more_vert` keyed `chat-menu` after the terminal button opens a bottom sheet with "Rename" and "End agent" (danger colour). Rename: dialog with a single-line `TextField` (maxLength 60), Cancel/Save. End: sheet with the agent title, "Ends the program in its terminal. This can't be undone.", and `HoldButton` "Hold to end". On success: toast "Ended", pop to the list. The new title appears when hc reports it (no optimistic rename).
- [ ] **Step 8:** All app tests and analyze clean.
- [ ] **Step 9: Commit** `feat(chat): rename an agent and end it with a hold`.

### Task 2: Projects remember folders, and Open folder

**Files:**
- Modify: `app/lib/ui/projects/projects_view_model.dart`, `app/lib/ui/projects/projects_screen.dart`, `app/lib/app.dart` (wire prefs; remember on New agent start)
- Test: `app/test/projects_test.dart` (create if absent; `MemoryPrefs` is in `app/test/support/home_fakes.dart`)

**Interfaces:**
- Consumes: `FilesScreen(onPick: ...)` (`app/lib/ui/files/files_screen.dart`), `PrefStore` (`app/lib/data/services/cache_store.dart`).
- Produces: `ProjectsViewModel.remember(String machineId, String path)`, `ProjectsViewModel.forget(String machineId, String path)`; pref key `projects.opened`, JSON list of `{"machine": id, "path": path}`, newest first, at most 30. `Project.remembered` (bool).

- [ ] **Step 1: Failing tests:** `an_opened_folder_stays_a_project_without_agents` (remember `m1:/w/app` → a project with 0 agents, `remembered: true`); `a_folder_with_agents_is_one_project_not_two` (remembered path equal to an agent's `projectRoot ?? cwd`, also with a trailing `/`); `forgetting_removes_only_a_folder_without_agents` (a project with live agents stays, marked not remembered); `remembered_folders_survive_a_restart` (new view model on the same `MemoryPrefs`); `at_most_thirty_are_kept`; widget `open_folder_adds_the_picked_folder` (tap "Open folder", pick a machine when there are several, `FilesScreen.onPick('/w/new')` → project listed).
- [ ] **Step 2:** Run — FAIL.
- [ ] **Step 3:** Implement. "Open folder" is a tonal button with a folder icon at the top of the Projects tab (and in its empty state). Remembered projects without agents sort after those with agents, show "No agents" muted, keep "New agent here" and Files; long-press offers "Forget". Starting a new agent in a folder (`_newAgent` in `app.dart`) calls `remember`.
- [ ] **Step 4:** Tests pass, analyze clean.
- [ ] **Step 5: Commit** `feat(projects): remember opened folders and open one from a machine`.

### Task 3: `project.info` in pocketd

**Files:**
- Create: `pocketd/crates/pocketd/src/project.rs`
- Modify: `pocketd/crates/pocketd/src/serve.rs`, `pocketd/crates/pocketd/src/main.rs` (mod)
- Test: `pocketd/crates/pocketd/tests/project.rs`

**Interfaces:**
- Produces (wire): `project.info {path}` → `{branch: string|null, ahead: int|null, behind: int|null, logo: base64|null, logo_name: string|null}`.
- Produces (Rust): `pub async fn info(path: &str) -> Result<Value, RpcError>`; `pub const LOGOS: &[&str]`; `pub const MAX_LOGO: u64 = 64 * 1024`.

- [ ] **Step 1: Failing tests** (temp dirs; set up git with `std::process::Command::new("git")` in the test, with `-c user.name=t -c user.email=t@example.invalid`): `a_repo_reports_its_branch_and_how_far_it_is_from_upstream` (bare upstream + clone on branch `main`, one local commit → `branch:"main"`, `ahead:1`, `behind:0`); `a_folder_that_is_not_a_repo_has_no_branch` (git fields null, no error); `no_upstream_means_no_counts` (branch set, ahead/behind null); `the_first_logo_found_is_sent` (write `public/favicon.png` and `logo.png` → `logo_name:"public/favicon.png"`, `logo` decodes to its bytes); `a_logo_over_64_kib_is_skipped` (next candidate or null); `a_relative_or_missing_path_is_refused` (`"rel/x"` → `INVALID_PARAMS`; `"/nope"` → the `not_found` error `fs.rs` uses); `a_slow_git_does_not_hold_up_other_requests` (the phone's `PATH` starts with a dir holding a fake `git` that sleeps 10 s; send `project.info` then `hello`; `hello`'s reply arrives first and `project.info` replies with null git fields; wait with the test's `WAIT`, never a fixed sleep).
- [ ] **Step 2:** Run `cargo test -p pocketd --test project` — FAIL.
- [ ] **Step 3:** Implement with `tokio::process::Command` (argv only: `git -C <path> rev-parse --abbrev-ref HEAD`, `git -C <path> rev-list --left-right --count @{upstream}...HEAD`; left = behind, right = ahead), each under `tokio::time::timeout(2 s)` with `kill_on_drop(true)`. Answer on a spawned task through the existing output, the way `mods.run` does (read it in `serve.rs`), so the main loop keeps serving. `LOGOS` in order: `favicon.png`, `favicon.ico`, `public/favicon.png`, `public/favicon.ico`, `static/favicon.png`, `static/favicon.ico`, `web/favicon.png`, `app/web/favicon.png`, `assets/icon.png`, `assets/logo.png`, `icon.png`, `logo.png`, `.github/logo.png`. Only regular files ≤ `MAX_LOGO` whose canonical path stays inside the canonical folder.
- [ ] **Step 4:** Tests pass; clippy clean.
- [ ] **Step 5: Commit** `feat(pocketd): tell the app a project's branch, upstream distance and logo`.

### Task 4: Logos and branch on the phone

**Files:**
- Create: `app/lib/data/wire/project_info.dart`, `app/lib/data/repositories/project_info_repository.dart`, `app/lib/ui/projects/project_logo.dart`
- Modify: `app/lib/data/services/pocketd_client.dart`, `app/lib/ui/projects/projects_screen.dart`, the home Projects grouping header (`grep -rn "SortMode.projects" app/lib`), `app/lib/app.dart`
- Test: `app/test/project_info_test.dart`

**Interfaces:**
- Consumes: Task 3 wire `project.info`.
- Produces: `ProjectInfo {String? branch; int? ahead; int? behind; Uint8List? logo}` with `fromJson`; `PocketdClient.projectInfo(String path) -> Future<ProjectInfo>`; `ProjectInfoRepository(feed, {DateTime Function() clock})` with `ProjectInfo? cached(machineId, path)` and `Future<ProjectInfo?> load(machineId, path)` (one request per (machine, path) in flight; cached 10 minutes; a failure cached as null for the same 10 minutes and never shown); `ProjectLogo({ProjectInfo? info, required String name, required double size})`.

- [ ] **Step 1: Failing tests:** `info_is_asked_once_and_cached` (two `load`s → one call); `it_is_asked_again_after_ten_minutes` (injected clock); `a_failure_is_quiet_and_not_retried_at_once`; widget `a_project_shows_its_logo_and_branch` (fake info with a 1×1 PNG and `branch:"main", ahead:2, behind:0` → an `Image` and the text `main ↑2`); `without_a_logo_the_initial_shows` (tile with the folder name's first letter, uppercase); `behind_shows_when_it_is_not_zero` (`↓3`).
- [ ] **Step 2:** Run — FAIL.
- [ ] **Step 3:** Implement. Logo 24 dp in rows, 40 dp on the project page, rounded by `Tk.radiusChip`, `Image.memory(gaplessPlayback: true, errorBuilder: → initial tile)`. Branch text muted 12 sp after the machine name: `main ↑2 ↓3`, zero counts omitted. Loaded on a row's first build; an offline machine shows the cached value or nothing.
- [ ] **Step 4:** Tests and analyze clean.
- [ ] **Step 5: Commit** `feat(projects): show each project's logo and branch`.

### Task 5: Bulk answers

**Files:**
- Create: `app/lib/ui/home/bulk_sheet.dart`
- Modify: `app/lib/ui/home/home_view_model.dart`, `app/lib/ui/home/home_screen.dart`, `app/lib/ui/home/answerer.dart` (return the outcome)
- Test: `app/test/bulk_test.dart`

**Interfaces:**
- Consumes: `Answerer.answer(MachineAgent, String choiceId)`, the `AgentsSource.agents` stream, `Ask {kind, risk, choices}` (`Choice.primary` is the allow choice).
- Produces: `HomeViewModel.bulkAllowable -> List<MachineAgent>` (needs-you agents whose ask is `AskKind.permission`, `Risk.normal`, not stale, not being answered, with a primary choice); `HomeViewModel.bulkHeld -> List<MachineAgent>` (permission asks with `Risk.high`: listed dimmed, "Needs a hold, answer it on its own"); `Future<BulkResult> HomeViewModel.allowAll(List<MachineAgent>)`; `BulkResult {int allowed; int changed; int failed}`; `Answerer.answer` returns `AnswerOutcome` (`ok`, `changed` when pocketd refuses with `prompt_changed`/`no_prompt`, `failed`), callers that ignore it keep working.

- [ ] **Step 1: Failing tests:** `allow_all_shows_with_two_or_more_normal_asks` ("Allow all (2)" in the Needs you header; absent with one); `the_sheet_lists_each_command_live` (open the sheet, the stream drops one agent → its row goes and the button reads "Allow 1"); `high_risk_asks_are_listed_but_not_allowed` (dimmed, not counted); `confirm_allows_each_with_its_primary_choice` (fake records `[(t1, allow), (t2, allow)]`); `a_prompt_changed_at_the_desk_is_skipped_and_counted` (fake refuses t2 with `prompt_changed` → toast "Allowed 1 · 1 had changed"); `nothing_is_sent_without_confirm` (dismissing sends nothing).
- [ ] **Step 2:** Run — FAIL.
- [ ] **Step 3:** Implement. The header button is a `TextButton` in the Needs you section header, on the "Needs you" sort only. The sheet uses the app's existing bottom-sheet pattern and rebuilds from the live stream; each row: agent title, machine, the command in mono. Confirm is a `FilledButton` "Allow N" (a tap: every item is a normal-risk ask shown in full; high risk is excluded). Answers go one by one in list order; the sheet closes after the last, then one toast with the result.
- [ ] **Step 4:** Tests and analyze clean.
- [ ] **Step 5: Commit** `feat(home): allow several waiting agents at once from a confirm sheet`.

### Task 6: Subagent threads (Claude)

**Files:**
- Modify: `pocketd/crates/agents/src/claude/` (locate a subagent's log), `pocketd/crates/pocketd/src/serve.rs` (`chat.subscribe`/`chat.older` param `subagent`)
- Test: `pocketd/crates/pocketd/tests/serve.rs`, an `agents` unit test
- Modify: `app/lib/data/services/pocketd_client.dart`, `app/lib/data/repositories/chat_repository.dart`, `app/lib/ui/chat/widgets/subagent_row.dart`; Create: `app/lib/ui/chat/subagent_screen.dart`
- Test: `app/test/subagent_test.dart`

**Interfaces:**
- Facts (checked on the owner's machine): the main log is `~/.claude/projects/<slug>/<sessionId>.jsonl`; each subagent writes `~/.claude/projects/<slug>/<sessionId>/subagents/agent-<agentId>.jsonl` with `agent-<agentId>.meta.json` holding `"toolUseId"` (the `Task`/`Agent` tool_use id = the `parent_tool_id` of the `subagent` chat event) and `"description"`. Records are ordinary Claude records with `"isSidechain": true`.
- Produces (Rust): `pub fn subagent_log(main_log: &Path, tool_use_id: &str) -> Option<PathBuf>` in the claude module; `chat.subscribe {terminal, subagent?, cursor?, window?}` opens that file with a fresh `ClaudeMapper`; `chat.older` takes the same optional `subagent`. `NO_LOG` when not found; non-Claude kinds answer `NO_CHAT` for a subagent.
- Produces (Dart): `PocketdClient.subscribeChat(terminal, {Cursor? cursor, String? subagent})`; `ChatBackend.open(machineId, terminal, {String? subagent})`, cache key `machine/terminal/sub/<id>`; `SubagentScreen` shows the chat list read-only (no composer, no ask), title `subagent.title`.

- [ ] **Step 1: Failing tests (Rust):** `subagent_log_is_found_by_its_tool_use_id` (temp dir with two meta files → the matching `.jsonl`; unknown id → `None`; an id containing `/` or `..` → `None`); serve `a_subagent_thread_streams_its_own_log` (main and subagent logs under a temp HOME → `chat.subscribe {terminal:"t1", subagent:"toolu_1"}` returns the subagent's message; appending pushes `chat.events` for that sub).
- [ ] **Step 2:** Run — FAIL. **Step 3:** Implement. **Step 4:** Green, clippy clean.
- [ ] **Step 5: Failing tests (Dart):** `tapping_a_subagent_opens_its_thread` (tap the row → `SubagentScreen` with the thread's messages and no `Key('composer')`); `a_thread_is_cached_apart_from_its_parent` (different cache keys).
- [ ] **Step 6:** Run — FAIL. **Step 7:** Implement (`SubagentRow` gains `onTap` and a trailing chevron like the work row). **Step 8:** Green, analyze clean.
- [ ] **Step 9: Commit** `feat(claude): open a subagent's own thread`.

### Task 7: OpenCode native chat

**Files:**
- Create: `pocketd/crates/agents/src/opencode/{mod.rs, locate.rs, map.rs, source.rs}`, `fixtures/opencode/tools/{session.jsonl, message.jsonl, part.jsonl}`
- Modify: `pocketd/crates/agents/Cargo.toml` (`rusqlite` current major, `features = ["bundled"]`), `pocketd/crates/agents/src/chat.rs` (trait), `pocketd/crates/agents/src/agent.rs` (`has_chat` includes `Opencode`), `pocketd/crates/pocketd/src/serve.rs` (`ChatSub.source: Box<dyn Source>`, `open_source` picks OpenCode)
- Test: unit tests in `opencode/*.rs`, `pocketd/crates/pocketd/tests/serve.rs`

**Interfaces:**
- Facts (read-only look at the owner's DB, opencode 1.19.6): `~/.local/share/opencode/opencode.db` (WAL). Tables: `session(id, project_id, parent_id, directory, title, time_created, time_updated, …)`, `message(id, session_id, time_created, time_updated, data JSON)`, `part(id, message_id, session_id, time_created, time_updated, data JSON)`, `todo(session_id, content, status, priority, position, …)`. The JSON shapes of `message.data` and `part.data` come from the capture, not from memory.
- Produces (Rust): `pub trait Source: Send { fn window(&mut self, n: usize) -> io::Result<Page>; fn poll(&mut self) -> io::Result<(Vec<ChatEvent>, Cursor)>; fn older(&self, before: &Cursor, n: usize) -> Page; fn model(&self) -> Option<&str>; }`, implemented by `ChatSource` and `OpencodeSource`. The OpenCode locator picks the earliest session with `directory == cwd` (trailing `/` trimmed), `parent_id IS NULL`, `time_created >= terminal.created_ms`, not already taken. Cursor `{file: "<db path>#<session id>", offset: <max part.time_updated seen>}`. `window` returns the whole session up to 2000 events with `has_older: false`; `older` returns an empty page. Open with `SQLITE_OPEN_READ_ONLY` and `busy_timeout(200 ms)`; `SQLITE_BUSY`/`LOCKED` in `poll` returns no events that tick (Review Focus 5).
- Mapping (by `part.data.type`, confirmed against the capture): text → `message` (role from its message's `data.role`), reasoning → `thinking`, tool → `tool` (kind by tool name: `bash`→bash, `read`→read, `edit`/`write`/`patch`→edit, `grep`/`glob`/`list`→search, `webfetch`→web, `task`→task, else other; status from its state), todo updates → `plan`. A part updated in place keeps its event id, so the app replaces it.

- [ ] **Step 1: Capture.** Make a scratch dir in the session scratchpad with a one-line `README.md`; `hc run --bg --no-parent --no-notify --name pocket-scratch-opencode --label pocket-scratch=1 --cwd <dir> --json $HOME/.local/bin/opencode`; answer any first-run prompt; `hc send` "Read README.md, run ls, make a two-item todo list, then say done"; `hc wait`; dump that session's `session`, `message`, `part` (and `todo`) rows through a read-only connection to `fixtures/opencode/tools/` as one JSON object per line. `hc kill` and `hc rm` the scratch terminal by its address. Grep the fixture for `@` and the owner's username; remove anything private.
- [ ] **Step 2: Failing tests:** `opencode_messages_are_the_typed_text_and_the_reply`; `opencode_tools_map_to_kinds_with_status`; `opencode_todos_are_the_plan`; `opencode_a_part_updated_keeps_its_event_id`; source tests on a temp SQLite built from the fixture rows: `the_session_for_the_terminal_is_found_by_folder_and_time`; `poll_returns_only_parts_updated_since_the_cursor`; `a_busy_database_is_no_events_not_an_error` (the test holds an exclusive write transaction on the temp DB while polling); serve `an_opencode_agent_has_a_native_chat`.
- [ ] **Step 3:** Run — FAIL. **Step 4:** Implement: first put `ChatSource` behind `Source` (all existing tests stay green, including Task 6's), then the OpenCode modules. **Step 5:** All Rust tests green, clippy clean.
- [ ] **Step 6:** `tool/build-pocketd.sh` succeeds (bundled SQLite through zig for both musl targets); if it cannot, stop and report rather than dropping `bundled`.
- [ ] **Step 7: Commits** `test(opencode): capture a scratch opencode session` (fixture), then `feat(opencode): show opencode agents as a native chat`.

---

## Coverage

- §7.2 ⋮ menu: Terminal and Files exist; Rename and End agent with a hold (T1). Projects: folders opened recently and Open folder (T2), logos (T3, T4). Card bulk answers with a confirm sheet (T5). Subagents as tappable threads (T6, Claude only: agy subagent logs were never captured). §7.3 Coverage: OpenCode (T7); omp, pi, Gemini wait on installation.
- Order: T3 before T4 (wire). T6 before T7 (both touch `chat.subscribe`; T7's refactor keeps T6's tests green). The rest are independent.
