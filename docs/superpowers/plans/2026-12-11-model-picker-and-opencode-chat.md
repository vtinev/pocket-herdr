# Model picker for every agent, and a native OpenCode chat

Asked on 2026-12-11 after a phone run: "Switching models should have a dedicated
popup for all providers. Also OpenCode should get its own native chat too, not just a
terminal view."

Two independent parts. Each ships on its own branch and PR.

## Facts found (2026-12-11, this machine)

- **Claude Code:** `/model` opens a picker and is logged only when it closes.
  `/model <alias>` (opus, sonnet, haiku, default, or a full id) switches at once with
  no picker. The current model is in every assistant record (`message.model`).
- **Codex 0.175:** `/model` opens a picker (model, then reasoning effort). No argument
  form. `~/.codex/models_cache.json` holds `models` (the list the picker shows). The
  current model is in `thread_settings_applied` (`thread_settings.model`).
- **OpenCode 1.19.6:** sessions are in SQLite, `~/.local/share/opencode/opencode.db`.
  Tables `session` (id, directory, title, model, time_*), `message` (id, session_id,
  data JSON: role, model {providerID, modelID}, time), `part` (id, message_id,
  session_id, data JSON: type text | reasoning | tool {tool, state {status, input,
  output}} | step-start | step-finish). 65 real sessions exist. `/models` opens a
  picker that filters as you type.
- **agy:** model switching not checked yet.
- pocketd is cross-built with cargo-zigbuild for musl x86_64 and aarch64, so a
  bundled C library (SQLite) builds in CI.

## Part 1: model picker

The person taps the model name in the chat header (it already shows "Opus 5.5",
"gpt-6.2-astra"). A sheet lists the agent's models with the current one ticked. A tap
switches. The header updates when the agent's log shows the new model.

### pocketd

1. `agent.models {terminal}` → `{current, models: [{id, label, note?}], how}`:
   - Claude: a fixed list from Claude's own picker (captured screen), plus the
     current model from the log.
   - Codex: `models_cache.json` `models`, current from the rollout.
   - OpenCode: the models from `opencode models` (run once per minute at most,
     cached), current from the session's last message.
   - Others: error `NO_CHAT`-like code "this agent's models can't be listed yet".
2. `agent.set_model {terminal, model, screen_hash}`: guarded like a send (only on an
   idle input screen, the hash the phone saw):
   - Claude: types `/model <id>` and Enter; confirmed when the screen leaves the box
     (as slash commands are now).
   - Codex: types `/model`, waits for the picker screen, moves to the row that shows
     the model, Enter, then Enter on the effort step to keep the default; each step is
     checked against the screen before the next key. Esc on anything unexpected.
   - OpenCode: types `/models`, types the model name to filter, checks the one row
     left is the right one, Enter.
3. Capture first (rule: fixtures from real agents): the Claude, Codex and OpenCode
   pickers, each step, into `fixtures/<agent>/model-picker/` with NOTES.md, from a
   labelled scratch terminal that is removed afterwards.

### App

4. `ChatRepository.models()` / `setModel()`, and the fakes.
5. `ModelSheet` (one sheet, the house sheet): list, current ticked, a row per model,
   a tap shows progress on that row; failure stays open and says why; success closes.
   Dimmed with its reason when the agent is working or showing a prompt.
6. The header model label becomes the sheet's button (with a chevron). Typing
   `/model` in the composer opens the sheet instead of sending, for agents with a
   picker.

### Tests

- pocketd: per agent, a set_model run over the captured screens (FakeHc), including
  a picker that never shows (Esc, not sent), and the wrong row highlighted (Esc).
- App: sheet lists, ticks current, taps call setModel, failure stays with reason.

## Part 2: OpenCode native chat

### pocketd (`crates/agents/src/opencode/`)

1. Dependency: `rusqlite` with `bundled`, opened read-only (`SQLITE_OPEN_READ_ONLY`,
   WAL readers never block OpenCode).
2. `OpencodeLocator`: the session whose `directory` is the terminal's cwd and whose
   `time_created` is after the terminal's agent started (same rules as Codex:
   `locate_started` never guesses; two OpenCode agents in one folder are told apart by
   start order). A new session in the same terminal (`/new`) is followed like
   Claude's.
3. Chat source: rows instead of lines. The cursor becomes `(session id, last part
   time_updated, part id)`; `ChatSource` gets a second backend behind the same
   `window`/`resume`/`poll` interface, so the app does not change.
4. `OpencodeMapper`: user text, assistant text, reasoning (as thinking), tool parts
   (bash → command card, edit/write/patch → diff card, read/grep/glob → compact
   tool line, todowrite → plan), step-finish ignored. Tool parts update in place
   (status pending → running → completed) by part id.
5. Send confirmation: a user message row with that text since the send.
6. Fixtures: two or three real sessions exported from opencode.db (plain turn, tool
   calls with an edit, an error), stored as JSON rows under `fixtures/opencode/`.
7. Live part: `agents::live` already knows OpenCode's "Generating..." line.

### App

8. Nothing new beyond the provider logo already there; OpenCode chats use the same
   views. Remove OpenCode from "terminal only" lists and docs (TODO §3, design §8).

### Tests

- Mapper over each fixture (golden events).
- Locator: cwd and start order, ignores archived sessions.
- Resume from a cursor, a part updated after the cursor (tool finishing) comes again.

## Order and size

Part 2 (OpenCode chat) first: it is self-contained and the logs exist. Then part 1,
which needs picker captures on this machine. Each part: one branch, full
`tool/check.sh`, a dev APK, a phone test.

## Open questions

- Model picker for agy, omp, pi, Gemini: listed as "can't switch from the phone yet"
  until captured.
- Codex reasoning effort: kept as is in part 1; a second row in the sheet later if
  wanted.
