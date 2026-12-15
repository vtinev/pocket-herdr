# Release 2: names shared between plans

Decided plan: `../2026-12-14-backends.md`. Release 2 builds on release 1 (run ids, the run
guard `check_run`, links carrying `run_id`). Every plan in this folder uses these names exactly.
Paths: R = `pocketd/crates/pocketd/src`, A = `pocketd/crates/agents/src`, D = `app/lib/data`,
U = `app/lib/ui`.

## How tmux fits (the one design choice every plan follows)

A tmux pane becomes an `hc::types::Terminal` record with the address `tmux-<n>` (pane id `%n`).
Everything that already works on terminal records (`agent_from_terminal`, `run_id`, the agent
table, `check_run`, the prompt parsers, the chat log binding) then works on panes unchanged.
herdr-core addresses are `t` plus base-36 digits, so they never start with `tmux-`.
Every place in `R/serve.rs` that reads or types into a terminal goes through five `term_*`
methods on `Session` that choose herdr-core or tmux by the address.

## Measured on this machine (tmux 3.5a, 2026-12-15)

| Fact | Consequence |
|---|---|
| `list-panes -F` prints a control character in a field as the four text characters `\037`; a tab in a path stays a raw tab; a path may itself contain the text `\037` | No separator inside one line is safe. The list query asks only numeric fields; the working folder comes from `/proc/<pid>/cwd`; the title has its own query with the pane id first |
| A title set by OSC 2 or `select-pane -T` never carries a newline or tab into list output | One title per line, after `%<n> `; a line that does not start with a known pane id is ignored |
| `new-window ... -- 'touch x;touch y'` (one item) ran both commands through a shell | A one-item argv is started as `env <program>` |
| `send-keys -t %n -H <hex bytes>` delivered `ESC[200~-n é漢 'q';$(x)\n2ESC[201~ ^U DEL ^C CR` byte for byte into a raw-mode reader | Typing bytes into a pane is `send-keys -H`, never key names or `-l` |
| `tmux -L none list-sessions` with no server: exit 1, stderr `error connecting to <path> (No such file or directory)`, and no server is started | `list-sessions` is safe for detection; "no server" is not an error to the phone |
| `capture-pane -t %99` for a missing pane: exit 1, stderr `can't find pane: %99`; same for `kill-pane` | Missing pane → `NO_SUCH_TERMINAL` |
| A pane's shell has `tpgid` (field 8 of `/proc/<pid>/stat`) equal to the pid of the job in front (`sleep` here) | `Proc::foreground(pane_pid)` gives the agent's pid |
| `hc interrupt` on a plain program pressed `ctrl+c` (byte `03`) | tmux interrupt: Esc for agent kinds, `03` for `shell` and `other` |
| `#{pid}` and `#{start_time}` are the server's pid and its start (epoch seconds); both change when the server restarts | They are the server identity, checked before every pane operation |

## pocketd

| What | Exact form |
|---|---|
| Backend choice | `R/backend.rs`: `#[derive(Clone, Copy, Debug, PartialEq, Eq, clap::ValueEnum)] pub enum Backend { Hc, Tmux, Both }` with `pub fn hc(self) -> bool`, `pub fn tmux(self) -> bool`, `pub fn as_str(self) -> &'static str` (`"hc"`, `"tmux"`, `"both"`) |
| CLI | `pocketd serve [--session S] [--backend hc\|tmux\|both]`, default `hc`; `pocketd backends [--session S]` |
| `serve::run` | `pub async fn run(session: &str, backend: Backend) -> i32` |
| `pocketd backends` output | one line, exit 0: `{"hc":{"installed":bool,"running":bool},"tmux":{"installed":bool,"server":bool,"version":"3.5a"\|null}}` |
| tmux module | `R/tmux.rs` |
| Address | `pub fn pane_of(address: &str) -> Option<u32>` (`tmux-` then 1–9 ASCII digits, no leading zero except `tmux-0`); `pub fn address_of(pane_id: &str) -> Option<String>` (`%7` → `tmux-7`) |
| Formats | `pub const LIST_FORMAT: &str = "#{pane_id} #{pane_pid} #{pane_dead} #{pid} #{start_time}";` `pub const TITLE_FORMAT: &str = "#{pane_id} #{pane_title}";` |
| Rows | `#[derive(Clone, Copy, Debug, PartialEq, Eq)] pub struct Server { pub pid: i32, pub start: u64 }` with `pub fn label(&self) -> String` (`"<pid>-<start>"`); `#[derive(Clone, Copy, Debug, PartialEq, Eq)] pub struct PaneRow { pub pane: u32, pub pane_pid: i32, pub dead: bool, pub server: Server }`; `pub fn parse_rows(text: &str) -> Vec<PaneRow>`; `pub fn parse_titles(text: &str, panes: &[u32]) -> HashMap<u32, String>` |
| Runner | `pub struct Tmux { program: std::ffi::OsString, timeout: Duration }`, `Tmux::from_env()` (`POCKET_TMUX` names the binary, default `tmux`; `POCKET_TMUX_TIMEOUT_MS` the timeout, for tests); `pub async fn run(&self, args: &[&str]) -> Result<String, TmuxError>`; bounds `TMUX_TIMEOUT` 3 s, `MAX_OUTPUT` 4 MiB of stdout (more → `Failed("tmux printed more than 4194304 bytes")`, process killed), stderr's first line cut to 200 chars (empty → `Failed("tmux failed (<exit status>)")`); `kill_on_drop(true)`, stdin null. Built in plan 04 |
| Errors | `#[derive(Debug, Clone, PartialEq)] pub enum TmuxError { Missing, NoServer, NoPane, Failed(String), Timeout }` (`Missing`: the binary is not there; `NoServer`: stderr starts with `no server running on` or `error connecting to`; `NoPane`: stderr starts with `can't find pane`) |
| Operations | `list(&self, proc: &Proc) -> Result<Vec<Terminal>, TmuxError>` (`NoServer` → `Ok(vec![])`); `capture(&self, pane: u32, lines: u64, escapes: bool) -> Result<String, TmuxError>`; `identity(&self, pane: u32) -> Result<(Server, i32), TmuxError>`; `check(&self, id: &PaneId) -> Result<(), TmuxError>` (`NoPane` when another server or process holds that pane id); `read(&self, id: &PaneId, lines: u64, escapes: bool) -> Result<String, TmuxError>` (capture, then check); `shape(&self, id: &PaneId) -> Result<Shape, TmuxError>`; `type_bytes(&self, pane: u32, bytes: &[u8]) -> Result<(), (TmuxError, bool)>` (`send-keys -t %n -H`, 1024 bytes per call; `bool`: some bytes may have landed); `kill(&self, pane: u32) -> Result<(), TmuxError>` (`kill-pane -t %n` only); `launch(&self, cwd: &Path, argv: &[String]) -> Result<String, TmuxError>` (returns the address). Free functions: `key_bytes(key: &str) -> Option<Vec<u8>>` (herdr-core's key names) |
| Pane → record | `pub fn terminal(row: &PaneRow, title: Option<&str>, proc: &Proc) -> Terminal`: `address` `tmux-<n>`, `argv` and `cwd` and `created_ms` of `pane_pid` from `/proc`, `title`, `labels` `{"pocket-backend": "tmux", "tmux-server": "<pid>-<start>", "tmux-pane-pid": "<pane_pid>"}`, `state` `"live"` (`"finished"` when dead), `status` `None`, `foreground` from `Proc::foreground(pane_pid)` with its `comm`, `cmdline`, `cwd` |
| Stop key | `pub fn stop_key(kind: AgentKind) -> &'static [u8]`: `b"\x03"` for `Shell` and `Other`, `b"\x1b"` for every other kind |
| Proc | `A/proc.rs`: `pub fn foreground(&self, pid: i32) -> Option<i32>` (field 8 `tpgid`, `None` when ≤ 0); `pub fn cmdline(&self, pid: i32) -> Vec<String>` (`/proc/<pid>/cmdline` split on NUL, trailing empty item dropped, lossy UTF-8) |
| Grants | `R/tmux.rs`: `pub const GRANTS: &[&str]`; plan 11 sets `["screen", "history"]`, plans 19–21 add `keys`, `send`, `answer`, `interrupt`, `end`. `model` is never granted in this release |
| Capabilities on agents | `pub fn mark(agent: &mut Agent)` in `R/tmux.rs`: `backend = Some("tmux")`, `capabilities = Some(GRANTS)`, a reason for every name of `CAPABILITIES` not granted except `launch`: `model` → `"Model control isn't available for tmux yet"`, others → `"Not available for tmux yet"` |
| Session facade | in `R/serve.rs` on `Session`: `term_read(&self, t: &str, lines: u64) -> Result<String, RpcError>`; `term_type(&self, t: &str, bytes: &[u8]) -> Result<(), (RpcError, bool)>` (`bool`: the bytes may have landed); `term_keys(&self, t: &str, keys: &[String]) -> Result<(), RpcError>`; `term_interrupt(&self, t: &str) -> Result<(), RpcError>`; `term_kill(&self, t: &str) -> Result<(), RpcError>`. A `tmux-` address goes to tmux, anything else to herdr-core exactly as before |
| Hello gate | `Session.ready: bool`, set by a successful `hello`; `fn ready(&self) -> Result<(), RpcError>` replaces `connected(&self.hc)?` as the gate |
| Hello result | adds `"backend": "hc"\|"tmux"\|"both"`, `"launch": "hc"\|"tmux"\|null` (where `agent.start` goes: `"tmux"` when the backend is `tmux` (plan 22), else `"hc"` while herdr-core is connected, else `null`), `"down": [..]` (always present; `["hc"]` when herdr-core failed at hello in `both`); `hc_version` is `null` without herdr-core |
| Tmux poll | while the list or a chat is watched and the backend includes tmux: every `TMUX_POLL` (2 s; `POCKET_TMUX_POLL_MS` in tests) |
| Blocked panes | tmux has no status hook: a pane whose agent kind has a prompt parser is read each poll; when `parse_prompt` finds a prompt, its record gets `status: {"state": "blocked", "app": <app name>}` and `status_ms` = when that prompt (same ask id) was first seen |
| Error codes (`R/wire_io.rs`) | `UNSUPPORTED: i64 = -32045` (data `{"capability": "<name>"}`, message = the reason; added by plan 07a, built by `fn unsupported(capability: &str) -> RpcError` in `R/serve.rs`), `TMUX_ERROR: i64 = -32051` (added by plan 12) (data `{"kind": "missing"\|"no_server"\|"failed"\|"timeout"}`) |
| Launch | `agent.start` goes to tmux only when the backend is `tmux`: `new-window -d -P -F '#{pane_id}' -t =pocket: -c <cwd> [-- [env] <argv>]` (`env` only before a one-item argv; no `--` for an empty argv, the shell). No server or `can't find session` → `new-session -d -s pocket -P -F '#{pane_id}' -c <cwd> [-- ...]` (the command is the session's first window: no stray shell window); `duplicate session` → the `new-window` once more |

## Wire (Rust `A/wire.rs`, Dart `D/wire/agent.dart`)

| Field | Rust | Dart |
|---|---|---|
| `backend` | `#[serde(default, skip_serializing_if = "Option::is_none")] pub backend: Option<String>` | `final String backend;` (`'hc'` when absent) |
| `capabilities` | `#[serde(default, skip_serializing_if = "Option::is_none")] pub capabilities: Option<Vec<String>>` | `final Set<String>? capabilities;` (`null` = all, as on herdr-core) |
| `unavailable_reasons` | `#[serde(default, skip_serializing_if = "BTreeMap::is_empty")] pub unavailable_reasons: BTreeMap<String, String>` | `final Map<String, String> unavailableReasons;` |
| Names | `pub const CAPABILITIES: [&str; 9] = ["screen", "history", "keys", "send", "answer", "launch", "interrupt", "end", "model"];` | `bool can(String capability)`: `capabilities == null \|\| capabilities!.contains(capability)`, and an unknown name grants nothing; `String? whyNot(String capability)` |

herdr-core agents leave all three out, so their JSON is byte-for-byte what release 1 sent.

## App

| What | Exact form |
|---|---|
| Profile | `D/models/machine_profile.dart`: `enum MachineBackend { hc, tmux, both }` with `String get flag` (`'hc'`, `'tmux'`, `'both'`); field `final MachineBackend backend;` JSON key `backend`, absent → `hc`; profile `v` stays 1 |
| Serve command | `Installer.serveCommand(String version, {String session = 'default', MachineBackend backend = MachineBackend.hc})`: appends ` --backend tmux` or ` --backend both`, nothing for `hc` |
| Detection | `Installer.backendsCommand(String version, {String session = 'default'})` → `exec "<dir>/pocketd-<v>" backends[ --session <s>]`; `D/services/backends_found.dart`: `class BackendsFound { final bool hcInstalled, hcRunning, tmuxInstalled, tmuxServer; final String? tmuxVersion; MachineBackend? get proposal; }` with `BackendsFound.parse(String output)` (reads the last line; a field not exactly `true` is false; never throws), `static const none`, `==` |
| Proposal | herdr-core alone (installed) → `hc`; tmux alone (installed) → `tmux`; both installed → `both`; neither → `null` |
| Link | `LinkSession.establish(..., MachineBackend backend = MachineBackend.hc, void Function(BackendsFound found)? onFound)` runs the detection after the install step (a non-zero exit or unreadable output is `BackendsFound.none`), calls `onFound` (also when it then fails), and `LinkSession.found` holds it. `hc` without herdr-core → `hcMissing`; `tmux` without tmux → new `LinkFailure.tmuxMissing` (Install step, needs attention); `both` fails (`hcMissing`) only when neither is installed |
| Test progress | `TestProgress.found` (`BackendsFound?`), on the Test's last line (success or failure) once detection ran. It crosses the isolate as `Link.found` (`BackendsFound? get found;`, worker message `['found', BackendsFound]`) |
| Profile parse | `MachineBackend.parse(Object?)`: `null`/`'hc'` → `hc`, `'tmux'`, `'both'`; anything else throws `FormatException` (the store reports the profile unreadable and keeps it; never switched silently) |
| Agent extras (Dart) | `static const Agent.capabilityNames` (the 9 names); `whyNot` falls back to `'Not available for this agent'` when pocketd sent no reason; `toJson` writes `backend` only when it is not `'hc'` |
| Hello on the app side | `Link.hello` (`Map<String, Object?>?`, worker message `['hello', session.hello]` before `ready`); `D/wire/launch.dart`: `enum LaunchVia { hc, tmux, none }` with `LaunchVia.fromHello(hello)` (no hello or no `launch` key → `hc`, `"hc"` → `hc`, `"tmux"` → `tmux`, `null` or other → `none`); `PocketdClient.launchVia`; `LaunchBackend.via(String machineId)` |
| Gates (UI) | `ChatViewModel` gates `canSend` (`send`), `canStop` (`interrupt`), `loadOlder` (`history`); `agentNotice` shows `whyNot('send')`; `TerminalPane({String? sendOff, String? keysOff})`; menu rows `Key('menu-end')`, `Key('menu-model')`; header `Key('open-screen')` (`screen`); New agent: `startOff` / `Key('start-off')` when `LaunchVia.none`, no templates for `tmux` |

## Settled while writing section A (pocketd, plans 01–07c)

Proven in a worktree, branch `r2-plans-pocketd`; section B/C plans start from its last commit.

- `R/backend.rs` also holds `pub fn hc_socket(session: &str) -> Result<PathBuf, hc::HcError>`
  (`POCKET_HC_SOCKET`, else `hc::socket_path`; `serve::run` uses it) and
  `pub async fn detect(session: &str) -> Value` (`pocketd backends`). `hc.installed`: an
  executable `hc` in an absolute `PATH` folder, `~/.local/bin/hc` or `~/.cargo/bin/hc` (the app's
  own check). `hc.running`: the socket accepts a connection (closed at once, no request).
  `tmux -V` → `Missing`: not installed; any other error (hang): installed, `version: null`,
  `server: false`, `list-sessions` not asked.
- Gate: `dispatch` answers `hello` and `preview.ports` (needs neither) first, then
  `self.ready()?`. Each arm that calls herdr-core takes `let hc = connected(&self.hc)?;` itself.
  Behind the gate `connected` failing means no herdr-core on this link: `HC_NOT_RUNNING`,
  message `herdr-core is not connected`. `ready` is set right after herdr-core connects (or is
  skipped / tolerated as down), before herdr-core's own `hello` call. Hello's herdr-core part is
  `async fn connect_hc(&mut self) -> Result<(), RpcError>`.
- Not done in A, left for B: in `both`, herdr-core closing its connection still ends pocketd
  (`Input::HcClosed`); `refresh` and `read_asks` return early without herdr-core; nothing
  calls tmux from `serve` yet.
- Facade routing is `t.starts_with("tmux-")` (a malformed `tmux-07` goes to tmux too and is
  refused there), not `pane_of`. Until filled in, the tmux branch answers `unsupported(..)` with
  `screen` (`term_read`), `send` (`term_type`), `keys`, `interrupt`, `end`.
- Still herdr-core only after 07c, on purpose: `guard` and `check_run` read herdr-core's
  `terminal.list`; the live read in `poll_live` runs on its own connection in a spawned task
  (plan 12 adds tmux's); `screen.rs`; `agents.kinds`, `agent.start`, `agent.put`.
- `hc: &Hc` was dropped from `read_text`, `read_until`, `open_model_picker`,
  `set_opencode_model`; `send_keys` is gone (callers use `term_keys`).
- Dead code: `R/tmux.rs` starts with `#![allow(dead_code)]` under a comment; plan 22 removes it
  (after plan 21 only `address_of` was still unused). `R/backend.rs`'s was removed by plan 06.
- Tests: `pocketd/crates/pocketd/tests/tmux.rs` has `fake_bin`, `fake_tmux(dir, list_sessions)`,
  `tmux_calls`, `serve_with(dir, socket, backend)`, `assert_unsupported`, `real_tmux()` and
  `PrivateTmux` (own `TMUX_TMPDIR`, `-f /dev/null`, `kill-server` on drop).
  `tests/common/mod.rs` has `Phone::start_serve(home, socket, args, env)`. A test that writes an
  executable and runs it at once can hit "Text file busy" (errno 26) when another test thread
  forks; `fake_bin` runs each new script once with `FAKE_PROBE=1` until that error is gone.
  `Phone` does not clear `PATH`: every serve test with tmux in its backend MUST set
  `POCKET_TMUX` to a fake (or use a private `TMUX_TMPDIR`), or it would read the person's own
  tmux server.

## Settled while writing sections B and C (pocketd, plans 10–24)

Proven in the same worktree, one commit per plan; every real test also ran there (tmux 3.5a).

- Measured: a pane's default title is the host name (`#{host}`), so a title equal to it is no
  title. `display-message -p -t %9 ...` for a missing pane exits 0 with the pane's fields empty,
  so `IDENTITY_FORMAT` carries `#{pane_id}` to prove tmux found it. `new-window -t =x:` with no
  session `x`: `can't find session: x`; `new-session -s pocket` twice: `duplicate session:
  pocket`. A test process inherits `TMUX` when run inside tmux, and `TMUX` names the person's
  server whatever `TMUX_TMPDIR` says: every private wrapper runs `unset TMUX` first.
- Plan 10's real tests live in `R/tmux.rs`'s unit tests (`Private`: wrapper script, own
  `TMUX_TMPDIR`, `-f /dev/null`, `kill-server` on drop); serve-level real tests in
  `tests/tmux.rs` (`PrivateTmux::start(dir)`, `serve_real(dir, private, backend, poll_ms)` with
  `POCKET_PROC_ROOT=/proc`).
- Added to `R/tmux.rs`: `IDENTITY_FORMAT`, `parse_identity`, `PaneId { pane, server, pane_pid }`
  with `PaneId::of(&Terminal)` (from the record's labels), `SHAPE_FORMAT`, `Shape { cols, rows,
  x, y }`, `parse_shape`, `TYPE_CHUNK` (1024), `#[derive(Clone)] Tmux`.
- A source that fails keeps its last records with label `pocket-stale` (`state::STALE`):
  capabilities `[]`, a reason on each. In `both`, herdr-core closing no longer ends pocketd: its
  records stay with "herdr-core stopped: reconnect to see its agents". A tmux agent's phase is
  `needs_you` from its screen, `idle` for a shell, else `unknown` (live reads every poll).
- Screen stream for a pane: `capture-pane -e` polled every 250 ms (`POCKET_TMUX_SCREEN_MS`),
  sent as full redraws; stops with its viewer.
- Plan 19 is split: 19a (`key_bytes`, `type_bytes`) and 19b (serve). 19b adds
  `live_terminal(t)` (the record from its own backend, now) used by `check_run` and `guard`, and
  drops `hc: &Hc` from `guard`, `model_ready`, `send_line`, `submit`. Typing checks the pane's
  identity first, then types (a read checks after). `agent.models`/`agent.set_model` on a pane:
  `unsupported("model")`. `agent.keys` on a pane has no slower fallback: its error is the answer.
- Plan 20 needs no `serve.rs` change: `ask.answer` already runs on the facade.
- Plan 22: `agents.kinds` without herdr-core has `templates: []`; a template in tmux →
  `INVALID_PARAMS` "templates need herdr-core"; `known_argv(kind)` is shared with herdr-core's
  start; the tmux list is refreshed before `agent.start` answers. `agent.put` on a pane is not
  implemented: `UNSUPPORTED`, message "Attaching files isn't available for tmux yet", no `data`.
- Tests name what a pane may do once, `GRANTED` in `tests/tmux.rs`; `assert_unsupported` is
  gone (plan 21).

## Rules every plan repeats

- Tests never use the clock or fixed sleeps; inject clocks, poll for conditions, await events.
- Nothing reaches a shell as a string: argv only. `tmux` is always run by argv through `Tmux::run`.
- Real tmux tests run only with `POCKET_TEST_TMUX=1` and fail when it is set and tmux is missing.
  Each real test starts its own server with `TMUX_TMPDIR` set to a fresh temporary folder and
  `-f /dev/null`, and stops only that server (`kill-server` on that socket). Never touch the
  default socket of the person running the tests.
- Flutter is not on PATH: every `sh` block calling `flutter` starts with
  `export PATH="$HOME/development/flutter/bin:$PATH"`.
- Do not commit. Do not touch files outside the plan's scope line.
