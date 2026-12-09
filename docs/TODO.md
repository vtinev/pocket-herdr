# What is left

State on 2026-12-10, after milestone 4 plus the follow-ups (questions,
multi-select, agy and Codex prompts, plain terminals, the screen keyboard).
Remove a line when it is done; add the reason when something is dropped.

## 1. Try on the phone (owner)

Nothing below has run on a real phone yet. Install the latest dev APK and try:

- Claude questions: single choice, multi-select (tick, untick, Submit), a
  two-question tabbed call, folder trust (Yes holds, No exits).
- agy: a command permission in default mode (shift+tab out of `auto`), its
  "always…" options holding, a multi-select question.
- Codex: a question parked as a strip ("shift+← to answer").
- Bulk "Allow all" with two normal-risk permissions; a risky one stays out.
- A plain terminal: New agent → Terminal, type, Esc/arrows, End (hold).
- The screen keyboard on an agent, and "The screen changed — look again".
- The chat composer while an agent works (the message queues), and right after
  an agent starts.
- Notifications in the background, the live status line, logos and branch.

## 2. Measure (the design asks for it)

- Battery and Doze network behaviour of background watching (design §7.7).
- Frame budget of the chat and the screen view on the phone, profile build
  (design §7.8).
- The 2 s screen poll and the 1 s live poll: radio cost.

## 3. Native chats not built

- **OpenCode** (plan M4 Task 7): parked. Its only model, LM Studio
  qwen3-coder-30b, is loaded with an 8,192-token context, smaller than
  OpenCode's ~14.7k prompt, so no session log could be captured. Needs the
  model reloaded with 32k+ context, or another model named.
- **omp, pi, Gemini**: not installed on the owner's machine, so no logs to
  capture. They keep the terminal view with the keyboard.
- **agy subagents** as threads: no agy subagent log captured yet.
- **Codex subagents**: not captured, not listed.

## 4. Prompts not captured

Shown with "Answer it at the desk" or "Needs you — open it to answer" until
captured from the real agent:

- agy file-write approvals (none appeared in default mode) and agy calls that
  ask several questions at once.
- Codex folder trust.
- A Claude multi-select page inside a tabbed call.
- An agent that collapses a long paste to "[Pasted text…]".

## 5. Known gaps (small, deferred)

Answering and typing (`docs/answering.md`):
- Pastes under 4 chars and collapsed pastes: Enter trusted, not confirmed.
- The left-the-box check compares row positions; rows appearing under the box
  can misread it.
- After a failed final Enter, retries say "check the desk" until hc's status
  changes.
- A multi-select walk can hold the session up to ~40 s worst case with no
  progress shown; revisiting a tab bolds the wrong tab name; the review tab's
  Cancel has no Undo.
- The arrow-settle rule (two equal reads 400 ms apart) could be fooled if hc
  queues keys longer than that (unverified).

Board, projects, logos:
- Rename shows nothing until hc reports the new title.
- Logos are cached in memory only (fetched again each cold start); a git
  timeout drops branch and counts together.
- The Projects header takes the logo of its first item when same-named projects
  span machines.
- A shell's phase flips cost one update per command run at the desk.
- The chat menu reads the offline state when opened, not live.

Folder trust and chats:
- A long trust path is cut to its first line in the card.
- A Claude log whose first line has no timestamp never binds while waiting.
- Two new agents started in one untrusted folder can bind to each other's log.

Tests:
- Missing: unsubscribe stops the waiting search; newest-first order of
  remembered folders; "main ↑2 ↓3" with both counts; a subagent thread's
  older page.

## 6. Release

- `main` carries every feature above, but nothing has been released since
  0.1.1. release-please's PR #6 proposes **0.2.0** (its `feat` commits bump the
  minor). After the phone check, the owner decides the number and merges it to
  tag and build.
- Three Dependabot PRs wait: #1 (Actions), #2 (sha2 0.11, cargo), #3
  (cupertino_icons 2.0, pub). Each needs the suites run before merging.
