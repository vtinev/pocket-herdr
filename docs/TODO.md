# What is left

State on 2026-12-17, after 0.18.0. Remove a line when it is done; add the reason
when something is dropped. Phone runs and their results: `docs/phone-test.md`.
What comes next: release 5 in `docs/plans/roadmap.md`.

## 1. Try on the phone

Not run yet (`docs/phone-test.md`):

- Codex: a question parked as a strip ("shift+← to answer"); since v0.175.0 the
  question tool is async, so check what the phone shows.
- Release 1: a replaced agent, the Restore draft row, the chat menu while
  offline, a changed host key, risky prompts, airplane mode, notifications while
  locked (section G).
- tmux: a prompt card (needs an agent not in auto mode), Wi-Fi off and on.
- Web preview: hot reload over WebSocket, a dev server that refuses the
  `127.0.0.1` host, through a jump host, the ten-minute idle close.
- Release 4 (section L): error alerts, and sharing into an existing chat, photos
  and several files (text into "New agent with this" passed 2026-12-18).
- 0.14.0: summarize with each machine CLI, the Finished section, a new answer
  showing its top, Ctrl and Alt keys, mod options and the bottom-bar button.
- Since 0.14.0: selecting and copying text in chats and terminals; the newly
  captured prompts.
- 0.15–0.18 AI: summaries and project questions with each machine CLI; on-phone
  models in the released app (engine download, Gemma 4 and Qwen3 on the GPU were
  measured only in a test build on a Galaxy S24 Ultra); the CPU fallback on a phone
  whose GPU start fails; a custom endpoint over Tailscale.
- WSL on Windows: the Add machine steps with mirrored networking on a fresh
  Windows 11 PC (the Hyper-V firewall rule is checked only for its syntax), and
  `tool/wsl-ssh.ps1` from the phone after a WSL restart (its path was checked
  from Windows on 2026-12-18).
- Older plans' device checks, still open: two Claude agents in one folder
  (chat follows the session), sending while the radio drops (unsure bubble and
  Send again), a powerline prompt, desk resize and a 50 MB flood in the screen
  view.

### Found on the phone, 2026-12-18 (released 0.19.0)

- Claude's "[Request interrupted by user for tool use]" shows as the person's own
  bubble, not a notice.
- The on-phone summary called a stopped command "still going" and a promise "Done".
- Files: a folder list keeps its old entries after editing a file or a pull, with
  no stale mark; reopening the folder refreshes it.
- New agent: with the keyboard up, Start is hidden under it.
- Terminal: on opening `less`, its prompt row sat under the key bar until a swipe.
- Share: Back from "New agent with this" skips "Share to…" (the share returns on
  the next open, so nothing is lost).

## 2. Measure (design §7.7, §7.8)

The release 1 gate (2026-12-15) measured memory, scroll frames, background bytes
and Doze delivery. Still to measure on the phone:

- Battery over a long background watch: not run, skipped on the owner's call
  (2026-12-18).
- Frame timings of the chat while an agent streams, and of the screen view.
- Radio cost of the 2 s screen poll and the 1 s live poll.

## 3. Native chats not built

- **omp, pi, Gemini**: not installed on the owner's machine, so no logs to
  capture. They keep the terminal view with the keyboard.
- **agy subagents** as threads: no agy subagent log captured yet.
- **Codex subagents**: not captured, not listed.

## 4. Prompts not captured

Shown with "Answer it at the desk" or "Needs you - open it to answer" until
captured from the real agent (`tool/capture-screen.sh`). Each agent's
`fixtures/<agent>/prompts/NOTES.md` says what was tried.

- agy: an edit of an existing file with its own wording (the model rewrote the
  file instead); a multi-select inside a call with several questions.
- agy file writes ask only under an `ask` rule (`--settings`); the default mode
  writes without asking.

## 5. Known gaps

The first tap on a fresh prompt card (1 of 7 did nothing on the phone, 12-15).
Two likely causes are fixed: a card painted from memory while its link came back
had its choices off with no reason (it now says "Connecting to <machine>…"), and
cards in a section now keep their state when a card above leaves. Still possible:
the prompt's id (a hash of its lines) changing between finger down and up, which
drops the tap silently; capture a fresh prompt's first few reads to check.

Answering and typing (`docs/answering.md`):
- Pastes under 4 chars: Enter trusted, not confirmed.
- The left-the-box check compares row positions; rows appearing under the box
  can misread it.
- After a failed final Enter, retries say "check the desk" until hc's status
  changes.
- A multi-select walk can hold the session up to ~40 s worst case with no
  progress shown; revisiting a tab bolds the wrong tab name; the review tab's
  Cancel has no Undo.
- The arrow-settle rule (two equal reads 400 ms apart) could be fooled if hc
  queues keys longer than that (unverified).

Seen on the phone (2026-12-10), not reproduced:
- One 2.5 s hold on the trust card sent no key; the next hold worked.
- Gboard may still capitalise a lone "i" in plain prose; command-like lines
  (`/`, `$`, `;`, `|`, `&&`) type without capitals or autocorrect.

Board, projects:
- A shell's phase flips cost one update per command run at the desk.

Folder trust and chats:
- A Claude log whose first line has no timestamp never binds while waiting.
- Two new agents started in one untrusted folder can bind to each other's log.

Mods:
- The stat, list and meter widgets work but look "a bit dull" (owner, 2026-12-15).

Alerts:
- A confirmed "Task failed" alert: no agent's log gives a verified failure event
  yet; capture one (Codex turn_aborted, OpenCode model error) and map it in pocketd.

Build:
- The release workflow's `mlugg/setup-zig@v2` runs on a deprecated Node.js 20;
  move to a version on Node 24 when one exists.
