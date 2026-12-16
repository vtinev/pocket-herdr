# Instant Send, No Duplicates Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A tap on send shows the message in the chat at once and empties the box. Its delivery is confirmed from the agent's own log. A send that "couldn't tell" never leads to the same message arriving twice.

**Architecture:**
- **App:** a local outbox in `ChatViewModel`. Each send becomes a pending user bubble (`sending` → gone once the log echoes it, or `refused` / `unsure`), and the composer clears on tap. A refused message's text goes back into an empty composer. An unsure one offers "Check screen" and "Send again", never an automatic resend.
- **pocketd:** after Enter, confirm by watching the agent's session log for the user message, up to a deadline. Screen rows are the fallback when there is no log. `agent.send` takes `retry: true`: if the log already has the message, it reports `sent` and types nothing. If the agent's input box still holds the text, it presses only Enter. Otherwise it pastes again.

**Tech Stack:** Flutter/Dart (`app/lib/ui/chat`, `app/lib/data`), Rust (`pocketd/crates/pocketd/src/serve.rs`).

**Spec:** Phone test of 2026-12-10, findings "Send speed" and "Duplicate text" (`/tmp/claude-1000/s/356255252682/scratchpad/phone-test-results.md`). The owner's decision: show at once as sending, clear the box, and put the text back if it fails. The owner saw a "Not sent / Couldn't confirm" toast and pressed send again before each duplicate. `docs/answering.md` § Not verified already lists the second Enter and "Couldn't tell" as unproven on a real agent.

## Global Constraints

- Principle 3 stays: no silent approval. The send path still refuses when a prompt card is showing ("Answer it from its card"), with the same codes (`docs/answering.md` § Error codes).
- Principle 7: typed text is never lost. A refused message (nothing typed, or cleared before Enter) goes back into the composer if the composer is empty. If not empty, the bubble keeps the text with "Edit", which puts it back.
- An `unsure` message is never re-pasted automatically. "Send again" calls `agent.send` with `retry: true`.
- After an Enter, nothing is ever cleared from the agent's box (unchanged rule, `answering.md` step 5).
- Feedback on pointer-down (principle 5): the bubble and the cleared box appear in the same frame as the tap.
- Tests never use fixed sleeps or the wall clock: inject the clock and deadline into pocketd's confirm loop.
- Agent screens used in tests are captured from real agents (CLAUDE.md), under `fixtures/<agent>/sends/`.
- Conventional Commits, no trailers.
- Test step A5 in the phone-test script ("text box clears only once it's sent") is superseded. Update the script line to "the box clears at once; the bubble shows sending, then disappears into the agent's own message".

## Review Focus

- Sending while the agent is working: the agent queues it, and its log gets the message only when the turn ends. Expect the bubble to stay `sending` (queued wording: "Queued — the agent is busy"), not to flip to unsure after the deadline. If the screen shows Claude's queued-message line, the send counts as confirmed-queued.
- Two identical messages sent on purpose (for example "yes", then "yes"). Expect each to match its own log entry in order, not both resolved by the first.
- A message with image paths: Claude turns pasted image paths into `[Image #1]`, so the box never shows the tail. Expect confirmation from the log, not "unsure".
- Leaving the chat while a bubble is `sending`. Expect pocketd to finish the send. On return, the chat shows the agent's own echoed message, or a failure toast if the send failed meanwhile, and the text is put back into the draft.
- The link dropping mid-send. Expect `unsure` (it may have gone), never `refused`, so the text isn't put back to be sent twice.

---

### Task 1: Capture real send screens

**Files:**
- Create: `fixtures/claude/sends/NOTES.md` and `fixtures/claude/sends/*.txt` (screens), plus the same for `agy` and `codex` where applicable

Scratch only. Use a labelled terminal (`hc run --label purpose=send-capture ...`) under `~/ph-test/`, and remove it afterwards (`hc kill`, then `hc rm` on that terminal id only).

- [x] For Claude, capture `hc read --json --lines 200` at these moments: right after the paste, right after Enter, and at +150 ms, +500 ms, +1 s and +3 s. Do this for each of:
      (a) a three-line message;
      (b) a 1,500-char one-line message;
      (c) a message ending in two image paths;
      (d) a message sent while Claude is working (queued);
      (e) a message sent into a Claude session with a long transcript (≥300 turns; resume an old scratch session).
      Also record when the user line appears in the `.jsonl`, relative to the Enter.
- [x] In `NOTES.md`, write down how long each took to leave the box and to reach the log, and whether today's `tail_row` check would have said "left" within its 750 ms window. This settles which case produced the owner's duplicates. If none does, stop and report before Task 3.
- [x] Commit: `test(fixtures): capture claude send screens and log timing`.

### Task 2: Wait for the message in the log

**Files:**
- Modify: `pocketd/crates/pocketd/src/serve.rs`: `send_line` / `submit` (514–614), `agent.send` (305)
- Modify: `pocketd/crates/agents/src/chat.rs` (or wherever `ChatSource` lives) for a helper that reads user messages after an offset
- Test: `pocketd/crates/pocketd/tests/send_confirm.rs`

**Interfaces:**
- Produces: `async fn confirm_by_log(log: &Path, from: u64, text: &str, deadline: Instant, clock: &dyn Clock) -> LogConfirm`, where `enum LogConfirm { Seen, NotSeen }`. Its match rule: a user message added after byte offset `from`, whose text, with whitespace collapsed and the attachment paths removed, equals the sent text treated the same way. Claude may also rewrite image paths into `[Image #n]`, so image paths are stripped from both sides before comparing.
- `agent.send` result becomes `{"sent": "seen" | "queued" | "trusted"}`:
  - `seen`: the log has the message;
  - `queued`: the screen shows the agent's queued-message marker (pattern from Task 1's fixtures);
  - `trusted`: no log, and the screen fallback said it left the box.
  - Errors are unchanged: `UNCONFIRMED` only when neither the log nor the screen confirms by the deadline.
- `agent.send` accepts `retry: bool`. When `true`:
  1. The log already has the message since the original send's offset (`since` param, from the first result's `log_offset`): return `seen` and type nothing.
  2. Otherwise, if `tail_row` finds the tail inside the input box: press Enter only.
  3. Otherwise, paste again as normal.
- First result also returns `log_offset: u64` (the log's length before the paste) so a retry can pass `since`.
- Deadline: 5 s for `seen` (settle from Task 1's numbers if they show longer), checked every 150 ms. A queued marker ends the wait early.
- The second Enter is pressed only if, at 1 s, the log hasn't seen the message, the tail is still in the input box, and no queued marker shows.

- [x] **Step 1: Write the failing tests**, using Task 1's fixtures and a fake clock:
  - `slow_redraw_confirms_by_log`: the screen keeps the text in the box for 2 s, but the log gets the line at 1.2 s. Expect `sent: "seen"`, with one Enter.
  - `image_paths_confirm_by_log`: the box shows `[Image #1]`. Expect `seen`.
  - `busy_agent_is_queued`: the queued-marker screen fixture. Expect `queued`, with one Enter.
  - `retry_after_seen_types_nothing`: the log already has it. Expect `seen` and zero bytes typed.
  - `retry_with_text_in_box_presses_enter_only`: expect exactly `b"\r"` typed.
  - `same_text_twice_needs_two_entries`: the log has one "yes" after `from`, and the second send's `from` is after it. Expect the second send not confirmed by the first entry.
- [x] **Step 2:** Run `cd pocketd && cargo test -p pocketd --test send_confirm`. Expect FAIL.
- [x] **Step 3:** Implement. Typing goes through a `Typist` trait over `hc::type_bytes`, so tests can count bytes; the `Clock` trait is injected the same way.
- [x] **Step 4:** Run `cargo test -p pocketd` and `cargo clippy -p pocketd`. Expect all PASS, no warnings.
- [x] **Step 5:** Update `docs/answering.md` § Typing step 5 to describe the log confirm, retry and queued. Remove the matching "Not verified" lines once Task 5 passes.
- [x] **Step 6:** Commit: `fix(send): confirm a message from the agent's log, retry without pasting twice`.

### Task 3: Outbox and pending bubbles in the app

**Files:**
- Modify: `app/lib/ui/chat/chat_view_model.dart`: `send()` (271–298) and the new outbox
- Modify: `app/lib/data/services/pocketd_client.dart`: `send()` (240) takes `retry`/`since` and returns `SendResult`
- Modify: `app/lib/data/repositories/chat_repository.dart` (the `ChatBackend.send` signature)
- Create: `app/lib/ui/chat/widgets/pending_message.dart`
- Modify: `app/lib/ui/chat/chat_screen.dart` (renders outbox entries after the events)
- Test: `app/test/chat_view_model_test.dart`, `app/test/chat_screen_test.dart`

**Interfaces:**
- `enum SendOutcome { seen, queued, trusted }`; `class SendResult { final SendOutcome outcome; final int? logOffset; }`.
- `ChatBackend.send(String machineId, String terminal, String text, {bool retry = false, int? since}) → Future<SendResult>`.
- `class Outgoing { final String id; final String text; OutgoingState state; String? reason; int? logOffset; }` with `enum OutgoingState { sending, queued, refused, unsure }`.
- `ChatViewModel`:
  - `List<Outgoing> outbox`;
  - `Future<void> send()`: clears `draft` and `attachments`, adds `Outgoing(sending)` and calls `notifyListeners()` synchronously before the first `await`;
  - `Future<void> resend(String id)`: `retry: true, since: logOffset`;
  - `void edit(String id)`: puts the text back into an empty draft and removes the entry.
- Matching: when a `ChatMessage(role: user)` arrives in `state.events` whose collapsed text equals an outbox entry's (same rule as pocketd, oldest entry first), remove that entry. A `seen` result whose echo has not arrived yet stays `sending` until the echo arrives.
- On a refusal (any error other than `Unconfirmed`, or offline before sending): state `refused` with the reason, and the text goes back into the draft if the draft is empty. On `Unconfirmed` or a dropped link: state `unsure`, and the draft is left alone.
- `_sendWhenReady` (first message of a new agent) uses the same path.

- [x] **Step 1: Write the failing tests:**
  - `sendClearsBoxAndShowsBubbleBeforeAwait`: a fake backend whose `send` never completes. After `vm.send()` starts, without pumping, expect `vm.draft == ''`, `outbox.single.state == sending` and `outbox.single.text == 'hi'`.
  - `echoRemovesBubble`: emit a user `ChatMessage('hi')`. Expect the outbox to be empty.
  - `refusedPutsTextBack`: the backend throws `PromptShowing`. Expect `draft == 'hi'` and state `refused`.
  - `refusedKeepsNewDraft`: the person typed "x" meanwhile. Expect `draft == 'x'`, with the bubble still holding "hi" and Edit offered.
  - `unsureNeverRefills`: the backend throws `Unconfirmed`. Expect `draft == ''` and state `unsure`.
  - `resendPassesRetryAndSince`: expect the fake to record `retry: true, since: 42`.
  - Widget test `pendingBubbleShowsSendingThenUnsureActions`: expect "Check screen" and "Send again" for `unsure`, "Edit" for `refused`, and the queued wording for `queued`.
- [x] **Step 2:** Run `flutter test test/chat_view_model_test.dart test/chat_screen_test.dart` (in `app/`, with the flutter at `~/development/flutter/bin/flutter`). Expect FAIL.
- [x] **Step 3:** Implement. The bubble looks like a user `message_view` at reduced opacity, with a small status line below (palette tokens only, nothing animated except the existing spinner while `sending`). "Check screen" opens the agent's terminal screen, the existing route.
- [x] **Step 4:** Run `FLUTTER=~/development/flutter/bin/flutter tool/check.sh`. Expect all green.
- [x] **Step 5:** Commit: `feat(chat): show a sent message at once and confirm it from the agent`.

### Task 4: The terminal composer clears at once too

**Files:**
- Modify: `app/lib/ui/chat/widgets/terminal_pane.dart` `_send()` (149–171)
- Test: `app/test/agent_screen_test.dart`

- [x] **Step 1: Write the failing test** `terminalSendClearsAtOnceAndRefillsOnRefusal`. Expect the box empty before the send completes. A refusal (`ScreenChanged`) puts the line back. `Unconfirmed` leaves the box empty and shows its toast.
- [x] **Step 2:** Run it. Expect FAIL.
- [x] **Step 3:** Implement. For a plain shell, an empty `screenHash` path is unchanged.
- [x] **Step 4:** Run `tool/check.sh --quick`. Expect green.
- [x] **Step 5:** Commit: `feat(terminal): clear the line on send, put it back if refused`.

### Task 5: Verify on the real phone

- [ ] Profile build on the phone. For each of Task 1's cases (a)–(e), send from the phone. Expect the bubble on tap, the box cleared in the same frame, the bubble replaced by the agent's message, and no duplicate in the `.jsonl` (`grep -c` of the text equals 1). *(Phone check, open: docs/TODO.md §1.)*
- [ ] Force "unsure": disable Wi-Fi right after the tap. Expect an unsure bubble; then "Send again" once back online. Expect exactly one copy in the log. *(Phone check, open: docs/TODO.md §1.)*
- [ ] Record the results in the phone-test results log. Update the phone-test script's step A5 as stated in Global Constraints. *(Phone check, open: docs/TODO.md §1.)*
