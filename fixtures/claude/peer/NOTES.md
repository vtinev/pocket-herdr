# Claude: messages from other agents

Copied unchanged from the owner's Claude Code session logs (December 2026). Another
agent's message reaches a session as a `queued_command` attachment, like a message the
person sent mid-turn, but with `origin.kind: "peer"`:

- `handback.jsonl`: a subagent's final report (`origin.handback: true`). The prompt wraps
  it in `<agent-message>` and a hand-back preamble; `origin.handbackReportText` is the
  report alone.
- `cross-session.jsonl`: a message from another Claude session (`origin.name` is that
  session's title, `origin.body` the text).

The app shows both as a notice with the text as markdown, never as the person's message.
