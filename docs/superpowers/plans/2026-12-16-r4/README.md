# Release 4: outcome alerts and Android sharing

Decided outline: `../2026-12-14-mobile.md`. Branch `feat/release-4`; a PR into `main` at the end.
Paths: D = `app/lib/data`, U = `app/lib/ui`, K = `app/android/app/src/main/kotlin/dev/pocketdevdesk/app`.
Run Flutter as `~/development/flutter/bin/flutter`. One task per commit (Conventional Commits,
no trailer). Write the failing test first, then the code. Read `CLAUDE.md` and
`docs/answering.md` first.

## Decisions (owner, 2026-12-16)

- The share sheet offers PocketDevDesk for text, images and any file (like the attach button).
- Targets are a running agent's chat, or **New agent with this**.
- Nothing shared is ever sent by itself: it lands in a chat's composer (text in the draft,
  files as attachments, uploaded beside the agent as the attach button does) and waits for
  the person's Send. A new agent gets no first message from a share; the share waits in
  the new chat's composer.

## Decisions taken while planning (record them in `../2026-12-14-mobile.md`)

- **No wire `outcome` field.** pocketd parses no verified end-of-task event from any agent
  (Codex `task_complete` is not read; Claude logs have none; OpenCode's model error is not
  mapped). Per the outline the app therefore says only "reported an error" and "turn ended",
  from herdr-core's phase. A confirmed "Task failed" waits for a captured failure fixture;
  add a line to `docs/TODO.md` §3.
- An error alert is withdrawn when the agent leaves `error`, like an ask is.
- Outcome alerts (finished, error) are not announced for a transition seen across a stale
  link: an agent that is stale, or was stale on the previous update, starts a new baseline.
  Asks keep today's behaviour.
- A share's files go into the chat's memory as `Attachment` bytes, then the staged copies
  are deleted (the receipt is acknowledged). An upload that fails says so in the existing
  "Not attached" toast.
- Limits while copying a share on the phone: 8 MiB a file (the attach limit), 10 files,
  25 MiB in all. Anything over is listed as rejected, with the reason, never dropped silently.

## Tasks

| # | File | Commit |
|---|---|---|
| A1 | `A1-policy.md` | `feat(app): announce an agent that reports an error, off by default` (policy part) |
| A2 | `A2-switch.md` | same feature: settings switch and controller |
| B1 | `B1-android-receive.md` | `feat(app): receive text and files shared from other apps` (native part) |
| B2 | `B2-dart-service.md` | `feat(app): read shared items waiting on the phone` |
| B3 | `B3-chat-accept.md` | `feat(app): put a share into a chat's composer, never sending it` |
| B4 | `B4-share-screen.md` | `feat(app): choose where a share goes, or start an agent with it` |
| C  | `C-docs.md` | `docs: record release 4 and its phone tests` |

A and B are independent. Inside B keep the order. After each task: `tool/check.sh --quick`
(with `FLUTTER=~/development/flutter/bin/flutter`) must pass. After C: `tool/check.sh` in full
and `flutter build apk --debug` from `app/`.

## Owner, at the end (phone)

Listed in `docs/phone-test.md` by task C: error alert while locked (no raw error text),
turn-ended alert, opening an alert for an agent that has ended; sharing text, a screenshot
and several files into a cold and a warm app, into a running agent and a new agent; a file
over 8 MB; widget taps still opening the right chat; the source files untouched.
