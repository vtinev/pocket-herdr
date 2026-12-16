# First release implementation plan

**Goal** Protect session identity and unsent work, reduce idle memory and improve everyday navigation. Preserve the existing SSH and herdr-core workflow.

## Decisions

Settled with the owner on 2026-12-14. Each is written into the step it changes.

| Question | Decision |
|---|---|
| Two drafts at one address | The stored value holds the current draft and a list of drafts waiting to be restored. Same key, nothing migrates. |
| How an unmatched draft comes back | Only through the "Restore draft" row in that chat. No recipient picker. |
| What the write guard compares | A fresh read of the terminal at each write, never pocketd's cached table. |
| Trusting a changed host key | Its own slice in this release (§6). The form shows both fingerprints and a short warning, no command. |
| OLED colours | The values in §5, proposed here; the owner judges them on the phone before release. |
| Two known gaps | Both in: an ended agent's chat (§2) and the refused first tap (§4). |

## Bugs found while planning

Found on 2026-12-14 while writing the execution plans in `2026-12-14-r1/` (removed once released; in git history before 0.14.0); each is fixed in this release by the plan named.

| Bug | Fix |
|---|---|
| After a reconnect (every saved machine change while connected, the first-use pin and a re-pin among them) the home list stays subscribed to the dead link: it looks live and never updates. `MachinesRepository.connect` cancels its state listener before closing the old link, so `AgentsRepository._sync` never subscribes the new client. | `r1/21`: `agents_repository.dart` tracks the client of each subscription and drops outdated subscribes. |
| With the chat menu or the End confirm open when the link drops, Model and End stay enabled with no reason, and holding End while offline really ends the agent. The sheets are built once and do not follow the connection. | `r1/13`: both sheets follow the view model; while stale, Model shows the offline reason and the End hold is disabled with a line saying why. |
| At the largest text size the chat's folder-trust card overflows by 232 px and its hold button is off screen. | `r1/14`: the card sits in a scroll box of at most 45% of the screen height. |
| Diff +/− counts from a diff cut at 4 KB are shown as if whole (drawn in `tool_row.dart`; pocketd already says the diff was cut). | `r1/14`: "partial" after the counts. |
| A folder-trust path longer than the terminal is wide reaches the phone cut: both parsers read only the first row after `Accessing workspace:`. | `r1/22`, after the owner captures the two long-path screens (its step 0). |
| A Codex, agy or OpenCode agent whose start time cannot be read can show the previous agent's history: `locate_started` matches the previous log against the terminal's creation time. | `r1/01`: such a chat waits instead (only when `/proc` is readable and the agent is not resumed). |

## 1. Establish the baseline

Recorded at 2b49f85 on 2026-12-14: cargo fmt, clippy and cargo test pass; flutter analyze finds nothing; flutter test passes (449 tests). The phone baseline of §7 is not recorded yet.

- [x] Owner, before the first change lands: on the phone with 0.10.1, record the §7 measurements in docs/phone-test.md as the baseline.
- [x] Reconcile docs/TODO.md against current tests, docs/phone-test.md and changelog. Keep unverified device cases open. Read docs/answering.md before any answer or send changes.
- [x] Two agents sharing a directory are already covered in pocketd/crates/pocketd/tests/chat_rebind.rs (`codex_shared_folder_orders_by_process_start`, `guess_never_moves_to_a_neighbours_session`, `codex_new_terminal_waits_not_guesses`); keep them and the b629bd5 and ce36ec2 cases. Add two cases with captured fixtures. (a) A chat opened and closed before its log appears: when the log then appears nothing is emitted for it. Expected to pass from reading the code, since `find_waiting_logs` in pocketd/crates/pocketd/src/serve.rs walks only `self.subs`. (b) An agent whose start time cannot be read (`Proc::at` with no stat entry for its pid), alone in a folder where the terminal's previous agent left a log: its chat waits and shows none of that log. Expected to fail from reading the code, not yet run: `anchored` in `open_source` falls back to the terminal's `created_ms`, and the previous agent's log was written after that, so `written_since` accepts it.
- [x] If (b) fails: in `open_source` (pocketd/crates/pocketd/src/serve.rs) make no guess when the foreground start time is unreadable and the agent is not resumed (`agents::resumed`); the chat waits and a later verified match (`locate_started`, or `session_log` by pid for Claude) still binds it. `open_source` builds its own `Proc::system()`, so pass the `Proc` in for the test. If (a) fails: drop the waiting entry where the subscription is removed. No change to pocketd/crates/agents/src/claude/locate.rs unless one of these tests points there.
- [x] Run (cd pocketd && cargo test -p pocketd --test chat_rebind).

## 2. Identity

Settled 2026-12-14. Three identities, one job each. No storage key changes, so nothing migrates.

| Identity | Made of | Job |
|---|---|---|
| Address | machine id + terminal | Routing and every storage key (drafts, kept chats, cached history), as today |
| Run | the agent process: pid + its start time | Guards every write, detects a replaced agent, stamps drafts and links |
| Conversation | the log file, already sent as `cursor.file` | Cached history (already resumes against it), and whether a draft still belongs |

Rules: a write names the run the phone saw and pocketd refuses a mismatch before any side effect. A draft shows by itself when its run **or** its conversation still matches (so a resume and a `/clear` keep it); otherwise it is offered, never dropped. A queued message is bound to the run it was queued for.

- [x] **Wire.** Add `run_id: Option<String>` to `Agent` in pocketd/crates/agents/src/wire.rs (serde default, skipped when none) and `String? runId` in app/lib/data/wire/agent.dart. Decode test in app/test/wire_fixtures_test.dart: present, absent.
- [x] **Mint it in pocketd.** In pocketd/crates/pocketd/src/state.rs, where the table builds each agent from `agent_from_terminal`, set `run_id` with an injected `Proc` (tests use `Proc::at`). Agent kinds: `p<pid>-<started_ms>` from the terminal's foreground pid and `Proc::started_ms` (pocketd/crates/agents/src/proc.rs), the same pid `remember_log` keeps since b629bd5. Shell kind: `t<created_ms>` of the terminal, because a shell's foreground changes with every command. No foreground, or an unreadable start time: leave it absent. It is computed from `/proc` alone, so it is the same on the next connection.
- [x] **Tests** in pocketd/crates/pocketd/tests/chat_rebind.rs: the id changes when another agent starts at the address; it is equal across two sessions for the same process; a shell's id does not change when it runs a command; a resumed agent (ce36ec2 cases) gets a new id and the same log.
- [x] **Guard every write.** In pocketd/crates/pocketd/src/serve.rs add one check used first by `agent.send`, `agent.interrupt`, `agent.end`, `agent.set_model`, `ask.answer` (single and many), `agent.keys` and `agent.put`: when params carry `run_id`, read the terminal again (hc `terminal.list`, the read-only call the refresh already makes, then `/proc` through the injected `Proc`), never the cached table. When the run differs or the terminal is gone, return a new error `AGENT_CHANGED` and make no other hc call. No `run_id` in params: behave as today, with no extra read. Tests in pocketd/crates/pocketd/tests/serve.rs with the fake hc recording calls: for each method a stale id is refused with `terminal.list` as the only hc call; a table that still holds the old run does not let a write through; matching id passes; absent id passes.
- [x] **Phone sends it.** In app/lib/data/services/pocketd_client.dart add a named `runId` to `send`, `interrupt`, `end`, `answer`, `answerMany`, `setModel`, `keys` and `put`; thread it from app/lib/data/repositories/chat_repository.dart and the home answer and bulk paths (app/lib/ui/home/answerer.dart, bulk_sheet.dart). An action the person taps passes the run on screen at the tap. A queued or retried message passes the run it was queued for. `AGENT_CHANGED` is shown as "A new agent started here" and never retried by itself.
- [x] **Replacement in an open chat.** In app/lib/ui/chat/chat_view_model.dart, when the agent feed shows another `runId` at this address: clear `_sendWhenReady`, mark queued and sending messages refused with that reason, and leave their text recoverable through the existing take-back path. Test in app/test/chat_view_model_test.dart: replacement with a queued first message sends nothing and keeps the text; the same run after a reconnect still sends.
- [x] **An agent that ended in an open chat.** Today the feed listener in `start()` (app/lib/ui/chat/chat_view_model.dart) ignores a list that no longer has this terminal, so the composer stays live and says nothing. On a fresh (not stale) list: the terminal is gone, or its run changed and its kind is now shell, means ended; its run changed and its kind is an agent means replaced (the step above). Ended: the composer is disabled with the line "This agent has ended", the typed text stays and is saved as a draft, queued and sending messages are refused as for a replacement. A stale list changes nothing. Tests in app/test/chat_view_model_test.dart and app/test/chat_screen_test.dart: ended on a fresh list, unchanged on a stale one, text kept, replaced by an agent shows the other wording. Remove the line from docs/TODO.md §5.
- [x] **Drafts keep their key and gain a stamp.** In app/lib/data/services/drafts.dart keep `Drafts.keyOf(machineId, terminal)`. A stored value becomes `{"t": text, "r": runId, "f": cursorFile, "n": agentTitle, "w": [...]}`, where `w` (left out when empty) lists the drafts waiting to be restored, oldest first, each `{"t", "r", "f", "n"}`. Nothing trims `w` but Restore and Discard, and an entry is removed only when `t` and `w` are both empty; a plain string still loads (a legacy draft, treated as belonging, stamped on its next edit). In app/lib/ui/chat/chat_view_model.dart: same run, show at once. Another run: wait for the first chat window; same `cursor.file`, fill the composer if it is still empty. Neither: move it to the end of `w`, start with an empty composer, and show one "Restore draft" row in app/lib/ui/chat/chat_screen.dart for the newest waiting draft, naming the agent it was typed for (and "+N more" when several wait), with Restore and Discard. Restore puts its text in the composer, below any text already there, stamps it for the current run and shows the next waiting draft if there is one. Discard is a `HoldButton` (app/lib/ui/shell/hold_button.dart): the app has no Undo and a discarded draft cannot come back. This row is the only way an unmatched draft returns. Tests in app/test/drafts_test.dart and app/test/chat_view_model_test.dart: legacy string, run match, conversation match after a resume, neither, a draft typed into the new agent while an old one waits (both kept, across a restart), two waiting drafts (newest shown first, the other after it), Restore into a composer that already has text, and Discard needing the hold.
- [x] **Links.** `agentLink` in app/lib/ui/notify/notify_policy.dart carries the run. Opening a link whose run is no longer at the address (app/lib/app.dart) opens the current chat and says "A new agent started here since this alert". Tests in app/test/open_chat_test.dart and app/test/widget_feed_test.dart. Keying notification phases by run stays in the outcome alerts plan.
- [x] In app/lib/data/services/drafts.dart serialize saves through saved. Clear dirty state only for the successfully persisted revision. Retry failed writes on next lifecycle save and surface failure through the existing toast. Use a controllable PrefStore in app/test/drafts_test.dart to finish a write after another edit. Eviction must leave pending and unsure outbox entries intact.
- [x] Run (cd pocketd && cargo test -p pocketd --test chat_rebind --test serve) and (cd app && flutter test test/wire_fixtures_test.dart test/drafts_test.dart test/chat_view_model_test.dart test/open_chat_test.dart test/widget_feed_test.dart).

## 3. Bound inactive chat memory

- [x] In app/test/chat_view_models_test.dart test opening and closing nine clean chats. Reopening the oldest should create a fresh model, reopening a recent one should reuse it. Test shared open references, drafts, photos, queued first sends and uncertain delivery separately.
- [x] Add bool get canEvict to app/lib/ui/chat/chat_view_model.dart. Return false for any unsaved state, pending operation or unresolved delivery. In app/lib/ui/chat/chat_view_models.dart retain up to eight eligible paused models in last-use order. On final close prune oldest eligible models and dispose once. Never evict open or protected models. Eight is provisional pending device measurements.
- [x] In app/test/drafts_test.dart verify restart recovery, failed persistence and isolation across machines. Check terminal reuse cannot deliver a previous draft to a new agent; an unmatched draft comes back only through the Restore row of §2.
- [x] Run (cd app && flutter test test/chat_view_models_test.dart test/chat_view_model_test.dart test/drafts_test.dart).

## 4. Polish common recovery paths

- [x] In app/test/files_test.dart reproduce a mistyped path. Update app/lib/ui/files/files_screen.dart to retain editable input, offer retry and return to last valid directory.
- [x] In app/test/chat_screen_test.dart disconnect with menu open. Update app/lib/ui/chat/chat_screen.dart so actions observe live availability and explain disabled state. Verify reconnection requires fresh data.
- [x] Check long trust paths and truncated diff counts against current rendering. Search with rg -n 'trust|truncat' app/lib/ui pocketd/crates/agents/src. Add regression cases for remaining gaps before editing. Show full paths and mark partial counts explicitly. Preserve hold actions.
- [x] **A refused answer says why, and keeps saying it.** Read docs/answering.md first. Today `Answerer._send` (app/lib/ui/home/answerer.dart) reports a refusal only through a 3 s toast, and a tap while another answer is in flight returns `failed` with no words. Keep the last refusal for each prompt key (`String? refusalFor(MachineAgent)`), cleared when the prompt changes or the next answer starts, and show it under the choices in app/lib/ui/home/ask_card.dart and in the chat's prompt, in muted text. The toast stays. New app/test/answerer_test.dart: `Unconfirmed` keeps its message until the prompt changes; a second tap in flight says "Still sending the first answer"; a stale machine keeps its reason.
- [ ] **Look for why a first tap is refused** (seen twice on the phone, not reproduced). In pocketd/crates/pocketd/tests/ask.rs, with a captured prompt fixture, answer while the screen is one draw behind the prompt pocketd pushed, and record which of `UNCONFIRMED`, `PROMPT_CHANGED` and `NO_PROMPT` comes back. If it reproduces, write the fix as its own step before editing the answer path. If it does not, keep the docs/TODO.md line, reworded to say the reason now shows on the card.
- [x] Run (cd app && flutter test test/files_test.dart test/chat_screen_test.dart test/agent_card_test.dart test/answerer_test.dart) and (cd pocketd && cargo test -p pocketd --test ask).

## 5. OLED

- [x] In app/test/theme_test.dart assert stable oled lookup, black canvas, distinguishable surfaces, readable text and unchanged dark default. Add `Themes.oled` (id `oled`, name `OLED`, `light: false`) to app/lib/ui/theme/themes.dart, second in `Themes.all` after `dark`: background `0xFF000000`, surface `0xFF101010`, raised `0xFF1E1D1B`, sheet `0xFF0C0C0B`, selected `0xFF302E2A`, line `0x29FFFFFF`; text, textSoft, muted, codeBg, accent, onAccent, accentSoft, attention, ok and danger as in `dark`. Its ANSI list `_ansiOled` is `_ansiDark` with black `0xFF1E1D1B`, because `every_theme_reads` requires each theme its own ANSI black; add `oled` to the id list that test pins. Checked by calculation: canvas to surface 1.10 and surface to raised 1.13 (dark has 1.08 and 1.13), muted text at least 5.6 on all four backgrounds (5.66 on raised). Pin both steps in the test (at least 1.08 and 1.12). Verify selection survives restart.
- [x] Run (cd app && flutter test test/theme_test.dart).

## 6. Trust a changed host key

Today a changed machine or jump host key can only be trusted again by removing the machine and adding it again. Nothing is trusted by a tap, by default or on a timeout.

- [x] **Carry the presented key.** In app/lib/data/services/ssh_link.dart the worker knows `seenKey`, `seenJumpKey` and `keyMismatch` when it raises `hostKeyChanged`, but sends only `['failed', kind, detail]`. Give `LinkError` (app/lib/data/services/link.dart) an optional `presentedKey` and `jump`, send both with `failed`, and pass them through `TestProgress` in app/lib/data/repositories/machines_repository.dart. Test in app/test/machines_repository_test.dart with the fake link.
- [x] **View model.** In app/lib/ui/machines/machine_form_view_model.dart expose `keyChange` (jump or machine, the pinned key, the presented key) from a failed Test. `trustNewKey()` is allowed only for a saved machine whose address, port, user and jump host still equal the tested ones. It writes only that one pin through a new `MachinesRepository.repin`, which re-reads the stored profile and refuses when its pin is no longer the one shown; then it clears `keyChange` and runs the Test again. A key that differs again on that Test is a new change and is shown again. A changed jump host key stops the connection before the machine's key is seen, so only the jump host's key is offered and the machine's key is checked on the Test that follows.
- [x] **Form.** In app/lib/ui/machines/machine_form.dart, under the failed Test line: "The machine's key changed" or "The jump host's key changed", then `Was` and `Now` with both fingerprints in full, mono, wrapping, never cut; the line "Trust it only if you know why it changed, such as a reinstall."; and a `HoldButton` "Hold to trust the new key". Editing a tested field disables the hold with "Test again". Change `nextStepText` for `hostKeyChanged` to "A key changed since the first connection. Compare the fingerprints before trusting the new one."
- [x] Tests in app/test/machine_form_test.dart: leaving the form keeps the old pin; an edit after the failed Test disables the hold; a failed write keeps the old pin, shows the toast and leaves the card; the profile changed elsewhere meanwhile is refused; the jump host case never shows or pins the machine's key; a tap without the hold does nothing.
- [x] Run (cd app && flutter test test/machine_form_test.dart test/machines_repository_test.dart). Remove the line from docs/TODO.md §5.

## 7. Release gate

- [ ] Run tool/check.sh. On a real Android profile build complete remaining docs/phone-test.md scenarios including bulk and risky prompts, screen changes, locked notifications, airplane mode, reconnection and draft survival. *(Phone check, open: docs/TODO.md §1.)*
- [ ] Compare baseline and candidate using the same real-device workload. Record retained memory after cycling chats, frame timings while scrolling, background radio use, Doze delivery and battery conditions in docs/phone-test.md. Check background subscriptions stop when watching is disabled. Investigate measured regressions before changing polling intervals. *(Phone check, open: docs/TODO.md §1.)*

## Implementation details and missing polish checks

Run these alongside the numbered steps, before the release gate. All paths relative to repository root. Start each change with its failing regression. If a case already passes, record that result and skip the production edit.

### Connection, navigation and approvals

- [x] In app/test/link_timeouts_test.dart and app/test/link_session_test.dart exercise background pause, lost ping, stale events from previous connections and resume with injected time. Fix only reproduced failures, where each behaviour lives: the background close in app/lib/data/repositories/machines_repository.dart (`backgroundGrace`, tested in app/test/machines_repository_test.dart), the ping in app/lib/data/services/keep_alive.dart, late answers in app/lib/data/services/jsonrpc_peer.dart. app/lib/data/services/link_session.dart only sets a link up. Require a fresh snapshot after reconnect. Test a notification opening a cached chat while disconnected.
- [x] Check app/lib/ui/home/ask_card.dart, the chat's trust card and app/lib/ui/chat/widgets/tool_row.dart (where the diff counts are drawn) with narrow widths and large text. Preserve every character of trust paths with wrapping, label clipped counts as partial. In app/test/bulk_test.dart verify a changed prompt is excluded after opening the sheet. Use fixtures from real sessions. The activity refresh can come up to twice as late as intended: the serve loop in pocketd/crates/pocketd/src/serve.rs waits a full `activity_poll` after every message, whatever time has passed since `activity_seen`. Move the wait into a pure function of (chats open, time since the last refresh, the poll) that returns the time left, unit-test it with given durations and no clock, and use it in the loop. Keep pocketd/crates/pocketd/tests/activity.rs passing.
- [x] Run (cd app && flutter test test/chat_repository_test.dart test/link_timeouts_test.dart test/link_session_test.dart test/machines_repository_test.dart test/bulk_test.dart) and (cd pocketd && cargo test -p pocketd --test activity). Record unresolved physical device cases individually in docs/TODO.md.

