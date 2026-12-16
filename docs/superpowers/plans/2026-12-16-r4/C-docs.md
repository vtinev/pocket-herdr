# C. Docs for release 4

- `docs/superpowers/plans/2026-12-14-mobile.md`: tick what was done; add the "Decisions
  taken while planning" from `README.md` here under a heading `Decided while building`.
- `docs/TODO.md` §3 or §4: `A confirmed "Task failed" alert: no agent's log gives a
  verified failure event yet; capture one (Codex turn_aborted, OpenCode model error) and
  map it in pocketd.`
- `docs/phone-test.md`: a new section `Release 4` with numbered steps and an empty result
  column, matching the file's format:
  1. Settings › Notifications: turn on errors; make an agent fail at the desk with the phone
     locked → alert says `<title> reported an error` and the machine, no error text.
  2. Turn-ended alert with the finished switch.
  3. Tap an alert for an agent that has since ended → the chat says so; nothing breaks.
  4. Share a link from Chrome into a running Claude chat (warm app): text in the draft, not sent.
  5. Share a screenshot from Photos with the app swiped away (cold): screen appears, pick a
     chat, photo attached, not sent.
  6. Share three files from Files at once; one over 8 MB → two attached, one named as not added.
  7. Share while a draft exists → `Add to your draft?`; Cancel keeps the draft untouched.
  8. Share → `New agent with this` → start → the share waits in the new chat's composer.
  9. Share while an approval sheet is open → the share screen waits until it closes.
  10. Widget taps still open the right chat; the shared source files are untouched.
- `README.md`: one line in the feature list: sharing into a chat from any app, and error
  alerts (off by default). Keep the README's tone.
- `docs/design.md`: one short paragraph under notifications (error / turn-ended alerts,
  baseline rules) and one under attachments (share receiver, limits, never sends).
