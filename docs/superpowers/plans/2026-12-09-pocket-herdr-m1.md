# pocket-herdr Milestone 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A new public repo `pocket-herdr` whose Android app connects to saved machines over SSH, installs and runs the `pocketd` companion beside herdr-core, shows every agent in one sortable home list, shows Claude Code and Codex agents as native chats, answers their permission prompts safely, and is built, tested and released automatically.

**Architecture:** `pocketd` (Rust) runs on each machine as `pocketd serve` on one SSH exec channel, talks newline JSON-RPC 2.0 to herdr-core's socket, maps terminals to agents and agent session logs to normalised chat events, and speaks newline JSON-RPC 2.0 to the phone over stdin/stdout. The Flutter app keeps one SSH link per machine in its own isolate, uploads the `pocketd` binary bundled in the APK, and renders ready view models: `ui/` → view models → `data/repositories` → `data/services`.

**Tech Stack:** Rust stable (tokio, serde_json, sha2, clap), cargo-zigbuild for `x86_64-unknown-linux-musl` and `aarch64-unknown-linux-musl`; Flutter stable (Dart 3), `dartssh2`, `flutter_secure_storage`, `path_provider`, `markdown_widget`, `cryptography`, `fake_async`; GitHub Actions, release-please.

**Spec:** `docs/design.md`.

## Global Constraints

- Repo: `~/Projects/pocket-herdr`, public GitHub repo `pocket-herdr` under the owner's account, licence Apache-2.0. Written from scratch: copy no code from other apps, and never mention any other app in the repo.
- Commits: Conventional Commits (`type(scope): summary`, imperative, lower case, no full stop, ~70 chars), authored by the configured git user only, **no `Co-Authored-By` or any other trailer**. One logical change per commit.
- Never kill a process you did not start: no `pkill -f`, `killall` or name kills. Keep the PID or hc terminal address of what you spawn; end only that.
- Never call a mutating hc method with empty params. Scratch terminals always carry the label `pocket-scratch=1` and a real `name`, and are removed (`terminal.kill` then `terminal.rm` on their own address) when done.
- Anything that reaches a remote shell is argv, or a validated value inside quotes, with an injection test.
- Tests never depend on the clock, the CPU or another test: no fixed sleeps, no stopwatch bounds; await events, poll a condition with a bounded retry count, or inject a clock.
- herdr-core facts come from `hc schema` / `rpc.discover` (hc ≥ 0.1.23), never from memory. Socket: `$XDG_RUNTIME_DIR/herdr-core/<session>.sock`, fallback `/run/user/<uid>/herdr-core/<session>.sock`, default session `default`.
- Phase authority is hc `status.state` (`idle | working | done | blocked | error`, `kind` = `permission | question | auth`). No status reported → phase `unknown`. No screen scraping to guess phase.
- Nothing is ever approved silently, by default, on a timeout or by retry. An answer is applied only if a fresh `terminal.read` still shows the same prompt.
- Network, crypto and decoding run off the Flutter UI isolate.
- Versions start at `0.1.0`. Android versionCode = `major*1_000_000 + minor*1_000 + patch`.
- Not Claude's colours. M1 uses one placeholder dark palette in a single token file; the real palette is chosen later by prototype.
- Agent log and prompt-screen fixtures are captured from real agents (Task 4), never hand-written.

## Review Focus

1. **Answered at the desk while the phone shows the card** → phone's Allow must fail with "Already answered at the desk" and the card disappear; never press keys into a different prompt. (Task 8 test `answer_refuses_when_prompt_changed`; Task 11 test `answer_prompt_changed_shows_toast_and_clears_card`.)
2. **Link drops mid-stream and reconnects** → chat resumes from its cursor with no duplicate and no missing events. (Task 6 test `resume_from_cursor_has_no_gap_or_duplicate`; Task 12 tests `reducer_ignores_events_at_or_before_cursor`, `reconnect_resubscribes_from_cursor`.)
3. **Two Claude Code agents in the same folder** → each terminal shows its own conversation. (Task 5 test `two_terminals_same_cwd_get_distinct_logs`.)
4. **Huge logs and tool output** (50 MB jsonl, 1 MB command output) → first paint gets only the last 300 events, tool output is cut to its last 4 KiB with `truncated: true`, older history on request. (Task 6 test `initial_window_is_last_300`; Task 5 test `tool_output_tail_capped_at_4096`.)
5. **Machine has no hc, hc not running, or an old pocketd** → Test and the home list say which, with the next step; no spinner forever. (Task 9 tests `classifies_missing_hc`, `classifies_hc_not_running`, `replaces_other_version_pocketd`; Task 10 test `test_reports_each_failure_cause`.)

---

## File structure

```
pocket-herdr/
  AGENTS.md                 who it is for, principles, engineering rules (spec §1, §5)
  CLAUDE.md -> AGENTS.md
  LICENSE                   Apache-2.0
  README.md                 what it is, install, build
  CHANGELOG.md              managed by release-please
  docs/design.md            the spec
  docs/superpowers/plans/   this plan
  fixtures/
    claude/<case>/          session.jsonl, screens/*.txt, meta.json (captured)
    codex/<case>/           same
    hc/                     recorded hc responses (terminal.list, events)
    wire/                   one JSON file per wire message, decoded by Rust and Dart tests
  pocketd/                  Cargo workspace
    crates/hc/              herdr-core client: socket path, JSON-RPC, events
    crates/agents/          Agent model, ChatEvent model, locators, mappers, asks, risk
    crates/pocketd/         binary: `serve`, `version`; the phone wire
  app/                      Flutter app, package `pocket_herdr`, id `dev.pocketherdr.app`
    lib/main.dart, lib/app.dart
    lib/data/wire/          Dart mirrors of the wire types
    lib/data/services/      ssh_link.dart (isolate), installer.dart, pocketd_client.dart,
                            machine_store.dart, cache_store.dart, keys.dart
    lib/data/repositories/  machines_repository.dart, agents_repository.dart, chat_repository.dart
    lib/ui/theme/           tokens.dart
    lib/ui/home/            home_view_model.dart, home_screen.dart, agent_card.dart, ask_card.dart
    lib/ui/chat/            chat_state.dart, chat_view_model.dart, chat_screen.dart, widgets/*.dart
    lib/ui/machines/        machines_screen.dart, machine_form.dart, machine_form_view_model.dart
    lib/ui/settings/        settings_screen.dart
    lib/ui/shell/           tabs.dart, toast.dart, hold_button.dart
    assets/pocketd/         filled by tool/build-pocketd.sh (gitignored)
  tool/check.sh, tool/capture.sh, tool/build-pocketd.sh, tool/check-version.sh
  .github/workflows/ci.yml, release.yml, release-please.yml
  .github/dependabot.yml, release-please-config.json, .release-please-manifest.json
```

## The wire (phone ↔ pocketd), decided here

Newline-delimited JSON-RPC 2.0 over the exec channel's stdin/stdout. stderr is a log.

Phone → pocketd requests:

| method | params | result |
| --- | --- | --- |
| `hello` | `{app_version}` | `{pocketd_version, hc_version, machine, user}`; error `-32010 version_mismatch` if `app_version != pocketd_version`; `-32030 hc_not_running` (`data.socket`) |
| `agents.subscribe` | `{}` | `{agents: [Agent]}`, then notifications `agents.changed {upsert: [Agent], removed: [terminal]}` |
| `chat.subscribe` | `{terminal, cursor?: Cursor, window?: 300}` | `{sub, events: [ChatEvent], cursor, has_older}`, then `chat.events {sub, events, cursor}` |
| `chat.older` | `{terminal, before: Cursor, limit: 300}` | `{events, has_older}` |
| `chat.unsubscribe` | `{sub}` | `{}` |
| `agent.send` | `{terminal, text}` | `{}` (hc `terminal.send`) |
| `agent.interrupt` | `{terminal}` | `{}` (hc `terminal.interrupt`) |
| `ask.answer` | `{terminal, ask_id, choice_id}` | `{}`; errors `-32020 prompt_changed`, `-32021 no_prompt` |
| `screen.read` | `{terminal, lines: 200}` | `{text}` (fallback view) |

Types (serde `snake_case`; Dart mirrors field for field):
- `Agent {terminal /* hc address, e.g. "t2p" */, kind: "claude"|"codex"|"omp"|"agy"|"opencode"|"pi"|"gemini"|"other", title, cwd, project_root?, phase: "needs_you"|"working"|"idle"|"done"|"error"|"unknown", phase_since_ms, activity?, ask?: Ask, has_chat: bool}`
- `Ask {id /* first 16 hex of sha256 of the normalised prompt text */, kind: "permission"|"question"|"auth", subject, command?, choices: [Choice], risk: "normal"|"high"}`; `Choice {id, label, primary: bool}`
- `Cursor {file /* log path */, offset /* bytes */}`
- `ChatEvent`, tagged by `type`: `message {id, role: "user"|"agent", text}`, `thinking {id, text}`, `tool {id, name, kind: "read"|"edit"|"bash"|"search"|"web"|"task"|"other", title, status: "running"|"ok"|"error", summary?, diff?, output_tail?, truncated}`, `plan {id, items: [{text, status: "pending"|"active"|"done"}]}`, `subagent {id, parent_tool_id, title, model?}`. A later event with the same `type`+`id` replaces the earlier one.

Each type has a file in `fixtures/wire/` that both test suites round-trip.

---

### Task 1: Repo, toolchain, skeletons and CI

**Files:**
- Create: the top-level files in the tree, `pocketd/Cargo.toml` (workspace, version `0.1.0`), three crate skeletons, `app/` via `flutter create`, `tool/check.sh`, `.github/workflows/ci.yml`, `.github/dependabot.yml`, `.gitignore`
- Test: `pocketd/crates/pocketd/tests/cli.rs`, `app/test/smoke_test.dart`

**Interfaces:**
- Produces: `pocketd version` prints `pocketd <CARGO_PKG_VERSION>`. `tool/check.sh [--quick]` runs `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` (skipped with `--quick`), `cargo test` in `pocketd/`, then `flutter analyze` and `flutter test` in `app/`; stops non-zero at the first failure; env `FLUTTER` overrides the flutter binary.

- [x] **Step 1:** Install Flutter stable to `~/development/flutter` (`git clone https://github.com/flutter/flutter.git -b stable ~/development/flutter`), put its `bin` on PATH, run `flutter doctor` until the Android toolchain line is ✓. Install `zig`, `cargo install cargo-zigbuild`, `rustup target add x86_64-unknown-linux-musl aarch64-unknown-linux-musl`.
- [x] **Step 2:** `mkdir ~/Projects/pocket-herdr`, `git init -b main`. Copy the spec to `docs/design.md` and this plan to `docs/superpowers/plans/`. Write `LICENSE` (Apache-2.0 text, copyright 2026 the owner's git user name), `AGENTS.md` (spec §1 "Who it is for" and principles, §5 engineering rules, the Commits rule above, commands via `tool/check.sh`), `CLAUDE.md` symlink, `README.md`, `.gitignore` (`target/`, Flutter defaults, `app/assets/pocketd/`, `*.jks`, `key.properties`).
- [x] **Step 3:** Failing test `cli.rs::version_prints_semver`: stdout of `pocketd version` matches `^pocketd 0\.1\.0\n$`. `cargo test` → FAIL.
- [x] **Step 4:** Create the workspace and crates `hc` (lib), `agents` (lib), `pocketd` (bin, clap subcommands `serve`, `version`). `cargo test` → PASS.
- [x] **Step 5:** `flutter create --org dev.pocketherdr --project-name pocket_herdr --platforms android app`; replace the counter with a `MaterialApp` showing `pocket-herdr`; `smoke_test.dart::app_starts` finds that text. In `AndroidManifest.xml` add `<meta-data android:name="io.flutter.embedding.android.EnableImpeller" android:value="false"/>` with an XML comment: Skia measured faster than Impeller on Mali GPUs; re-measure before removing.
- [x] **Step 6:** Write `tool/check.sh`; run it → PASS.
- [x] **Step 7:** `ci.yml` on `push` and `pull_request`: job `pocketd` (ubuntu-latest, `dtolnay/rust-toolchain@stable` with clippy+rustfmt, `Swatinem/rust-cache`, fmt/clippy/test in `pocketd/`) and job `app` (`subosito/flutter-action@v2` channel stable with cache; pub get, analyze, test). `dependabot.yml`: `cargo` (`/pocketd`), `pub` (`/app`), `github-actions` (`/`), weekly, grouped.
- [x] **Step 8:** Commit `chore: bootstrap repo with pocketd and app skeletons and ci`. Confirm with the owner, then `gh repo create pocket-herdr --public --source . --push`; protect `main` requiring checks `pocketd` and `app`; `gh run watch` → green.

### Task 2: herdr-core client (`crates/hc`)

**Files:**
- Create: `pocketd/crates/hc/src/{lib.rs,path.rs,rpc.rs,types.rs}`, `fixtures/hc/`
- Test: unit tests per file; `pocketd/crates/hc/tests/live.rs` (runs only with `POCKET_LIVE_HC=1`)

**Interfaces:**
- Produces:
  - `pub fn socket_path(session: &str, env: &Env) -> Result<PathBuf, HcError>`, `pub struct Env { pub xdg_runtime_dir: Option<PathBuf>, pub uid: u32 }`; session must match `^[A-Za-z0-9_-]{1,64}$`.
  - `pub struct Hc`: `async fn connect(path: &Path) -> Result<Hc, HcError>`, `async fn call<T: DeserializeOwned>(&self, method: &str, params: Value) -> Result<T, HcError>`, `async fn subscribe(path: &Path, params: Value) -> Result<(Vec<Terminal>, mpsc::Receiver<HcEvent>), HcError>` (own connection).
  - `pub enum HcError { NotRunning(PathBuf), Api { code: i64, message: String }, Closed, Io(String), Protocol(String) }`, `fn fatal(&self) -> bool` (true for `Protocol`).
  - `types.rs`: `Terminal { address, argv, cwd, created_ms, name, title, labels, state, status: Option<Status>, status_ms, foreground: Option<Foreground>, exit_code }`, `Status { state, kind, msg, title, progress, app }`, `Foreground { pid, name, argv, cwd }`, `HcEvent` per the schema's event notification; unknown fields ignored.

- [x] **Step 1: Failing tests:** `uses_xdg_runtime_dir` (`/run/x`, `default` → `/run/x/herdr-core/default.sock`); `falls_back_to_run_user_uid` (none, 1000 → `/run/user/1000/herdr-core/default.sock`); `rejects_unsafe_session` (`"../x"`, `"a b"`, `""`); against a `tokio::net::UnixListener` fake: `call_roundtrips_result`, `call_maps_jsonrpc_error_to_api` (−32601), `closed_socket_fails_pending_calls_with_closed`, `subscribe_yields_snapshot_then_events_in_order`, `missing_socket_is_not_running`.
- [x] **Step 2:** `cargo test -p hc` → FAIL.
- [x] **Step 3:** Implement; take snapshot/event shapes from `hc schema`. Record one real `terminal.list` and real events (read-only methods only) into `fixtures/hc/`, replacing the home path with `/home/user`.
- [x] **Step 4:** `cargo test -p hc` → PASS; `POCKET_LIVE_HC=1 cargo test -p hc --test live` (`hello`, `terminal.list`) → PASS.
- [x] **Step 5:** Commit `feat(hc): add herdr-core socket client with events`.

### Task 3: Agent model and wire types (`crates/agents`)

**Files:**
- Create: `pocketd/crates/agents/src/{lib.rs,agent.rs,wire.rs}`, `fixtures/wire/*.json` (one per wire type)
- Test: unit tests in `agent.rs`; `pocketd/crates/agents/tests/wire_fixtures.rs`

**Interfaces:**
- Consumes: `hc::types::Terminal`.
- Produces: `wire.rs` with every type in "The wire". `pub fn agent_from_terminal(t: &Terminal) -> Option<Agent>`: `None` when there is no `status.app` and the foreground argv[0] basename is not a known agent; `kind` from `status.app` (`claude-code`→claude, `codex`, `antigravity`→agy, `omp`, `opencode`, `pi`, `gemini`, else other), falling back to the foreground basename; phase `blocked`→needs_you, `working`, `idle`, `done`, `error`, no status → unknown; `phase_since_ms` = `status_ms` or `created_ms`; `title` = `name`, else `title`, else `status.title`, else cwd basename; `activity` = `status.msg`; `ask: None` (Task 8); `has_chat` true only for claude and codex.

- [x] **Step 1: Failing tests** (from `fixtures/hc/`): `blocked_claude_is_needs_you`, `no_status_is_unknown_not_idle`, `plain_shell_is_not_an_agent`, `kind_falls_back_to_foreground_argv`, `title_prefers_name_then_title_then_cwd_basename`, `only_claude_and_codex_have_chat`; `every_wire_fixture_roundtrips` (deserialise each `fixtures/wire/*.json`, re-serialise, equal JSON).
- [x] **Step 2:** FAIL. **Step 3:** implement. **Step 4:** PASS.
- [x] **Step 5:** Commit `feat(agents): derive agents from herdr-core terminals`.

### Task 4: Capture tool and real fixtures

**Files:**
- Create: `tool/capture.sh`, `fixtures/claude/{plain-turn,bash-permission,edit-and-todo,subagent}/`, `fixtures/codex/{plain-turn,exec-approval,apply-patch}/`

**Interfaces:**
- Produces: `tool/capture.sh <claude|codex> <case> "<prompt>"`: makes a scratch git repo in `mktemp -d`; starts the agent with `hc run --bg` labelled `pocket-scratch=1`, named `capture-<case>`, in that cwd; sends the prompt (`terminal.send`); polls `terminal.get` (at most 600 polls, 1 s apart) until `blocked` or `done`, saving `terminal.read` to `screens/NN.txt` on each status change; copies the agent's session log to `session.jsonl`; writes `meta.json {agent, cli_version, cwd, terminal_created_ms, captured_at}`; kills and removes only its own terminal address. Replaces the scratch path with `/work` and the home path with `/home/user` in every saved file. `--self-test` rejects an unknown agent and a case outside `^[a-z0-9-]+$`.

- [x] **Step 1:** Write the script; `tool/capture.sh --self-test` → exit 0.
- [x] **Step 2:** Capture each case (prompts: plain-turn "say hello"; bash-permission "run ls -la in a shell"; edit-and-todo "make a todo list, then create hello.txt"; subagent "use a subagent to list the files"; codex exec-approval in its default approval mode "run ls -la"; apply-patch "create hello.txt"). For permission cases capture the blocked screen, answer at the desk, capture again.
- [x] **Step 3:** Redact secrets (e.g. Codex `session_meta.creator_*`, any token, account id or email) to `REDACTED`; `grep -rEi 'sk-[a-z0-9]|token"|creator_(user|account)_id": "[^R]|@[a-z0-9-]+\.[a-z]' fixtures/` → no output.
- [x] **Step 4:** Commit `test: capture claude and codex fixtures from real agents`.

### Task 5: Claude Code locator and mapper

**Files:**
- Create: `pocketd/crates/agents/src/{log.rs,claude/mod.rs,claude/locate.rs,claude/map.rs}`
- Test: unit tests using `fixtures/claude/*`

**Interfaces:**
- Consumes: wire types (Task 3), fixtures (Task 4).
- Produces:
  - `log::read_from(path: &Path, offset: u64) -> io::Result<(Vec<String>, u64)>`: complete lines only; a partial last line is not consumed.
  - In `lib.rs`: `pub trait Mapper: Send { fn map_line(&mut self, line: &str) -> Vec<ChatEvent>; }`, `pub trait Locator: Send + Sync { fn locate(&self, t: &Terminal, taken: &HashSet<PathBuf>, home: &Path) -> Option<PathBuf>; }`.
  - `ClaudeLocator`: dir `<home>/.claude/projects/<slug>/`, slug = cwd with every char outside `[A-Za-z0-9]` replaced by `-`; among `*.jsonl` not in `taken`, the file whose first record `timestamp` is ≥ `created_ms − 2000` and nearest to it; else the most recently modified not taken.
  - `ClaudeMapper`: `user` records with text content → `message{role:user}` (skip `isMeta` and tool-result-only records except to complete tools); `assistant` blocks: `text` → `message{role:agent}` (id = message id + block index), `thinking` → `thinking`, `tool_use` → `tool{running}` with kind by name (`Read`→read; `Edit|MultiEdit|Write|NotebookEdit`→edit, `diff` from `old_string`/`new_string` or `content` as `-`/`+` lines; `Bash`→bash, title = command; `Grep|Glob`→search; `WebFetch|WebSearch`→web; `Task|Agent`→task, also emits `subagent{parent_tool_id}`; else other); `TodoWrite` → `plan`; `tool_result` → same tool id `ok|error`, `output_tail` = last 4096 bytes on a char boundary, `truncated`. Unknown records → nothing, never a panic.

- [x] **Step 1: Failing tests:** `slug_replaces_non_alphanumerics` (`/home/u/my.proj` → `-home-u-my-proj`); `two_terminals_same_cwd_get_distinct_logs` (two files, terminals created 5 min apart, second call passes the first result in `taken`); `partial_last_line_not_consumed`; `plain_turn_maps_user_then_agent_message`; `bash_permission_maps_running_bash_tool_with_command_title`; `edit_maps_diff_with_minus_and_plus_lines`; `todowrite_maps_plan_items_with_status`; `subagent_maps_task_tool_and_subagent_event`; `tool_output_tail_capped_at_4096` (synthetic 1 MB result → `len <= 4096`, `truncated`); `garbage_line_yields_nothing`.
- [x] **Step 2:** `cargo test -p agents claude` → FAIL. **Step 3:** implement. **Step 4:** PASS.
- [x] **Step 5:** Commit `feat(claude): map claude code session logs to chat events`.

### Task 6: Codex locator and mapper, chat windows and resume

**Files:**
- Create: `pocketd/crates/agents/src/{chat.rs,codex/mod.rs,codex/locate.rs,codex/map.rs}`
- Test: unit tests using `fixtures/codex/*` and synthetic logs

**Interfaces:**
- Consumes: `Mapper`, `Locator`, `log::read_from` (Task 5).
- Produces:
  - `CodexLocator`: scan `<home>/.codex/sessions/YYYY/MM/DD/` for the terminal's creation day and the day before (UTC and local); read only each file's first line (`session_meta`); match `payload.cwd == cwd`, `payload.timestamp` ≥ `created_ms − 2000`, nearest, not taken.
  - `CodexMapper`: `response_item` payloads: `message` user/assistant `content[].text` → `message` (skip developer/system and the injected environment-context user message), `reasoning` summary → `thinking`, `function_call`/`custom_tool_call` → `tool{running}` (`shell`/`exec_command` → bash, title = joined command; `apply_patch` → edit, `diff` = patch; `update_plan` → `plan`; else other), `function_call_output` → same call id `ok|error` with the capped tail. `event_msg` → nothing in M1. Field names as found in the captured fixtures.
  - `chat::ChatSource { path, mapper }`: `fn window(&mut self, n: usize) -> (Vec<ChatEvent>, Cursor, bool)` (maps the file, keeps a compacted list where same `type`+`id` replaces, returns the last `n` and `has_older`); `fn poll(&mut self) -> (Vec<ChatEvent>, Cursor)` (new complete lines only); `fn older(&self, before: &Cursor, n: usize) -> (Vec<ChatEvent>, bool)`.

- [x] **Step 1: Failing tests:** `codex_matches_session_by_cwd_and_time`; `codex_plain_turn_skips_environment_context`; `codex_exec_maps_bash_tool_title`; `codex_apply_patch_maps_edit_diff`; `initial_window_is_last_300` (1,000-event synthetic log → 300, `has_older`); `resume_from_cursor_has_no_gap_or_duplicate` (window; append 5 lines ending in a partial; poll; append the rest; poll → concatenation equals a fresh full map); `older_returns_events_before_cursor`.
- [x] **Step 2:** FAIL. **Step 3:** implement. **Step 4:** PASS.
- [x] **Step 5:** Commit `feat(codex): map codex rollout logs and add chat windows`.

### Task 7: `pocketd serve`

**Files:**
- Create: `pocketd/crates/pocketd/src/{serve.rs,wire_io.rs,state.rs}`
- Test: `pocketd/crates/pocketd/tests/serve.rs` (spawns the binary, drives stdin/stdout, fake hc socket from `fixtures/hc/`)

**Interfaces:**
- Consumes: `hc::Hc`, `agents::{agent_from_terminal, ClaudeLocator, CodexLocator, ChatSource}`.
- Produces: every wire method except `ask.answer`. Socket from env `POCKET_HC_SOCKET` (tests) else `socket_path("default", ..)`. One hc subscription feeds the agent table; `agents.changed` carries only agents whose serialised form changed. `chat.subscribe` locates the log (cache terminal→path; pass taken paths), returns `window(300)` (or `poll` from the given cursor), then sends `chat.events` when the file grows: check on each hc event for that terminal and every 1 s, only while subscribed. Exits on stdin EOF.

- [x] **Step 1: Failing tests:** `hello_reports_versions`; `hello_rejects_other_app_version` (−32010); `hello_reports_hc_not_running` (−32030); `agents_subscribe_returns_snapshot_then_changes_only`; `chat_subscribe_streams_appended_lines` (append to the fake log, await the notification); `chat_subscribe_with_cursor_sends_only_newer`; `exits_on_stdin_eof`.
- [x] **Step 2:** FAIL. **Step 3:** implement. **Step 4:** PASS. Locally with hc running: `printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"agents.subscribe","params":{}}' | target/debug/pocketd serve` lists the real agents.
- [x] **Step 5:** Commit `feat(pocketd): serve agents and chat streams to the phone`.

### Task 8: Prompts, risk and safe answers

**Files:**
- Create: `pocketd/crates/agents/src/ask/{mod.rs,claude.rs,codex.rs,risk.rs}`; modify `pocketd/crates/pocketd/src/serve.rs`
- Test: unit tests on `fixtures/*/*/screens/*.txt`; additions to `tests/serve.rs`

**Interfaces:**
- Produces:
  - `pub fn parse_prompt(kind: AgentKind, screen: &str) -> Option<ParsedPrompt>`, `ParsedPrompt { ask: Ask, keys_for: HashMap<String, Vec<String>> }`. Finds the prompt box in the last 40 lines; numbered options → choices (`primary` = the first "Yes"); the command or file → `command`; the question line → `subject`; keys = the option's number (e.g. `["1"]`), confirmed against the captured screens. `ask.id` = first 16 hex of sha256 of the prompt box text with whitespace runs collapsed and spinner/timer lines dropped. `ask.kind` from hc `status.kind` when present.
  - `risk::classify(command: &str) -> Risk`: `high` for `rm` with `-r`/`-rf`/`-fr`, `git push` with `--force`/`-f`, `git reset --hard`, `git clean -f`, `sudo `, a pipe into `sh`/`bash`, `dd `, `mkfs`, `chmod -R`, `chown -R`, `> /dev/`, `DROP TABLE`, `kubectl delete`, `terraform destroy`; else `normal`.
  - `serve`: when an agent becomes `needs_you`, and on each status change while it stays blocked, `terminal.read` → `parse_prompt` → `agent.ask`. `ask.answer`: fresh `terminal.read` → `parse_prompt`; `None` → −32021; `ask.id != ask_id` → −32020; else `terminal.keys` with `keys_for[choice_id]`. Never retries.

- [x] **Step 1: Failing tests:** `claude_bash_permission_parses_command_and_choices`; `codex_exec_approval_parses_command_and_choices`; `same_prompt_same_id_across_redraws`; `answer_refuses_when_prompt_changed` (fake hc returns screen A, then screen B on the answer read → −32020 and the fake recorded no `terminal.keys`); `answer_with_no_prompt_is_no_prompt`; `answer_sends_option_keys` (fake recorded `terminal.keys {keys:["1"]}`); `rm_rf_is_high`, `force_push_is_high`, `ls_is_normal`, `rm_single_file_is_normal`.
- [x] **Step 2:** FAIL. **Step 3:** implement. **Step 4:** PASS.
- [x] **Step 5:** Commit `feat(agents): parse prompts and answer them only when unchanged`.

### Task 9: SSH link, installer and pocketd client (app)

**Files:**
- Create: `app/lib/data/wire/{agent.dart,ask.dart,chat_event.dart,cursor.dart}`, `app/lib/data/services/{ssh_link.dart,installer.dart,pocketd_client.dart}`, `tool/build-pocketd.sh`
- Modify: `app/pubspec.yaml` (`dartssh2`, `crypto`; asset dir `assets/pocketd/`)
- Test: `app/test/wire_fixtures_test.dart`, `app/test/installer_test.dart`, `app/test/pocketd_client_test.dart`

**Interfaces:**
- Produces:
  - Wire classes with `fromJson`/`toJson` mirroring Task 3; `ChatEvent` is a sealed class.
  - `tool/build-pocketd.sh`: `cargo zigbuild --release --target x86_64-unknown-linux-musl --target aarch64-unknown-linux-musl`, copies to `app/assets/pocketd/pocketd-x86_64-linux`, `pocketd-aarch64-linux`, writes `app/assets/pocketd/SHA256SUMS`.
  - `enum LinkFailure { unreachable, authFailed, hostKeyChanged, unsupportedArch, hcMissing, hcNotRunning, installFailed, versionMismatch, closed }`, `class LinkError implements Exception { final LinkFailure kind; final String detail; }`.
  - `Installer.plan({required String unameM, required String? remoteSha, required String version}) -> InstallStep` (`upToDate`, `upload(assetName)`, `unsupported`): `x86_64|amd64` → x86_64, `aarch64|arm64` → aarch64; throws `ArgumentError` unless `version` matches `^\d+\.\d+\.\d+$`. `Installer.uploadCommand(version)` = `sh -c 'mkdir -p "$HOME/.pocket-herdr/bin" && cat > "$HOME/.pocket-herdr/bin/pocketd-<v>.tmp" && chmod 700 "$HOME/.pocket-herdr/bin/pocketd-<v>.tmp" && mv "$HOME/.pocket-herdr/bin/pocketd-<v>.tmp" "$HOME/.pocket-herdr/bin/pocketd-<v>"'` with the binary on stdin; the sha is re-checked after upload; `command -v hc` empty → `hcMissing`.
  - `SshLink` (own `Isolate`): `Future<void> connect(MachineProfile p)`, `Stream<LinkState> states`, `Future<Map<String, Object?>> call(String method, Map<String, Object?> params)`, `Stream<RpcNotification> notifications`, `Future<void> close()`. Inside: dartssh2 connect with host-key trust on first use (mismatch → `hostKeyChanged`), install, exec `"$HOME/.pocket-herdr/bin/pocketd-<v>" serve`, line JSON-RPC, `hello`, keepalive 30 s.
  - `PocketdClient(SshLink)`: `Future<List<Agent>> subscribeAgents()`, `Stream<AgentsChanged> agentChanges`, `Future<ChatWindow> subscribeChat(String terminal, {Cursor? cursor})`, `Stream<ChatDelta> chatEvents(String sub)`, `Future<OlderPage> older(String terminal, Cursor before)`, `Future<void> unsubscribeChat(String sub)`, `send(terminal, text)`, `interrupt(terminal)`, `answer(terminal, askId, choiceId)`, `Future<String> readScreen(terminal)`; maps −32010/−32020/−32021/−32030 to `VersionMismatch`, `PromptChanged`, `NoPrompt`, `HcNotRunning`.

- [x] **Step 1: Failing tests:** `every_wire_fixture_roundtrips` (reads `../fixtures/wire/*.json`); `maps_uname_to_assets`; `up_to_date_when_sha_matches`; `replaces_other_version_pocketd`; `rejects_non_semver_version` (`'0.1.0; rm -rf ~'` throws); `upload_command_has_only_validated_version_inside_quotes`; with an in-memory line stream: `maps_prompt_changed_error`, `classifies_missing_hc`, `classifies_hc_not_running`, `routes_chat_notifications_by_sub`.
- [x] **Step 2:** `flutter test` → FAIL. **Step 3:** implement. **Step 4:** PASS; manually link to `localhost` over SSH and get `hello`.
- [x] **Step 5:** Commit `feat(ssh): link to machines and install pocketd from the apk`.

### Task 10: Machines (store, keys, form, Test)

**Files:**
- Create: `app/lib/data/services/{machine_store.dart,keys.dart}`, `app/lib/data/repositories/machines_repository.dart`, `app/lib/ui/machines/{machines_screen.dart,machine_form.dart,machine_form_view_model.dart}`
- Test: `app/test/machine_store_test.dart`, `app/test/keys_test.dart`, `app/test/machine_form_test.dart`

**Interfaces:**
- Produces:
  - `MachineProfile {id, name, host, port = 22, user, auth: KeyAuth(privateKeyPem) | PasswordAuth(password), jumpHost?, hcSession = 'default', hostKey?}`; JSON with `v: 1`.
  - `MachineStore` over `flutter_secure_storage`: `Future<List<MachineProfile>> load()`, `save(p)`, `remove(id)`.
  - `Keys.generateEd25519() -> Future<({String privatePem, String publicLine})>` using `cryptography`, OpenSSH formats; public line ends with ` pocket-herdr`.
  - `MachinesRepository`: one `PocketdClient` per saved machine, `Stream<Map<String, LinkState>> links`, `Stream<TestProgress> test(MachineProfile)` (steps connect → install → hello on a throwaway link; failure carries its `LinkFailure` and next step, e.g. `hcMissing` → "Install herdr-core on this machine, then test again.", `hostKeyChanged` → "This machine's key changed. Check it before trusting the new one.").
  - UI: Machines tab (list with link state; tap → form). Form: name, host, port (1-65535), user, auth (Generate key → public key shown with Copy; Import key; Password), jump host, hc session (validated like Task 2); Test shows each step and the failure line; Save keeps typed values on failure.

- [x] **Step 1: Failing tests:** `profile_roundtrips_through_secure_storage_only`; `generated_key_is_openssh_ed25519` (public starts `ssh-ed25519 `, private loads in dartssh2); `test_reports_each_failure_cause` (fake link failing at each stage → matching failure and next step text); `form_keeps_typed_values_after_failed_test`; `port_out_of_range_is_rejected`.
- [x] **Step 2:** FAIL. **Step 3:** implement. **Step 4:** PASS.
- [x] **Step 5:** Commit `feat(machines): add, test and save machines`.

### Task 11: Home list

**Files:**
- Create: `app/lib/data/services/cache_store.dart`, `app/lib/data/repositories/agents_repository.dart`, `app/lib/ui/theme/tokens.dart`, `app/lib/ui/shell/{tabs.dart,toast.dart,hold_button.dart}`, `app/lib/ui/home/{home_view_model.dart,home_screen.dart,agent_card.dart,ask_card.dart}`, `app/lib/ui/settings/settings_screen.dart`; modify `app/lib/app.dart`
- Test: `app/test/agents_repository_test.dart`, `app/test/home_view_model_test.dart`, `app/test/home_screen_test.dart`, `app/test/hold_button_test.dart`

**Interfaces:**
- Consumes: `MachinesRepository`, `PocketdClient`.
- Produces:
  - `AgentsRepository.agents -> Stream<List<MachineAgent>>`, `MachineAgent {machineId, machineName, agent, stale, offlineReason?}`: merges each machine's subscription; emits the cached list (json in the app support dir via `CacheStore`) first with `stale: true` until that machine's snapshot arrives; a failed link keeps its agents with `stale` and `offlineReason`; subscriptions stop on `AppLifecycleState.paused` and resume on `resumed`.
  - `HomeViewModel extends ChangeNotifier`: `SortMode {needsYou, projects, machines}` (persisted); `List<HomeSection> sections`, `HomeSection {title, count, items}`. needsYou → "Needs you" (oldest first), "Working", "Idle" (idle, done, error, then unknown last; newest first); empty sections omitted. projects → one section per basename of `project_root ?? cwd`, sections with a needs-you agent first, then by name. machines → per machine name. `Future<void> answer(MachineAgent a, String choiceId)`: `PromptChanged` → toast "Already answered at the desk"; `NoPrompt` → "That prompt is gone".
  - `tokens.dart` (placeholder, not Claude's): `background #121417, surface #1B1E23, raised #242830, text #ECEEF1, muted #9097A3, accent #6FA8FF, attention #F2B544, ok #6CC08B, danger #EF6B6B`; radii card 18, pill 999, chip 12; spacing 4/8/12/16/24.
  - UI per the approved mockup A: title "Agents", segmented control Needs you | Projects | Machines, section labels with counts; `AgentCard` (kind badge, title, `project · machine · time in phase`, activity line; dimmed with reason when stale/offline; tap → chat); `AskCard` inside needs-you cards (subject, command in mono, choices; `primary` of a `risk: high` ask is a `HoldButton`; all choices disabled while an answer is in flight); FAB "+" disabled with "Starting agents comes next"; bottom tabs Agents · Machines · Settings (Settings: version, licences).
  - `HoldButton`: fill starts on pointer-down, fires once at 600 ms, cancels on pointer-up or leave.

- [x] **Step 1: Failing tests:** `emits_cached_list_as_stale_then_live`; `offline_machine_keeps_agents_with_reason`; `stops_subscriptions_when_paused`; `needs_you_groups_and_orders`; `unknown_sorts_last_in_idle`; `projects_mode_groups_by_project_root_then_cwd`; `sort_mode_persists`; `answer_prompt_changed_shows_toast_and_clears_card`; `fires_only_after_600ms_hold` and `release_early_does_not_fire` (`fake_async`); `renders_needs_you_card_with_command`; `long_titles_ellipsize_without_overflow` (120-char titles, 3 machines, 40 agents, no overflow).
- [x] **Step 2:** FAIL. **Step 3:** implement. **Step 4:** PASS.
- [x] **Step 5:** Render the home screen with that worst-case data to a PNG once locally (`matchesGoldenFile` with `--update-goldens`), look at it, fix what is wrong, then delete the golden (no pinned pixels in CI).
- [x] **Step 6:** Commit `feat(board): show every agent in one sortable home list`.

### Task 12: Chat screen

**Files:**
- Create: `app/lib/data/repositories/chat_repository.dart`, `app/lib/ui/chat/{chat_state.dart,chat_view_model.dart,chat_screen.dart}`, `app/lib/ui/chat/widgets/{message_view.dart,tool_row.dart,diff_view.dart,plan_view.dart,subagent_row.dart,composer.dart,screen_view.dart}`; modify `app/pubspec.yaml` (`markdown_widget`)
- Test: `app/test/chat_state_test.dart`, `app/test/chat_view_model_test.dart`, `app/test/chat_screen_test.dart`

**Interfaces:**
- Consumes: `PocketdClient` chat methods, `AskCard`, `toast`, `CacheStore`.
- Produces:
  - `ChatState` (immutable): ordered events, replace by `type`+`id`; `cursor`, `hasOlder`, `stale`. `ChatState apply(List<ChatEvent> events, Cursor cursor)` ignores a delta whose cursor is at or before the current one (same file, offset ≤); `ChatState prepend(List<ChatEvent> older, bool hasOlder)`.
  - `ChatRepository.open(String machineId, String terminal) -> Stream<ChatState>`: cached state first (stale), then `subscribeChat` with the cached cursor; link loss → stale; reconnect → re-subscribe from the cursor; caches the last 300 events per agent; unsubscribes when the stream is cancelled.
  - `ChatViewModel`: `send(text)` keeps the draft until success, restores it on failure with toast "Not sent: <reason>"; `stop()`; `answer(choiceId)` as in Task 11; `loadOlder()` at the top.
  - Screen: header (back, title, `kind · project · machine`, ⋮ → Terminal opens `ScreenView`); reversed `ListView.builder`; user bubbles; agent text via `markdown_widget`; thinking collapsed to "Thought"; tool rows on one line (icon, verb, title, `+a −r` for edits) expanding to `DiffView` or mono `output_tail` with "Showing the last 4 KB" when `truncated`; plan checklist; subagent rows "Subagent: <title>"; the current `Ask` pinned above the composer; composer pill with send (disabled while empty) and Stop while working; banner "Last seen <time> · reconnecting" while stale; `has_chat: false` → `ScreenView` (mono `screen.read`, refreshed every 2 s only while visible) with "No chat view for this agent yet".

- [x] **Step 1: Failing tests:** `replaces_event_with_same_type_and_id`; `reducer_ignores_events_at_or_before_cursor`; `prepend_keeps_order_without_duplicates`; `failed_send_restores_draft_and_toasts`; `reconnect_resubscribes_from_cursor`; `cached_state_shown_stale_first`; `renders_markdown_tool_rows_and_pinned_ask` (events from `fixtures/claude/bash-permission` mapped by pocketd and saved as a wire fixture); `truncated_output_says_so`; `no_chat_agent_shows_screen_view_note`; `long_unbroken_line_does_not_overflow`.
- [x] **Step 2:** FAIL. **Step 3:** implement. **Step 4:** PASS.
- [ ] **Step 5:** On the owner's phone (`flutter run --profile`), open a Claude chat while the agent streams for 60 s and note the worst frame time from DevTools in the commit body; if no phone was available, write "frame timing unverified on a phone". *(Phone check, open: docs/TODO.md §1.)*
- [x] **Step 6:** Commit `feat(chat): show claude and codex agents as native chats`.

### Task 13: Automatic releases

**Files:**
- Create: `release-please-config.json`, `.release-please-manifest.json`, `.github/workflows/release-please.yml`, `.github/workflows/release.yml`, `tool/check-version.sh`, `app/lib/data/app_info.dart`
- Modify: `app/android/app/build.gradle.kts`, `.github/workflows/ci.yml`
- Test: `app/test/app_info_test.dart`; `tool/check-version.sh` in CI

**Interfaces:**
- Produces:
  - release-please `release-type: simple`, manifest `{".": "0.1.0"}`, `extra-files`: `app/pubspec.yaml` (yaml, `$.version`), `pocketd/Cargo.toml` (toml, `$.workspace.package.version`), `app/lib/data/app_info.dart` (`const appVersion = '0.1.0'; // x-release-please-version`). Changelog shows `feat`, `fix`, `perf`; hides the rest.
  - `tool/check-version.sh`: fails unless the pubspec version (without `+build`), `appVersion` and the Cargo workspace version are equal, and, when `GITHUB_REF_NAME` starts with `v`, equal to it without the `v`.
  - `build.gradle.kts`: `versionCode = major*1_000_000 + minor*1_000 + patch` from `flutter.versionName`; release signing from env `ANDROID_KEYSTORE_B64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`; without them a release build fails instead of using debug keys; `ndk.abiFilters` `arm64-v8a`, `armeabi-v7a`.
  - `release-please.yml` on push to `main`: `googleapis/release-please-action@v4` with secret `RELEASE_PLEASE_TOKEN` (so its tag triggers workflows).
  - `release.yml` on tag `v*`: job `draft` creates a draft release with the CHANGELOG section as notes; job `check` runs `tool/check.sh` and `tool/check-version.sh`; job `build` (needs both) runs `tool/build-pocketd.sh`, `flutter build apk --release`, renames to `pocket-herdr-<v>.apk`, writes `SHA256SUMS` over the APK and both pocketd binaries, uploads all to the draft; job `publish` (needs build) un-drafts it.

- [x] **Step 1:** Failing `app_info_test.dart::app_version_matches_pubspec`. → FAIL.
- [x] **Step 2:** Implement. `flutter test` → PASS; `tool/check-version.sh` → 0; set pubspec to `0.1.1`, re-run → non-zero; revert.
- [x] **Step 3:** Generate the keystore outside the repo (`keytool -genkeypair -v -keystore ~/pocket-herdr-release.jks -alias pocket-herdr -keyalg RSA -keysize 4096 -validity 10000`); tell the owner to back it up (losing it means no updates for installed apps). After the owner confirms, `gh secret set` the four `ANDROID_*` secrets and `RELEASE_PLEASE_TOKEN` (a fine-grained PAT the owner creates with contents + pull-requests write on this repo).
- [x] **Step 4:** Commit `ci: release automatically from conventional commits`; push; confirm release-please opens the `0.1.0` release PR. Merging it is the owner's call; after the merge, `gh run watch` the release and confirm the APK, both pocketd binaries and `SHA256SUMS` are attached.

---

## Deviation from the spec to confirm with the owner

- Spec §7.9 says CI tests that need a real `hc` run against a herdr-core started in the job. No public herdr-core download URL was found (it updates itself with `hc update`), so CI tests pocketd against a fake hc socket fed by recorded `fixtures/hc/`, and the real-hc tests run locally with `POCKET_LIVE_HC=1`. If a public herdr-core release URL exists, add a CI job that downloads it and runs the live tests.
