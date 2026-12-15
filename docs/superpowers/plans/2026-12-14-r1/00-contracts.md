# Release 1: names shared between plans

Every plan in this folder uses these names exactly. A plan that needs a name not listed here
defines it in its own scope only. Source of the decisions: `../2026-12-14-reliability.md`.

## pocketd (Rust)

| What | Where | Exact form |
|---|---|---|
| Run id on the wire | `pocketd/crates/agents/src/wire.rs`, struct `Agent`, after `has_chat` | `#[serde(default, skip_serializing_if = "Option::is_none")] pub run_id: Option<String>,` |
| Minting a run id | `pocketd/crates/agents/src/agent.rs`, public, re-exported from `agents` like `agent_from_terminal` | `pub fn run_id(t: &hc::types::Terminal, kind: AgentKind, proc: &Proc) -> Option<String>` |
| Run id format | | agent kinds: `p<pid>-<started_ms>` from `t.foreground.pid` and `proc.started_ms(pid)`; kind `Shell`: `t<created_ms>` of the terminal; no foreground or unreadable start time: `None` |
| Who sets it | `pocketd/crates/pocketd/src/state.rs`, `AgentTable::replace` | calls `run_id(&t, agent.kind, &Proc::system())` before serialising the agent; tests inject `/proc` with the env var `POCKET_PROC_ROOT` (see `fake_proc` in `tests/chat_rebind.rs`) |
| New error code | `pocketd/crates/pocketd/src/wire_io.rs`, after `LOG_UNREADABLE` | `pub const AGENT_CHANGED: i64 = -32044;` message `"a new agent started here"` |
| Param name | every write RPC | `"run_id": "<id>"`, optional |
| Writes guarded | `serve.rs` | `agent.send`, `agent.interrupt`, `agent.end`, `agent.set_model`, `ask.answer` (single and many), `agent.keys`, `agent.put` |

## App (Dart)

| What | Where | Exact form |
|---|---|---|
| Run id on the wire | `app/lib/data/wire/agent.dart`, class `Agent` | `final String? runId;` read from `json['run_id'] as String?` |
| Exception | `app/lib/data/services/pocketd_client.dart`, beside `NoPrompt` | `class AgentChanged implements Exception { const AgentChanged(); }`, mapped from code `-32044` |
| Client params | `PocketdClient.send`, `interrupt`, `end`, `answer`, `answerMany`, `setModel`, `keys`, `put` | named `String? runId`; the request carries `'run_id': runId` only when it is not null |
| Words shown for `AgentChanged` | everywhere | `A new agent started here` (never retried by itself) |
| Words for an ended agent | chat composer | `This agent has ended` |
| Agent link | `app/lib/ui/notify/notify_policy.dart` | `pocketherdr://agent/<machineId>/<terminal>` plus `?run=<runId>` when the agent has one |
| Link parser | same file | `({String machineId, String terminal, String? runId})? parseAgentLink(String link)` |
| Words on a link whose run is gone | `app/lib/app.dart` | `A new agent started here since this alert` |
| Draft value | `app/lib/data/services/drafts.dart`, under the unchanged key `Drafts.keyOf(machineId, terminal)` | `{"t": text, "r": runId, "f": cursorFile, "n": agentTitle, "w": [ {"t","r","f","n"}, ... ]}`; `r`, `f`, `n` and `w` left out when null or empty; a plain JSON string is a legacy draft |
| Draft classes | same file | `class DraftStamp { final String? runId; final String? file; final String? title; }`, `class Draft { final String text; final DraftStamp stamp; }`, `class DraftEntry { final Draft? current; final List<Draft> waiting; }` |

## Rules every plan repeats

- Tests never use the clock or fixed sleeps: inject clocks, poll for conditions, await events.
- Never kill a process by name; never run mutating herdr-core methods with empty params.
- Flutter is not on PATH on the owner's machine: every `sh` block that calls `flutter` starts with `export PATH="$HOME/development/flutter/bin:$PATH"`.
- Do not commit. Do not touch files outside the plan's scope line.
