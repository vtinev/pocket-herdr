# What is left

State on 2026-12-10 (evening), after the first run on a real phone (Galaxy
S24 Ultra, Android 17, driven over adb). Remove a line when it is done; add the
reason when something is dropped. The step-by-step script and its results are in
`docs/phone-test.md`; the plan for what follows is
`docs/superpowers/plans/2026-12-10-after-first-phone-run.md`.

## 1. Try on the phone

Passed on the phone: Claude single choice, multi-select, a two-question call, a
multi-select tab inside a two-question call, folder trust Yes (hold), a message
sent while the agent works (queued, delivered once), a message sent from the
phone into the agent list's own chat.

Still to run (`docs/phone-test.md` B–G):

- Claude folder trust No (exits), and a message right after an agent starts.
- agy: a command permission in default mode (shift+tab out of `auto`), its
  "always…" options holding, a multi-select question.
- Codex: a question parked as a strip ("shift+← to answer").
- Bulk "Allow all" with two normal-risk permissions; a risky one stays out.
- A plain terminal: New agent → Terminal, type, Esc/arrows, End (hold).
- The screen keyboard on an agent, and "The screen changed — look again".
- Owner's hands: notifications while locked, the live status line, logos and
  branch, airplane mode (offline and stale).

## 2. Measure (the design asks for it)

- New on the branch, to check on the phone: links close 30 s after the app goes
  to the background (notifications off), a ping unanswered for 45 s closes a dead link, and
  pocketd re-reads agents' log times every 60 s while the list is watched.

- Battery and Doze network behaviour of background watching (design §7.7).
- Frame budget of the chat and the screen view on the phone, profile build
  (design §7.8).
- The 2 s screen poll and the 1 s live poll: radio cost.

## 3. Native chats not built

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
- An agent that collapses a long paste to "[Pasted text…]".

## 5. Known gaps (small, deferred)

Left from the 0.3.0 review and phone run (release 1 of 2026-12-14 fixed the rest):
- A first tap on a fresh prompt card was refused twice on the phone. The reason
  now stays on the card (r1/15). Reproduced at the desk on 2026-12-15 only for a
  key sent within ~0.3 s of Claude drawing its trust dialog: Claude drops it,
  pocketd reports the answer sent, and a second tap is refused as "already
  answered". At a person's speed (2 s) 4 of 4 first taps through pocketd worked,
  so the phone's case is still unexplained. On the phone the same day 1 of 7
  first taps did nothing, with no reason on the card, and the second tap
  worked: pocketd never took the first, so look at the app's tap path next.

Answering and typing (`docs/answering.md`):
- Pastes under 4 chars: Enter trusted, not confirmed. A collapsed paste is
  recognised by an assumed `[Pasted text` marker; if Claude words it otherwise,
  such a paste is refused (text kept) until captured.
- The left-the-box check compares row positions; rows appearing under the box
  can misread it.
- After a failed final Enter, retries say "check the desk" until hc's status
  changes.
- A multi-select walk can hold the session up to ~40 s worst case with no
  progress shown; revisiting a tab bolds the wrong tab name; the review tab's
  Cancel has no Undo.
- The arrow-settle rule (two equal reads 400 ms apart) could be fooled if hc
  queues keys longer than that (unverified).

Seen on the phone (2026-12-10):
- One 2.5 s hold on the trust card sent no key; the next hold worked. Not
  reproduced yet.
- Gboard may still capitalise a lone "i" in plain prose; command-like lines
  (`/`, `$`, `;`, `|`, `&&`) now type without capitals or autocorrect.
- Chat rows cached before an update keep their old look ("Answered
  AskUserQuestion") until the cache is rebuilt.

Board, projects, logos:
- Logos are cached in memory only (fetched again each cold start); a git
  timeout drops branch and counts together.
- The Projects header takes the logo of its first item when same-named projects
  span machines.
- A shell's phase flips cost one update per command run at the desk.

Folder trust and chats:
- A Claude log whose first line has no timestamp never binds while waiting.
- Two new agents started in one untrusted folder can bind to each other's log.

Tests:
- Missing: unsubscribe stops the waiting search; newest-first order of
  remembered folders; "main ↑2 ↓3" with both counts; a subagent thread's
  older page.

Mods:
- A mod widget built from the page's blocks: needs a painter for blocks in
  widget_painter.dart.

Alerts:
- A confirmed "Task failed" alert: no agent's log gives a verified failure event
  yet; capture one (Codex turn_aborted, OpenCode model error) and map it in pocketd.

## 6. Release

- 0.3.0 is released (2026-12-10). Branch `fix/after-0.3.0` carries the small
  fixes that followed (key presses and dropped links, stale paste markers,
  background subagent threads, last seen, cut diff label).
- Three Dependabot PRs wait: #1 (Actions), #2 (sha2 0.11, cargo), #3
  (cupertino_icons 2.0, pub). Each needs the suites run before merging.
