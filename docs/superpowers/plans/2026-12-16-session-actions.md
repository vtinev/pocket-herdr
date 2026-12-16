# Session actions, finished state, live working line, stop button

**Done, released in 0.14.0.** Since then the summary model became the general AI model (`app/lib/ui/ai/ai.dart`, Settings › AI).

Seven changes from the owner's request of 2026-12-16. Decisions already made by the
owner: summaries run **on the machine** with a CLI already installed there; **Delete ends
the agent** (like End agent) behind a hold.

Check after every step: `FLUTTER=~/development/flutter/bin/flutter tool/check.sh`.
Format only the files you touch (`dart format <file>`): the repo's formatter version
reflows `lib/ui/notify/notify_policy.dart`; never commit that.

## 1. Finished, not looked at

- herdr-core already reports a finished turn nobody looked at as `Phase.done`
  (`notify_policy.dart:136-139`). tmux reports only `idle`.
- `app/lib/ui/home/agent_card.dart` `_phaseDot`: `Phase.done => Tk.ok`. Next to the
  dot, for done only, a small muted word `Done`, so it is not colour alone.
- tmux: `HomeViewModel` keeps `Set<String> _finished` (keys `machineId/terminal`). It
  adds a key when an agent goes `working` → `idle`, and drops it when the chat opens
  (`markSeen(item)` from `_openChat` in `app.dart`) or the agent works again. The card
  takes `finished: bool`; done-or-finished draws the same dot. The set is not saved.
- Test (`home_view_model_test.dart`): working → idle marks it, opening clears it,
  working again clears it. Widget test: a done card has `phase-dot` and `Done`.

## 2. Working line that moves, cheaply

- `chat_screen.dart` `_WorkingLine`: the 7px dot becomes `_Pulse`, a StatefulWidget
  with one `AnimationController` (1.2 s, `repeat(reverse: true)`) that animates opacity
  0.35→1 inside a `RepaintBoundary`. Only that 7px layer repaints.
- It stops at rest: no controller when `MediaQuery.disableAnimations`, and paused by
  `TickerMode` when the route is hidden (Flutter does this for covered routes). The
  line only exists while `Phase.working`, so the controller is disposed when work ends.
- Test: pumps the line with `disableAnimations: true` and checks that no frame is
  scheduled (`tester.binding.hasScheduledFrame` is false after `pump`).

## 3. A new answer shows its top

- Chat list is `ListView.builder(reverse: true)` in `chat_screen.dart:535`. When a
  new assistant message arrives while the person is at the bottom, and it is taller
  than the viewport, scroll so its **top** is at the top of the view.
- `ChatScreen` holds a `ScrollController` and remembers the id of the newest assistant
  message. On a change (in `ListenableBuilder`), if the newest item is a new assistant
  message and `offset < 48` (they were at the bottom), after the frame call
  `Scrollable.ensureVisible(ctx, alignment: 0, duration: 250ms)` on that item's
  GlobalKey (key only on the newest item). If it fits the view, do nothing.
- Only for a message that arrives while the screen is open, never on first open (first
  open stays at the bottom).
- Test: a FakeChat emits a 60-line reply; its first line is visible and its last line
  is not.

## 4. Chat menu: new session in the same project

- `chat_screen.dart` menu sheet (around line 270): a new first row,
  `Key('menu-new-here')`, `Icons.add_comment_outlined`, "New session here". It pops
  and calls `onNewHere(machineId, projectRoot ?? cwd)`, which `app.dart` gives as
  `_newAgent(context, machineId:, folder:)` (that call already exists for Projects,
  `app.dart:664`). Disabled with its reason when stale.
- Test: tapping it calls the callback with the agent's machine and folder.

## 5. The stop button

- Today, `composer.dart:191`: a red outlined stop icon to the left of the send button.
- New: while the agent works **and the field is empty**, the send button itself turns
  into stop. Same 40px filled circle and same place, `Tk.text` background, a filled
  square `Icons.stop_rounded`. It keeps `Key('stop')` and tooltip "Stop". Once the
  person types, it is send again, so stop never sits next to send and a slip can't
  hit the wrong one. A tap interrupts; that is cheap and today's behaviour.
- Tests: `composer_test.dart` covers empty+working shows stop, typed text shows send,
  not working shows send.

## 6. Hold a session: Pin, Summarize, Delete

- `AgentCard` gets `onLongPress` (on the InkWell). `home_screen.dart` opens one bottom
  sheet (the app's one sheet) with:
  - **Pin / Unpin**: pinned agents sort first in every sort mode, in a "Pinned"
    section at the top. `HomeViewModel` keeps `Set<String>` pins (key
    `machineId/terminal`, saved as prefs `home.pins`), drops pins of agents that no
    longer exist when the list arrives, and resorts.
  - **Summarize**: disabled, with "Choose a summary model in Settings", until a model
    is chosen. Then it opens a sheet that runs `agent.summarize`, shows a spinner, then
    the markdown answer (`MessageView`'s markdown), with Copy. Failure: the error text
    and Try again.
  - **Delete**: red, a `HoldButton` (`ui/shell/hold_button.dart`), "Hold to end and
    remove". It calls the same end call as the chat's End agent
    (`ChatBackend.end` / `agent.end`). Disabled when `!agent.can('end')`, with
    `whyNot('end')`.
- Tests: long-press opens the sheet; Pin moves the card to the top and survives a
  reload; Summarize is disabled without a model; Delete needs a hold and calls end.

## 7. Summaries on the machine

### pocketd: `agent.summarize {terminal, cli, model}`

- `cli` is one of `claude`, `codex`, `opencode`. `model` matches
  `^[A-Za-z0-9._:/-]{1,64}$`, or is empty for the CLI's default. Anything else is
  -32602.
- Text: the agent's chat log, opened like `chat_older` does (`open_source`), last 200
  events. Keep only `Message` events (user and assistant text), each prefixed
  `User:` / `Agent:`, and keep the last 24 000 characters.
- Prompt (fixed text, the log after it): "Summarize this coding session for someone
  checking in from their phone. Reply with two short markdown bullet lists, at most
  5 bullets each: **Done** (what was finished) and **Still going** (what is in
  progress or left). No preamble."
- Run by argv through the login shell, so it finds the same programs, with no string
  built from input: `[shell(), "-lc", "exec \"$0\" \"$@\"", <cli>, args...]`.
  - claude: `-p --model <m>` (no `--model` when empty)
  - codex: `exec --skip-git-repo-check [-m <m>] -`
  - opencode: `run [-m <m>]`
  The prompt and log go on **stdin**. The working directory is a fresh temp directory,
  so the CLI sees no project files. Timeout 120 s, stdout capped at 64 KiB.
- It is spawned off the request loop like `spawn_mod_run`, with a new arm in
  `Session::handle` for `agent.summarize`.
- Errors: CLI not found gives -32602 "<cli> isn't installed on this machine". A
  non-zero exit gives the first 300 characters of stderr. A timeout says "took longer
  than 2 minutes".
- Tests (`tests/summarize.rs`): a fake `claude` script on PATH (POCKET test HOME, like
  `tests/start.rs` does for `installed`) echoes its argv and stdin, which checks the
  argv, that the log reached stdin, and that the cwd is not the project. Also: a bad
  model is refused, an unknown cli is refused, and `$(touch x)` in the log stays text.

### app

- `PocketdClient.summarize(terminal, cli, model)`. `ChatBackend`/`AgentsRepository`
  route it like the other per-agent calls.
- Settings › a new **Summaries** group: "Summary model", a choice of Off (default),
  Claude Haiku (`claude`/`haiku`), Claude Sonnet (`claude`/`sonnet`), Codex default
  (`codex`/``), OpenCode default (`opencode`/``). Saved as prefs `summary.model`
  (`cli/model`). Subtitle: "Runs on the agent's machine with that CLI. Off: no
  summaries."
- Test: the setting persists; Summarize sends the chosen cli and model.

## Not in this plan

Summaries are not cached or done automatically, and there is no per-machine model.
Pins and the finished state are not synced between phones.
