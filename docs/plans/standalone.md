# 5. Ovchar: sessions PocketDevDesk keeps itself

Owner, 2026-12-18: the standalone backend is named **Ovchar** (Bulgarian: shepherd). The
word on the wire, the flag and in code is `ovchar` (`serve --backend ovchar`, addresses
`ov-<id>`); the process it runs on stays `pocketd supervisor`. Older entries below say
standalone.

Build on release 2 backend contracts. R = pocketd/crates/pocketd/src, D = app/lib/data, U = app/lib/ui. Linux and WSL first. Explicitly document that SSH disconnect, host logout and machine reboot have different persistence guarantees.

## 1. Prove process lifetime first

- [x] Create pocketd/crates/pocketd/tests/standalone.rs with private runtime directory and labelled child processes. Start a supervisor, launch one scratch PTY, disconnect the client, reconnect from a second client and assert session identity and output remain. Await readiness and child events. Keep process handles, clean up only owned children. Simulate unavailable runtime dir, duplicate startup, malformed frames and supervisor crash.
- [x] Add a supervisor subcommand in R/main.rs and R/supervisor.rs. Keep SSH serve short-lived. Use a user-private runtime directory, ownership checks, a single-instance lock and a local Unix socket with same-UID peer verification. Version the protocol. Cap frames and queues. Reject wrong versions without disturbing live sessions. No TCP listener.
- [x] Add R/backend/standalone.rs implementing list, read, launch and write via local RPC. Scope IDs to supervisor generation and child token. Ignore external sessions. Keep initial capability set empty until each operation passes tests. Use an explicit startup action and report missing supervisor without impairing other backends.
- [x] Verify on Linux and WSL after the last SSH connection closes. If logout reaps the process, offer an explicit user-service setup where supported and document limitations elsewhere. Do not silently change login settings or promise reboot recovery.

### Step 1 results, 2026-12-16

What exists: `pocketd supervisor [--runtime-dir DIR] [--detach]` (R/supervisor.rs) and
pocketd/crates/pocketd/tests/standalone.rs (6 tests). No new dependency: `libc`, already in
Cargo.lock as a dev-dependency, became a normal one for the PTY (`posix_openpt`, `grantpt`,
`unlockpt`, `ptsname_r`, `TIOCSCTTY`, `TIOCSWINSZ`), `flock`, `SO_PEERCRED` and `waitid`.
Both musl targets build with `cargo zigbuild` (x86_64, aarch64).

- Runtime directory: `--runtime-dir`, else `$XDG_RUNTIME_DIR/pocketdevdesk`, else
  `~/.local/state/pocketdevdesk`. Created 0700; an existing one that is a symlink, not ours,
  or open to group/others is refused (never chmodded). Holds `supervisor.lock` (flock,
  single instance, exit 3 on a second start), `supervisor.sock` (0600, same-UID peers only),
  `state.json` (generation and running sessions) and, with `--detach`, `supervisor.log`.
- Wire: 4-byte big-endian length + one JSON object, requests capped at 64 KiB (bigger:
  error, connection closed), `hello{version: 1}` first (wrong version: error with
  `supported`, closed), malformed JSON: error, connection kept. Ops: `launch{argv, cwd,
  label}` -> `{id, generation, pid}`, `list`, `read{id, since}` (64 KiB ring, raw bytes),
  `write{id, bytes}` (max 4096), `stop{id}` (SIGTERM to its own unreaped child, SIGKILL after
  5 s, reports `{code, signal}`). 16 clients, 32 sessions at most. No TCP.
- Children: argv directly (no shell), explicit absolute cwd, own session with the PTY as
  controlling terminal, fixed 80x24. Only the waiter reaps, under the lock, so `stop` can
  only signal a child that is still ours. Output is drained with or without viewers.
- Crash: a restart bumps the generation and lists every session the predecessor still ran as
  `lost`; `read`/`stop` on a lost id say so and signal nothing. A killed supervisor's
  children get SIGHUP from the PTY hangup; one that ignores it is left alone (the test
  removes it through a pidfd it took while the child was still owned).

Manual experiment on WSL2 (Debian, systemd 257, kernel 6.18), with the musl x86_64 build:
`ssh localhost` was not usable (no key for localhost, and adding one would change the
owner's SSH setup), so the fallback was used: an interactive `bash` on a fresh PTY in its
own session ran `pocketd supervisor --detach` and launched `sh -c 'echo ready; cat'`, then
`exit`ed and its PTY was closed (the hangup an SSH close causes). Afterwards the supervisor
(own session and process group, no tty, reparented to `systemd --user`) and the child (own
session on its own pts) were alive; a new connection listed the same `g1-1`, generation 1,
wrote to it and read `ready`/`alive` back. Both were then stopped and the directory removed.

Real sshd, 2026-12-16 (same machine, OpenSSH from Windows with the owner's existing key):
one SSH command ran `pocketd supervisor --detach` and launched a ticking `sh`, then
logged out; a second launched another and killed its own `sshd-session` with SIGKILL (a
dropped connection). Each time a new SSH connection listed both sessions running,
generation 1, nothing lost, and read the output written while nobody was connected. Both
were then stopped through the supervisor and the supervisor with SIGTERM.

Survives: closing the terminal/SSH session that started it (setsid, no controlling tty,
stdio on /dev/null and the log), a clean SSH logout, an SSH connection killed mid-way,
the launching client disconnecting.
Not tested: logout with `KillUserProcesses=yes` (logind would kill the scope; this
machine has the default `no` and `Linger=yes`); logout without lingering, where logind also
removes `$XDG_RUNTIME_DIR` and with it the socket and state, even if the process lives;
`wsl --shutdown` or the WSL VM idling out; reboot (nothing restarts it; no promise made).
On a host without lingering, the last box of section 1 should offer the explicit user
service, or `--runtime-dir` under `~/.local/state`.

Left for step 2 and box 3: terminal emulation and resizes, environment validation, a
supervisor shutdown that refuses while children run, `R/backend/standalone.rs` mapping
`serve` onto this protocol, launch request ids for retries, idle read timeouts for clients
that send half a frame, and a real-SSH/native-Linux run of the lifetime check.

### Box 3 results, 2026-12-18

Built as `docs/plans/standalone-backend.md` planned, with these differences:

- The mapping is `R/ovchar.rs` (named `R/standalone.rs` until the rename) and the client `R/supervisor/client.rs`; `backend.rs`
  only gains the choice. One connection per call: the socket is local.
- What a standalone agent cannot do is said on the agent too, with the existing
  `capabilities` and `unavailable_reasons`: an agent grants `history` and `end`, a shell
  `send` and `end`. `hello` also lists the refused methods in `unsupported`.
- Refusals use a new code, `-32052`, with a `kind` (`docs/wire.md`). The app shows its
  message as it comes until step 3 names the kinds.
- `hello` says `experimental: true` for this backend (owner, 2026-12-18), and `launch` is
  `null` while the supervisor is down.
- A lost or exited session that ran an agent leaves the list as any ended agent does; only
  a lost shell stays, ended. Step 3 must show a lost agent session (principle 7), not let it
  vanish: say so on the machine, or keep it listed with its reason.

Tests: `pocketd/crates/pocketd/tests/ovchar_serve.rs` (3) and unit tests in
`R/ovchar.rs` and `R/backend.rs`.

### Box 4 results, 2026-12-18

Real sshd on WSL2 (Debian, systemd 257, `Linger=yes`, `KillUserProcesses` at its shipped
`no`), OpenSSH from Windows with the owner's existing key, the debug build of main:

- Login 1: `serve --backend ovchar` with hello, `supervisor.start`, `agent.start` shell;
  logout. Login 2: `agent.send` a loop writing the time to a file every second; logout.
  Login 3, seconds later: `ov-g1-1` still listed (working), the file still ticking, the
  supervisor in its own session with no terminal. Then `agent.end` stopped it (the loop
  stopped) and the supervisor was stopped by the pid it reported, checked in `/proc`.
- Found and fixed: the runtime directory defaulted to `$XDG_RUNTIME_DIR`, which logind
  removes at the last logout of a user who does not linger. The supervisor would live on
  unreachable and the next start would be a second one, the first one's sessions out of
  reach for good. It is now `$XDG_STATE_HOME/pocketdevdesk`, else
  `~/.local/state/pocketdevdesk`.
- `pocketd backends` now says, read-only, whether a logout ends Ovchar's sessions:
  `ovchar.logout` is `keeps`, `ends` (logind's `KillUserProcesses=yes`, which kills the
  login session's processes whether or not the user lingers) or `unknown`, with
  `logout_reason`. Nothing changes login settings.
- Seen, left as it is: `serve` exits at the end of its input without writing replies still
  in flight. The phone never closes its input mid-request; it is true of every backend.

Not done, by design: no user service. On a host where a logout ends the sessions, only
the owner (or an admin) can change it: `KillUserProcesses=no`, or their user in
`KillExcludeUsers`, in logind's configuration. A user service would not help there without
lingering, and with it would only add a start at boot, which is not promised. Step 3 shows
`logout_reason` when it is `ends` or `unknown`, and README says the rest:

- What ends Ovchar's sessions: `KillUserProcesses=yes` at logout; `wsl --shutdown`, WSL
  shutting its VM down, or Windows restarting; a reboot (nothing restarts them); the
  supervisor being killed (its sessions then show as lost, never adopted).
- What does not: closing the app, losing the radio, an SSH logout or a dropped connection.
- Not tested: a host with `KillUserProcesses=yes` (changing it here would change the
  owner's login settings).

## 2. PTY implementation

- [x] In pocketd/crates/pocketd/Cargo.toml and pocketd/Cargo.lock add reviewed PTY and terminal emulation dependencies after testing both supported Linux build targets with tool/build-pocketd.sh. Implement R/pty.rs. Spawn argv directly with explicit cwd, minimal inherited descriptors and validated environment. Start with fixed dimensions announced to the phone. Keep a bounded rendered screen and scrollback, drain output without viewers, and never persist raw scrollback by default.
- [x] Test ANSI redraw, split UTF-8, output flood, slow readers, EOF, exit codes, two agents in one folder and literal shell metacharacters. Compare prompt rendering with captured agent fixtures. Do not expose quick answers until docs/answering.md invariants hold. Never treat a generic process exit as task success.
- [x] In R/start.rs and R/serve.rs map backend operations to validated run identities. Stop requires an explicit hold and a live match. Signal only the owned child with verified ownership, reap it and surface its outcome. Refuse normal supervisor shutdown while children are active. On crash report lost ownership and never adopt by PID alone. No automatic replay.
- [x] Limit idle work to required PTY drainage and child lifecycle events. Stop phone subscriptions when unwatched. Test repeated connection churn for leaked readers, children and descriptors.

### Step 2 results, 2026-12-19

- The PTY stays the supervisor's own libc code from step 1. Terminal emulation is `vt100`
  0.18 (pure Rust; brings `vte`, `unicode-width`, `itoa`, `arrayvec`, `memchr`). Both musl
  targets build with `cargo zigbuild` (x86_64 6.5 MB, aarch64 5.9 MB). No other crate was
  added: writing an emulator is not worth it, and none was already in the tree.
- Each session's output also goes into its own `vt100::Parser` (80x24, 1000 rows of history
  in memory, never written to disk). A new supervisor op, `screen {id}`, answers the plain
  text, each row with its colours, the size and the cursor.
- `serve` reads an `ov-` session as it reads a tmux pane: `screen.read`, `screen.subscribe`
  (polled on the same timer, a full redraw when it changed), `agent.keys`, `agent.interrupt`
  (Esc for an agent, Ctrl-C for a shell), the live status line, and the status from the
  screen (blocked, working), so prompt cards and `ask.answer` work. Every capability is
  granted, as for tmux; `hello.unsupported` and the `unsupported` refusal are gone.
- A real Claude Code 2.1.353 drew its trust screen correctly at 80x24 (`vt100` answers no
  terminal queries; Claude did not wait on one). It found a parser gap on every backend:
  this version's heading is `Trust this folder?`, not `Accessing workspace:`, so no trust
  card showed. Fixed, with the screen captured as `fixtures/claude/trust-folder-heading`.
  Then the card showed (`needs_you`, high risk, the folder) and "No, exit" through
  `ask.answer` ended Claude.
- Run identities, the hold on End and stop of only an owned, running child were already
  there (`check_run`, `own_session`). There is no supervisor shutdown method to refuse.
- Idle: the supervisor drains PTYs and reaps children only; `serve` asks it on a timer only
  while the list or a chat is watched. 50 clients connecting and going leave its descriptors
  and threads where they were.
- Not done: history rows in `screen` (the visible screen only; nothing reads more yet),
  resizing to the phone (fixed 80x24), terminal query replies.

## 3. Phone and distribution

- [x] Owner's request, 2026-12-18: Ovchar is experimental. Its choice in U/machines/machine_form.dart and its machines carry the same "Experimental" pill as the AI features (`AiExperimentalPill`), read from `hello.experimental`, until the owner says it is done.
- [x] Extend D/models/machine_profile.dart, D/services/installer.dart and U/machines/machine_form.dart with Ovchar as a backend choice. Keep existing hc and tmux selections intact. In U/new_agent/new_agent_view_model.dart and U/new_agent/new_agent_screen.dart show the selected owner, directory and agent argv before launch. Disable unsupported controls with reasons.
- [x] Owner's request, 2026-12-18: in U/new_agent/new_agent_screen.dart give each agent choice (`ChoiceChip`) its logo, the same `ProviderLogo` (U/shell/provider_logo.dart) the agents list shows; Terminal keeps its terminal icon. The selected tick must not hide the logo. Test in app/test/new_agent_test.dart that each choice shows its logo and still reads its name.
- [x] Owner's request, 2026-12-18: restyle U/machines/machines_screen.dart with one icon per agents source: herdr-core, tmux, both, and Ovchar, each its own (both shows the herdr-core and tmux icons together). Each machine's row leads with its source's icon and names the source under the address, in the app's rounded cards rather than bare `ListTile`s. The "Agents from" choice in U/machines/machine_form.dart (`_backendLabel`, the `SegmentedButton`) shows the same icons, from one shared widget so the two never drift. Icons are the app's own, never another product's marks. Test in app/test/machine_form_test.dart and a machines screen test that each source shows its icon and still reads its name.
- [x] Test in app/test/{installer,machine_form,new_agent,live_terminal}_test.dart. Cover absence of hc and tmux, stale owner after restart and duplicate launch after lost acknowledgment. Use a launch request ID and return the original result on retry within the same supervisor generation. Require reconciliation after generation changes.
- [x] Document startup, update, resource limits, SSH logout, host restart and uninstall in README.md and SECURITY.md. Upgrading the companion must leave an active supervisor running until its sessions finish. Show version incompatibility and explicit restart instructions.
### Step 3 results, 2026-12-19

- Ovchar is a fourth "Agents from" choice. The form's choice is now a card of four rows
  (icon, name, one line; Ovchar with the Experimental pill), since four segments do not fit
  a phone. The Machines list is rounded cards that lead with the same icon and name the
  source under the address. Icons are Material's: hub (herdr-core), quilt (tmux), both of
  them together (Both), cottage (Ovchar, a sheepfold). One `BackendIcon` and `BackendLook`
  serve both screens.
- The pill follows the machine's saved backend, not `hello.experimental`: the two say the
  same, and the list must show it before a connect.
- New agent: each agent chip has its `ProviderLogo` and no tick (selection is the fill).
  A line above Start says what runs, where, and as whom (hello's `user`). On an Ovchar
  machine whose supervisor is down, Start is off with the reason, and **Start Ovchar**
  calls `supervisor.start`. Templates are hidden for tmux and Ovchar.
- Launch request ids: the app sends `request_id`, kept across retries until a start
  succeeds or the folder or choice changes. The supervisor remembers the last 256 for its
  generation: the same id answers the first reply, one still starting is refused, a failed
  one may be tried again. A new generation knows none of them; the lost list is the
  reconciliation.
- Test's "Found" line says whether a logout ends Ovchar's sessions, with pocketd's reason,
  when Ovchar is chosen. A supervisor of another wire version is named with its pid and the
  steps to restart it; pocketd never stops it itself.
- The app shows pocketd's `-32052` sentences as they come; no per-kind text was needed.
- Phone run of all four backends, 2026-12-19: passed after five fixes found on the phone (see docs/phone-test.md, section M). Rollback was exercised by switching the test machine between all four sources.

- [x] Run (cd pocketd && cargo test -p pocketd --test standalone --test ovchar_serve), (cd app && flutter test test/installer_test.dart test/machine_form_test.dart test/new_agent_test.dart test/live_terminal_test.dart) and tool/check.sh. Exercise all three backends on a phone and record results in docs/phone-test.md. Rollback by switching backend after explicitly resolving owned sessions.
