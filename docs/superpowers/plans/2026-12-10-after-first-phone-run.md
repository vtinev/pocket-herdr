# After the first phone run: safety, links, battery, then the rest

Written 2026-12-10 after the first real-phone run (`docs/phone-test.md`) and a
read-only code review. Each task: the files, the failing test to write first, the
smallest fix, and how to check it. Run `tool/check.sh` after every task; one
Conventional Commit per task. Read `docs/answering.md` before tasks 1–4.

Order matters: phase 1 closes the paths where something could be approved unseen
or the person gets stuck; do it before any other release after 0.2.0.

## Phase 1 — never approve unseen, never a dead end (pocketd)

### 1. Claude approvals need their footer
- **Bug (verified):** `pocketd/crates/agents/src/ask/claude.rs` `parse_approval`
  takes the last numbered list with any cursor marker (`find_options` in
  `ask/mod.rs`), with no footer. The person's own message "1. run tests\n2. fix
  lint" (echoed as `❯ …`) or a quoted approval in tool output parses as a
  permission prompt: `guard` then refuses every send ("Answer it from its card")
  with no real card, and a digit key could land on an unseen dialog.
- **Test first** (`ask/mod.rs` tests): a transcript with a user line `❯ 1. a` /
  `   2. b` then the idle prompt is no prompt; an approval box from
  `fixtures/claude/bash-permission/screens/05-blocked.txt` indented inside a
  `● Bash(cat …)` block is no prompt; both existing approval fixtures still parse.
- **Fix:** require Claude's approval footer (`… esc to cancel`, compared
  case-insensitively, as the trust fix in cbdcb3a) as the last non-blank line,
  with the options block directly above it (blank lines allowed). Check the real
  footer text in `05-blocked.txt` before writing the constant.

### 2. Risk: the forms of destructive commands the classifier misses
- **Gap:** `ask/risk.rs` rates these `Normal` (no hold, eligible for "Allow
  all"): `/bin/rm -rf /`, `true & rm -rf ~`, `(rm -rf build)`, `bash -c 'rm -rf ~'`,
  `echo $(rm -rf ~)`, `find . -delete`, `xargs rm -rf`, `env rm -rf x`,
  `doas rm -rf /`, `curl x | zsh`, `git push origin +main`.
- **Test first:** add each to the `high` list in `risk.rs` tests; keep the
  existing `!high` cases (`rm -f notes.txt`, `git push origin main`, …).
- **Fix:** split also on `&`, `(`, `)`, `$(`, backticks; take the basename of
  the first word; skip wrapper words (`env`, `nohup`, `time`, `command`, `xargs`,
  `doas` like `sudo`); high for `{sh,bash,zsh} -c`, a pipe into
  `sh|bash|zsh|python*`, `find … -delete` / `-exec rm`, a `+refspec` push.
  Unknown stays Normal: the hold is the safety net, not the classifier.

### 3. No Enter after a paste that never showed
- **Bug (verified):** `pocketd/crates/pocketd/src/serve.rs` `submit`: after five
  reads with no sign of the paste it still runs the guard and presses `\r`. With
  hc still saying "working" and an unreadable dialog up, Enter confirms the
  dialog's highlighted option. `tail_row` also matches the tail anywhere on
  screen, not only in the input box.
- **Test first** (`pocketd/tests/send_confirm.rs`): screens that never show the
  pasted tail → the send is refused before any `\r`, the paste is cleared
  (Ctrl-U once per line plus two), the phone gets "not sent" and keeps the text.
- **Fix:** when `tail` is not empty and never seen in the input box, refuse
  before Enter; look for it with `in_input_box`, not `tail_row`. Pastes under
  4 chars keep today's rule (documented in `docs/answering.md`).

### 4. `agent.keys` fallback must not press twice
- **Bug:** `serve.rs` falls back to `terminal.keys` when `type_bytes` fails, but
  `type_bytes` (`hc/src/raw.rs`) may have written the bytes before its reply
  failed: arrows double, a Space toggles back.
- **Test first:** a fake hc whose attach accepts the bytes then fails the
  `terminal.get` → no `terminal.keys` call, the phone gets "unsure".
- **Fix:** fall back only when the attach failed before the write; otherwise
  return the unsure error.

## Phase 2 — the link and typed text (app + pocketd)

### 5. A dead link looks dead
- `app/lib/data/services/ssh_link.dart` keepalive has no timeout;
  `jsonrpc_peer.dart` calls have none either. After a wifi→cellular switch a
  half-open link keeps cards "live" and `send` hangs ~15 min.
- Test: a fake peer that never answers → the call fails as `LinkError` within the
  timeout; a ping with no reply closes the link and marks the machine stale.
- Fix: 15 s ping timeout that closes the client; per-call timeout → `LinkError`
  (a send becomes "unsure", never "sent").

### 6. Pending first message, drafts and the outbox outlive the chat route
- `chat_view_model.dart`: `_sendWhenReady` lives in the per-route view model. If
  the person answers trust from the list and never reopens the chat, the first
  message is never sent and its text is gone. Leaving a chat also drops the
  draft, photos and "unsure" messages (retyping one can send it twice).
- Test: start with a first message, answer trust via the home card without
  opening the chat → the message is sent once; leave and reopen a chat → draft
  and unsure bubble are back.
- Fix: one app-level store keyed by (machine, terminal) for draft, photos,
  outbox and the pending first message; the view model reads and writes it.
  Also clear `_sendWhenReady` at the top of `send()` (a half-typed draft must not
  auto-send).

### 7. One slow hc call must not freeze everything
- `hc/src/rpc.rs` calls have no timeout and pocketd serves requests one at a
  time; `send` to a shell uses `terminal.send`, which can wait 60 s.
- Test: a fake hc that stalls one call → other requests answer, the stalled one
  fails with `HC_ERROR` after the timeout.
- Fix: wrap `hc.call` in `tokio::time::timeout` (10 s; reads shorter); send to
  shells as to agents (`type_bytes` paste, then `\r`).

### 8. The jump host is pinned
- `ssh_link.dart` connects the jump host with `pinHostKey: false` and the same
  auth, so the target's password crosses an unverified host.
- Fix: pin the jump host's key on first use like the target (same prompt);
  refuse password auth through an unpinned jump. Test with the existing fake.

### 9. Small honesty fixes
- `answerer.dart`: a late `LinkError` says "Try again"; make it unsure ("look
  again"), like sends.
- `ask_card.dart`: permission cards ignore `c.unavailable`; show it dimmed with
  its reason, as question cards do.

## Phase 3 — battery and radio (principle 8)

### 10. Stop pushes when nobody looks
- `MachinesRepository.pause()` only cancels reconnect timers; pocketd has no
  `agents.unsubscribe`, so `agents.changed`, `chat.events`, the 1 s `chat.live`
  and pocketd's 250 ms poll keep running in the background.
- Fix: add `agents.unsubscribe` (and stop `chat.live` on `chat.unsubscribe`) in
  pocketd; in the app, unsubscribe when backgrounded, close idle links after a
  grace period, resubscribe on resume. Background watching for notifications
  keeps only what `notify_controller` needs (design §7.7).
- Then measure on the phone (TODO §2): Doze, radio cost of the 2 s screen poll and
  the 1 s live poll.

### 11. Off the UI isolate, and smaller payloads
- `chat_repository.dart` base64 of photos (≤ 8 MB) and `cache_store.dart`
  JSON of chat caches → `Isolate.run`.
- `claude/map.rs`: cap a `Write`/`Edit` diff like output tails (4 KB) and set
  `truncated`; prune `ClaudeMapper.calls` on each `tool_result`.

## Phase 4 — finish the phone run

- `docs/phone-test.md` A1 No, A5 re-run (bubble clears), A6, then B–G. Fix what
  fails the way today's run did: capture the real screen into `fixtures/`, test,
  fix, rebuild with `tool/dev-apk.sh`, check on the phone.
- Look again at the one trust hold that sent no key (TODO §5).

## Phase 5 — features a supervisor hits

- **"Is it alive and on track?"**: a last-activity time on each card (last log
  event or screen change, from pocketd) and "last seen N m ago" on stale cards;
  an agent "working" for hours with no activity reads as such.
- **Type a path** in the folder browser (a field above the list; pocketd already
  takes any absolute path) and a filter for long folders.
- A tap on a list card's hold button shows "Hold to confirm" instead of opening
  the chat.
- The composer turns off auto-capitalisation and autocorrect for lines that look
  like commands (start with `/`, `$`, or contain `;` `|` `&&`), or offers a
  "code" toggle.
- Still parked (TODO §3–4): OpenCode, omp/pi/Gemini, subagents of agy and Codex,
  uncaptured prompts.

## Phase 6 — delete and merge (no behaviour change)

- `serve.rs`: six copies of "read screen → `parse_prompt` → compare ask id"
  (`follow_tab`, `open_picker`, `show_screen`, `wait_until`, `settle`,
  `wait_for_cursor`) → one `read_prompt` and one `poll_prompt(pred)`; one
  `hc()?` helper for the ~10 `ok_or_else(HELLO_REQUIRED)`; the four unsure /
  unconfirmed error constructors → one; misplaced doc comments; `let _ = e;`.
- Dart: the doubled older-page merge in `chat_view_model.dart`; doubled
  `removeListener` calls; the two `_needsAttention` sets; `subagent_screen.dart`
  paging re-uses the chat's (and gains its keep-alive fix).

## Done when

Phase 1 merged and on the phone; `tool/check.sh` green; `docs/answering.md`,
`docs/TODO.md` and `docs/phone-test.md` say what changed.
