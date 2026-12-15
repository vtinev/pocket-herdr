# Release 1: execution plans

Decided plan: `../2026-12-14-reliability.md`. Names shared between plans: `00-contracts.md`.
Each plan is written for a local model: run it with `llm-exec <plan>` from the repo root, in this
order, one plan per fresh session, and review each diff before the next (see the
`plans-for-local-models` skill). Several plans edit the same files (`chat_screen.dart`,
`chat_view_model.dart`, `answerer.dart`, `ask_card.dart`) and find their place by quoted text, so
keep the order.

Before the first run: no `zz_scratch_*` file in the tree (`find app pocketd -name 'zz_scratch_*' -not -path '*/target/*'`),
`tool/check.sh` green, and the owner's phone baseline on 0.10.1 recorded in `docs/phone-test.md`.

| # | Plan | Needs | Part of the release plan |
|---|---|---|---|
| 1 | `01-log-binding.md` | | §1 log binding |
| 2 | `20-activity-wait.md` | | activity refresh |
| 3 | `02-wire-run-id.md` | | §2 wire |
| 4 | `03-mint-run-id.md` | 02 | §2 mint |
| 5 | `04-agent-changed-guard.md` | 03 | §2 guard |
| 6 | `05-client-run-id.md` | | §2 phone sends it (client) |
| 7 | `06a-thread-run-id-answers.md` | 02, 05 | §2 phone sends it (answers, bulk) |
| 8 | `06b-thread-run-id-chat.md` | 06a | §2 phone sends it (chat) |
| 9 | `07-chat-replaced-ended.md` | 06b | §2 replaced and ended agents |
| 10 | `10-links-carry-run.md` | 02 | §2 links |
| 11 | `08-drafts-store.md` | | §2 drafts (store) |
| 12 | `09-drafts-in-chat.md` | 07, 08 | §2 drafts (chat, Restore row) |
| 13 | `11-chat-memory.md` | 09 | §3 |
| 14 | `16-oled-theme.md` | | §5 |
| 15 | `12-files-mistyped-path.md` | | §4 |
| 16 | `13-chat-menu-live.md` | | §4 |
| 17 | `14-trust-paths-diff-counts.md` | | §4 and polish |
| 18 | `15-answer-refusal.md` | 06a | §4 refused answer |
| 19 | `17-hostkey-carry.md` | | §6 |
| 20 | `18a-hostkey-repin.md` | 17 | §6 |
| 21 | `18b-hostkey-viewmodel.md` | 18a | §6 |
| 22 | `19-hostkey-form.md` | 18b | §6 |
| 23 | `21-connection-checks.md` | | connection checks (formats files 17–19 also touch: run last) |
| 24 | `22-trust-path-wrap.md` | owner capture (its step 0) | folder-trust path that wraps |

## Not for the local model

- **Why a first tap is refused** (release plan §4): an investigation for a stronger model, with a captured prompt fixture.
- **Step 0 of plan 22**: capture the long-path trust screens from Claude and agy. Owner.
- **Release gate** (§7): `tool/check.sh` with `FLUTTER` set, and the phone measurements against the baseline. Owner.

## Found while writing these plans

- Plan 01: the wrong log is matched by `locate_started`, one line before the guess the release plan blamed. A Codex, agy or OpenCode agent whose start time cannot be read now waits with no chat rather than showing one that may be wrong, and nothing binds it later.
- Plan 14: the diff counts are drawn in `tool_row.dart`, and pocketd already says when a diff was cut. The chat's trust card overflows at the largest text size (fixed). pocketd reads only the first line of a wrapped trust path: plan 22, after the owner captures two screens.
- Plan 14: in the bulk sheet, a prompt that becomes risky is excluded; one that changes to another normal command is shown live, Confirm waits again, then it is answered. The plan pins that.
- Plan 21: a reconnect leaves the home list subscribed to the dead link, so it looks live but never updates. This happens on every profile save while connected. Fixed in `agents_repository.dart`.
- Plan 19: `HoldButton` prefixes its label with "Hold: ", so the label is "Trust the new key".
- Plan 16: muted text on the raised surface is 5.66, not 5.7.
