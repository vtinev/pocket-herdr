# Release 5, step 1 box 3: `serve --backend standalone`

Done 2026-12-18 (`6e28d01`), then renamed: this backend is **Ovchar** (`--backend ovchar`,
addresses `ov-<id>`, `R/ovchar.rs`, `tests/ovchar_serve.rs`). Below is the plan as written.

Box 3 of `docs/plans/standalone.md`, written 2026-12-18 on main at f466057. R =
`pocketd/crates/pocketd/src`. The supervisor (`R/supervisor.rs`, wire version 1) exists;
this connects `serve` to it. Standalone is its **own** backend choice (owner, 2026-12-18):
`hc`, `tmux`, `both`, `standalone`. It is never mixed with the others, so no merging of
lists or dedup by pid is needed.

## What it serves in this step

Only what holds without terminal emulation (step 2):

- `agents.subscribe`: the supervisor's sessions as agents.
- `agent.start`: a known agent or the shell, launched through the supervisor.
- the native chat: it reads the agent's own logs by cwd, as it does for tmux.
- `agent.type`: text into the PTY (with `write`, 4096 bytes a call).
- `agent.end`: `stop` on the owned session, behind the phone's existing hold.

Not served yet, each refused with a reason the phone already shows: `screen.*`, `agent.keys`,
`agent.interrupt`, prompt cards (no rendered screen to parse; `docs/answering.md`), templates.
`hello` reports `backend: "standalone"`, `launch: "standalone"` and a new
`unsupported: [...]` with these method names; add both to `docs/wire.md`.

## Changes

1. `R/backend.rs`: add `Backend::Standalone` (`as_str` `"standalone"`; `hc()` and `tmux()`
   false; new `standalone()`). `detect` adds `"standalone": {"running": bool, "version"}` by
   connecting to the socket and sending `hello` only (it starts nothing).
2. `R/supervisor/client.rs` (move `supervisor.rs` to `supervisor/mod.rs`): an async client
   over `tokio::net::UnixStream` with the same framing: `connect(runtime_dir)`, `hello`,
   `list`, `launch{argv,cwd,label}`, `read{id,since}`, `write{id,bytes}`, `stop{id}`. Share
   the frame cap and the runtime-dir resolution with the server; no second copy of either.
   A missing socket is `SupervisorError::NotRunning`, a wrong version is `Version{supported}`.
3. `R/standalone.rs`: sessions to `hc::types::Terminal`. Address `sa-<id>` (the supervisor's
   `g<gen>-<n>`, which already carries the generation). `argv`, `cwd`, `created_ms`, `state`
   from `list`; `foreground.pid` = the child pid, so the existing agent detection and log
   reading work; `labels`: `pocket-label` = the label, `STARTED_LABEL`, `pocket-kind` =
   `shell` for the shell. A `lost` session is listed `finished` with `msg` "PocketDevDesk
   restarted on this machine: this session's state was lost" and no exit code (never
   treated as success).
4. `R/serve.rs`: a `standalone_terms` list refreshed like `refresh_tmux` (on a timer only
   while watched; failure keeps the last list, stale, "the supervisor isn't answering").
   `term_type`, `term_kill`, `live_terminal` branch on the `sa-` prefix, as `tmux-` does.
   `agent.start` with this backend calls `start_standalone` (like `start_in_tmux`: resolve
   and check the cwd, `known_argv`, the login shell from `$SHELL` for `shell`, then list
   before answering). `term_kill` re-reads `list` and stops only an id that is still running
   in the current generation.
5. Starting it: `serve --backend standalone` never starts the supervisor. A new
   `supervisor.start` method runs `pocketd supervisor --detach` (argv, same binary path as
   `serve`, from `std::env::current_exe`), then awaits `hello` on the socket (poll for the
   socket, no fixed sleep). The phone calls it only from an explicit button (step 3).
   Not running: `agents.subscribe` answers an empty list and `hello` has
   `down: ["standalone"]`, as it has `"hc"` when herdr-core is down.

## Tests

- `pocketd/crates/pocketd/tests/standalone_serve.rs`: a private runtime dir
  (`POCKET_SUPERVISOR_DIR`, read only in tests like `POCKET_HC_SOCKET`), a real
  supervisor, `serve --backend standalone` over stdio. Cover: down before start;
  `supervisor.start` then a launched `sh` scratch session listed with its cwd and
  `sa-` address; `agent.type` reaches it (read back through the supervisor); `agent.end`
  stops it and the list shows it finished; a supervisor crash lists it lost; an id from an
  earlier generation is refused for type and end; `screen.subscribe` is refused with the reason;
  `hc` and `tmux` backends are unchanged (their existing tests pass).
- Await events and poll for conditions; no sleeps. Each test kills only the supervisor it
  started (keep the `Child`), and its sessions through `stop`.
- Run `(cd pocketd && cargo test -p pocketd --test standalone --test standalone_serve)`,
  then `tool/check.sh`.

## Out of scope here

The app (step 3), terminal emulation and resize (step 2), launch request ids, lifetime on
WSL without lingering (box 4). One commit: `feat(pocketd): serve the supervisor's sessions
as a backend`. Nothing in the app changes, so no `feat(app)`.
