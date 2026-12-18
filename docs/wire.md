# The wire: phone ↔ pocketd

The app starts `pocketd serve` over SSH and talks newline-delimited
[JSON-RPC 2.0](https://www.jsonrpc.org/specification) on its stdin and stdout.
stderr is a log. One process per connection; it ends when the connection does.

The code is the reference; this page is the map:

| What | Where |
| --- | --- |
| Method dispatch | `pocketd/crates/pocketd/src/serve.rs` (`dispatch`, and the slow methods spawned in `handle`) |
| Wire types (Rust) | `pocketd/crates/agents/src/wire.rs` |
| Wire types (Dart) | `app/lib/data/wire/` - mirror the Rust types field for field |
| Error codes | `pocketd/crates/pocketd/src/wire_io.rs`, `fs.rs`, `mods.rs` |
| Shared samples | `fixtures/wire/*.json`, round-tripped by both test suites |
| Client | `app/lib/data/services/pocketd_client.dart` |

A change to a type changes `wire.rs`, the Dart mirror and its fixture together.

## Handshake

`hello {app_version}` comes first; every other method except `preview.ports`
answers `-32002 hello_required` before it. The app and pocketd must be the same
version: a mismatch answers `-32010` with `data.pocketd_version`, and the app
installs the matching pocketd (checked against the release's `SHA256SUMS`).

`hello` answers `backend` (`hc`, `tmux`, `both` or `ovchar`), `launch` (where
`agent.start` goes, or `null`), `down` (sources that are not answering: `hc`, or
`ovchar` while its supervisor is not running) and `experimental` (`true` for `ovchar`:
the app marks it so). An Ovchar session can do all a tmux pane can; its screen is 80x24.

## Methods

Notifications (no `id`) flow from pocketd to the phone after a subscribe.

| Group | Methods | Notes |
| --- | --- | --- |
| Agents | `agents.subscribe` → `agents.changed`, `agents.kinds`, `agent.start`, `agent.end`, `agent.interrupt`, `agent.models`, `agent.set_model` | One list from herdr-core and tmux, or Ovchar's sessions (`ov-<id>`). The snapshot and each update carry `down`, as in `hello`; an update is sent when only `down` changed. |
| Chat | `chat.subscribe` → `chat.events` and `chat.live`, `chat.older`, `chat.unsubscribe` | Mapped from the agent's own log; a later event with the same `type` and `id` replaces the earlier one. |
| Typing | `agent.send`, `agent.type`, `agent.keys`, `agent.put`, `commands.list` | Guarded: read `docs/answering.md` first. |
| Answers | `ask.answer {terminal, ask_id, choice_id}` | Refused with `-32020` if the prompt changed, `-32021` if none shows. |
| Screen | `screen.read`, `screen.subscribe`, `screen.unsubscribe` | The terminal as text, for agents without a native chat. |
| Files | `fs.list`, `fs.read`, `fs.chunk`, `fs.write` | Absolute or `~/` paths, with the SSH user's own rights; read with `std::fs`, never a shell, and capped. Errors `-32060`. |
| Mods | `mods.list`, `mods.run`, `mods.install`, `mods.fetch`, `gallery.status`, `gallery.install`, `gallery.remove` | See `docs/MODS.md`; errors `-32061`. |
| AI | `agent.transcript`, `agent.summarize`, `project.info`, `project.context`, `project.ask` | Summaries and questions run the person's own CLI with its tools off. |
| Preview | `preview.ports` | Listening ports for the web preview tunnel. |
| Supervisor | `supervisor.start` | `--backend ovchar` only, from an explicit tap: starts `pocketd supervisor --detach` and answers `{started, generation}` once it says hello (`started: false` when one already runs). Nothing else starts it. |

## Errors

Codes are named constants in `wire_io.rs`. The app turns each into a sentence
that says what happened and what to do (`docs/design.md`, principle 4); a new
code needs that sentence too.

`-32052` is Ovchar's supervisor: `data.kind` is `not_running`, `version`,
`refused`, `failed` or `lost` (the session belonged to a supervisor that stopped;
nothing reaches it). Its
message is already the sentence; the app shows it as it comes until it names the kinds.
