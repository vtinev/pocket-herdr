# pocket-herdr Milestone 2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Antigravity (agy) agents get a native chat; the person can browse and read files on a machine, tap paths in the chat to open them, attach a photo to a message, start a new agent in a folder, and see their projects.

**Architecture:** New pocketd methods on the existing JSON-RPC line protocol (`fs.list`, `fs.read`, `agent.put`, `agents.kinds`, `agent.start`), all reading the filesystem with `std::fs` (never a shell) and starting programs only through hc `terminal.run` with argv. The app adds a Files screen, a New agent sheet, a Projects tab and a composer attach button, layered `ui/` → view models → repositories → `PocketdClient`.

**Spec:** `docs/design.md` (§7.2 Agent screen, Projects, Files; §7.3 coverage; §8 release order).

## Global Constraints

- All of milestone 1's Global Constraints hold (commits authored by the owner only with no trailer; no process kills by name; scratch terminals labelled `pocket-scratch=1`, named, and removed; no clock- or CPU-dependent tests; hc facts from `rpc.discover`; never mention any other app in the repo).
- Fixtures are captured from real agents. A captured transcript committed to this public repo must hold only content written for the capture (a scratch session in a temp folder with a harmless prompt), never a real conversation.
- File reads are capped: `fs.read` returns at most 2 MiB (`truncated: true` past it); `fs.list` at most 2000 entries, directories first, then by name, dotfiles included but flagged.
- Paths from the phone are absolute or start with `~/`; anything else is `INVALID_PARAMS`. `~` expands to pocketd's `$HOME`. No path ever reaches a shell.
- `agent.start` runs only a known agent command (`claude`, `codex`, `agy`, `opencode`, `omp`, `pi`, `gemini`) found on `PATH`, or an hc template by its exact name, with `cwd` an existing directory. Labels: `pocket-herdr=1`. A first message goes through hc's template first-message path when a template is used, else through `terminal.send` once the agent reports a status.
- `agent.put` passes at most 8 MiB raw (hc's limit) and returns the path hc reports; the phone puts the path into the draft, it never sends it on its own.

## Review Focus

1. **A path in the chat that does not exist or is a directory** → tapping it opens the Files screen on the folder, or says "Not found on <machine>"; never a spinner forever. (Task 2 test `a_missing_path_says_so`.)
2. **A binary or huge file** → the viewer says "Binary file, 3.2 MB" or shows the first 2 MiB with a "cut at 2 MiB" note. (Task 2 tests `binary_files_are_not_shown_as_text`, `big_files_are_cut_with_a_note`.)
3. **A folder name with spaces, quotes or `$(…)`** → listing and starting an agent there work and nothing is executed. (Task 2 test `odd_names_are_just_names`; Task 4 test `start_takes_cwd_verbatim`.)
4. **Two agy agents in one folder** → each shows the conversation its terminal started (newest history entry not older than the terminal). (Task 1 test `agy_picks_the_conversation_its_terminal_started`.)
5. **A photo larger than 8 MiB** → refused on the phone with the size, before any upload. (Task 3 test `too_big_photo_is_refused_before_upload`.)

---

### Task 1: agy native chat (pocketd)

**Files:** Create `pocketd/crates/agents/src/agy/{mod.rs,locate.rs,map.rs}`, `fixtures/agy/<scenario>/`; modify `agents/src/lib.rs`, `agents/src/agent.rs` (`has_chat` for Agy), `pocketd/src/serve.rs` (locator/mapper match).

- [ ] Capture a scratch agy session (temp folder, harmless prompt that reads a file and runs one command) into `fixtures/agy/`.
- [ ] Locator: newest `~/.gemini/antigravity-cli/history.jsonl` entry whose `workspace` equals the terminal cwd (trailing `/` ignored) and whose UUID `conversationId` has `brain/<id>/.system_generated/logs/transcript.jsonl`; read at most the last 256 KiB of history. Tests: found, not yet, two terminals one folder.
- [ ] Mapper to the existing chat events (message, thinking, tool with kind/status/output tail, plan if present), tested against the fixture.
- [ ] Commit `feat(agy): show antigravity agents as a native chat`.

### Task 2: Files and path links

**Files:** pocketd `src/fs.rs` + tests; app `data/wire/fs_entry.dart`, `ui/files/{files_screen.dart,file_viewer.dart,files_view_model.dart}`, chat path links.

- [ ] `fs.list {path}` → `{path, entries:[{name, kind: dir|file|link, size, hidden}], truncated}`; `fs.read {path}` → `{path, size, text?|base64?, binary, truncated}` (image types by extension come back as base64 for the photo viewer).
- [ ] App: Files screen (breadcrumb, folders first, tap to open), viewer: text with line numbers in mono, Markdown rendered, images zoomable, binary/huge notes. Entry points: chat header menu "Files" at the agent's cwd; inline-code chips that look like paths (`/…`, `~/…`, or relative with a `/` or an extension, resolved against the agent's cwd) open the viewer.
- [ ] Commit `feat(files): browse and read files on a machine`.

### Task 3: Attach a photo

- [ ] pocketd `agent.put {terminal, name, data}` → `{path}` via hc `terminal.put`; app composer attach button → `image_picker` (gallery/camera) → size check → put → path appended to the draft. Commit `feat(chat): attach a photo to a message`.

### Task 4: New agent

- [ ] pocketd `agents.kinds` → known agent commands on `PATH` plus hc templates; `agent.start {kind|template, cwd, message?}` → `{terminal}`. App: home **+** opens New agent: machine → folder (recent project roots, or browse folders with `fs.list`) → kind → optional first message; on success opens its chat. Commit `feat(home): start a new agent in a folder`.

### Task 5: Projects tab

- [ ] App only: projects = distinct project roots of live agents plus folders opened in Files or New agent (kept in the local cache), grouped per machine with agent counts; a project page lists its agents and has Files and New agent here. Commit `feat(projects): see projects and start agents in them`.
