# Claude: the person stopped a turn

Copied unchanged from the owner's Claude Code session logs (December 2026, scratch
folders under `~/ph-test`). When the person stops a turn, Claude writes a user record
of its own, `"rowSource": "harness"` with an `interruptedMessageId`:

- `tool-use.jsonl`: stopped while a Bash call ran, "[Request interrupted by user for
  tool use]" (2.1.353, phone test 2026-12-18).
- `turn.jsonl`: stopped while the model answered, "[Request interrupted by user]"
  (2.1.345).

The app shows both as a "Stopped" notice, never as the person's message.
