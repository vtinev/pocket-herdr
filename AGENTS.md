# PocketDevDesk

A phone app for supervising coding agents that run under herdr-core on your
own machines: one list of every agent, a native chat for each, safe answers in
seconds, then put the phone away.

**Who it is for:** a supervisor, not a pair-programmer. Their agents work on
their machines while they are elsewhere, with seconds of attention, one hand
and a flaky radio. Every time they pick up the phone they ask, in order:

1. Does anything need me?
2. Is everything alive and on track?
3. What did it do?
4. Steer it: correct, redirect, stop, start.
5. Can I trust it, and what this app shows?

**Product principles:**

1. Attention is the product: what needs the person is the loudest thing on any
   screen, and the only loud thing. Nothing moves at rest.
2. Bring the action to the information: answer from the list, the chat or the
   notification's target. Outcome first, process one tap down, raw detail deeper.
3. Safe by construction: nothing is approved silently, by default or on a
   timeout. The person sees the command they approve. A tap for cheap, Undo
   for slips, a hold for risky or irreversible, a confirm sheet with live data
   for bulk.
4. Honest about what the phone knows: stale shows as stale, a cached screen
   never answers anything, offline says offline, a failure says what happened
   and what to do.
5. Instant: feedback on pointer-down; paint the last known state at once.
6. One of each: one toast, one sheet, one photo viewer, one guard.
7. Never a dead end, never a silent loss: unavailable things stay, dimmed,
   with their reason; typed text survives failures.
8. Respect the battery and the radio: every timer, poll and subscription stops
   when nobody looks.

**Feel:** calm dark
surfaces, rounded cards, a pill composer, generous text, bottom tabs. Its own
colours, never Claude's.

## Rules that do real damage when forgotten

  - Never kill a process you did not start: no `pkill -f`, `killall` or name
    kills; keep the PID of what you spawn. The owner's machines run other
    work (training runs, agents, herdr-core itself).
  - Never probe a live herdr-core with mutating methods and empty params: an
    empty `terminal.run` really starts something. Use labelled scratch
    terminals and remove them afterwards.
  - Anything that reaches a remote shell is validated or quoted, with an
    injection test; prefer argv (`machine.exec`, `terminal.run`) over strings.
  - Tests never depend on the clock, the CPU or another test: no fixed sleeps,
    no stopwatch bounds; poll for conditions, await events, inject clocks.
  - Measure performance on a real phone (profile build, real touch); mark
    desktop-only numbers as such.
  - Network, crypto and decoding run off the UI isolate.
  - Agent log fixtures are captured from real agents, not written by hand.
  - Conventional Commits (`type(scope): summary`); they drive the changelog
    and versions (§7.9).
  - No em dash anywhere: app text, docs, commit messages, code comments. Use a
    regular hyphen (`-`). Captured fixtures stay as captured; code that must
    match an agent's em dash writes it as an escape (`\u2014`), never literally.

## Commits

Conventional Commits: `type(scope): summary`, imperative, lower case, no full
stop, about 70 characters. Types: `feat` (the person notices something new),
`fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci`, `chore`. They drive
the changelog and the version (release-please). Commits carry their human
author only: no `Co-Authored-By` or other trailer for AI tools.

## Commands

```bash
tool/check.sh [--quick]   # fmt, clippy, cargo test, flutter analyze, flutter test
```

- Design: `docs/design.md`. Contributing: `CONTRIBUTING.md`. Security: `SECURITY.md`.
- The phone ↔ pocketd protocol: `docs/wire.md`. Mods: `docs/MODS.md`.
- Answering prompts and typing safely (read before touching `ask/` or the answer,
  keys and send paths): `docs/answering.md`.
- What is left: `docs/TODO.md`. Next release and its plan: `docs/plans/`. Phone test
  before a release: `docs/phone-test.md`.
- Captured prompt screens and their keys: `fixtures/<agent>/prompts/NOTES.md`
  (capture new ones with `tool/capture-screen.sh`, a private tmux server and a
  scratch repo).
- AI features (summaries, project questions): the person's own CLI on the machine
  with its tools off, a model on the phone (Gemini Nano, or LiteRT-LM whose
  engine and models download on demand), or their own OpenAI-compatible endpoint:
  `app/lib/ui/ai/ai.dart`, `app/lib/data/services/ai_service.dart`.
