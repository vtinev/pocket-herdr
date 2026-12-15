# Release 2: execution plans (tmux)

Decided plan: `../2026-12-14-backends.md`. Names shared between plans: `00-contracts.md`.
Release 2 builds on release 1. Run each plan with `llm-exec <plan>` from the repo root, one per
fresh session, in the order below, and review each diff before the next. pocketd (P) and app (D)
plans are independent of each other until plan 22; inside each column keep the order.

Before B: tmux must be installed on the machine running the plans (`tmux -V`). Real tmux tests
run with `POCKET_TEST_TMUX=1` and use their own private server, never the default one.

## A. Protocol and compatibility

| # | Plan | Needs |
|---|---|---|
| P1 | `01-tmux-names.md` | |
| P2 | `02-proc-foreground.md` | |
| P3 | `03-wire-capabilities.md` | |
| P4 | `04-tmux-runner.md` | 01 |
| P5 | `05-backends-command.md` | 04 |
| P6 | `06-serve-backend-flag.md` | 05 |
| P7 | `07a-term-read.md` | 06 |
| P8 | `07b-term-type.md` | 07a |
| P9 | `07c-term-keys-stop.md` | 07b |
| D1 | `08a-wire-capabilities-dart.md` | |
| D2 | `08b-profile-backend.md` | |
| D3 | `08c-detect-backends.md` | 08b |
| D4 | `08d-test-found.md` | 08c |
| D5 | `08e-form-backend.md` | 08d |

## B. Read-only

| # | Plan | Needs |
|---|---|---|
| P10 | `10-tmux-list.md` | 02, 07c |
| P11 | `11-serve-tmux-list.md` | 03, 10 |
| P12 | `12-tmux-read.md` | 11 |
| P13 | `13-tmux-blocked.md` | 12 |
| P14 | `14-tmux-screen-stream.md` | 12 |
| D6 | `15a-chat-capability-gates.md` | 08a |
| D7 | `15b-terminal-list-gates.md` | 15a |
| D8 | `16-links-tmux.md` | 08a |

## C. Actions

| # | Plan | Needs |
|---|---|---|
| P15 | `19a-tmux-type-bytes.md` | 13 |
| P16 | `19b-tmux-type-serve.md` | 19a |
| P17 | `20-tmux-answer.md` | 19b |
| P18 | `21-tmux-stop-end.md` | 20 |
| P19 | `22-tmux-launch.md` | 21, 08e |
| D9 | `23a-hello-launch.md` | 22, 08d |
| D10 | `23b-app-launch.md` | 23a |
| — | `24-ci-docs.md` | all |

Phone only (owner): hc-only, tmux-only and mixed machines; the desktop's tmux windows keep their
size and focus while the phone reads and types; Wi-Fi lost during a send; the targeted pane
removed while its chat is open.

## Found while writing these plans

- A one-item `new-window` command runs through a shell (measured), so launch prepends `env`.
- tmux prints control characters in format output as text (`\037`), so fields are queried
  without in-line separators; see `00-contracts.md`.
- `send-keys -H` is byte-exact, so the existing guarded send, answer and key paths are reused
  for tmux unchanged; only the transport differs.
- App: pocketd's hello answer never left the SSH worker isolate, and neither would
  `pocketd backends`' result: 08d (`Link.found`) and 23a (`Link.hello`) carry them to the main
  side. A machine with only tmux, still set to herdr-core, fails its Test with `hcMissing`;
  `found` travels on the failure too, so the form can still propose tmux.
- App: this `dart format` re-wraps unrelated lines in `machines_repository.dart`,
  `machine_form.dart` and some tests; the app plans format only the files they name.
- App: no link code restricts a terminal's shape, so plan 16 is tests only.
- pocketd B/C: a test run inside tmux inherits `TMUX`, which names the person's server whatever
  `TMUX_TMPDIR` says; every private wrapper unsets it. More in `00-contracts.md` ("Settled
  while writing sections B and C").
