# Answering prompts and typing from the phone

How pocketd answers an agent's prompt and types into its terminal without ever
approving something the person did not see. Read this before changing
`pocketd/crates/agents/src/ask/` or the answer, keys and send paths in
`pocketd/crates/pocketd/src/serve.rs`.

## The prompt

- **The screen decides the kind.** pocketd parses the prompt from `terminal.read`
  (`ask/claude.rs`, `ask/codex.rs`, `ask/agy.rs`). hc's `status.kind` may raise
  it to permission or auth, never lower it. Why: hc once reported a Claude
  permission as `question`, which removed its hold.
- **Strict match.** A prompt parses only with its footer as the last line, its
  rows consecutive and its header in place, so prompt-looking text inside tool
  output is never a prompt. Every parser has a negative test made from a quoted
  prompt.
- **The ask id** is a 16-char hash of the prompt box, ignoring the cursor, ticks
  and footer. An answer carries the id; pocketd re-reads and refuses when the
  prompt on screen has another id.
- **Holds.** Risk comes from the command (`ask/risk.rs`). A risky command, a
  folder-trust Yes and any "always…" choice need a hold on every card. Bulk
  "Allow all" takes only normal-risk permission asks whose primary choice needs
  no hold, never questions.
- **Not offered:** "Type something else", "Write-in…" and "Other" rows, and any
  screen the phone cannot read safely. They show "Answer it at the desk". A
  needs-you agent with no readable prompt says "Needs you - open it to answer".

## Answering

- Keys go one step at a time: each arrow or Space is confirmed by a re-read
  (`wait_for_cursor`, at most 5 reads 400 ms apart), and Enter is pressed only
  with the cursor on the chosen row. This holds for approvals too (Claude's,
  Codex's, agy's) and for trust screens. Hotkeys that select at once, Claude's
  digits and Codex's letters (`y`, `p`, `a`), are not used. Esc is used only
  where it means No wherever the cursor is (a trust screen's "No, exit",
  Codex's `(esc)` row).
- **Multi-select:** pocketd toggles only the rows that differ from the screen
  and presses Enter (on Submit, or on a ticked row for agy) only when a read
  shows exactly the requested set. A ticked row the phone did not offer refuses
  the answer before any key.
- **Tabs** (Claude, several questions in one call): each tab is answered on its
  own; after an answer pocketd re-reads until the next tab shows and pushes it.
  A multi-select tab ends with "Next" where Submit would be, and its tab gets its
  ✔ at the first tick, before Next: the ask id ignores tab marks.
- **Once only.** A prompt is marked answered before its Enter. A failed Enter
  send keeps the mark and the earlier arrow presses are settled (two equal
  reads) before any retry, so a second Enter can never land on the next prompt.

## Typing (composer, screen keyboard)

Every `agent.keys` and `agent.send` to an agent terminal (shells excepted):

1. Reads hc status and the screen fresh, never from the cache; an hc error
   refuses ("Couldn't check the screen - not sent").
2. A readable prompt refuses ("Answer it from its card"), so typing can never
   skip a card's hold.
3. A needs-you agent with an unreadable prompt takes keys only with the
   `screen_hash` of the screen the phone showed (16 hex of the last 12 non-blank
   lines), and refuses lines ("Use the keys for this prompt"). An agent whose
   phase is not known (a tmux pane has no status) takes keys sent with a
   `screen_hash` only while that is still the screen.
4. Bytes are typed through a short framed attach at the terminal's own size,
   and the attach ends only after hc has answered a request sent after them:
   on a busy terminal hc drops typed bytes it has not handled when the client
   hangs up. A line is pasted raw (control characters except tab and newline removed),
   the paste is awaited in the input (at most 10 reads, ~1 s: inside the `────`
   box when there is one, else on the last rows), steps 1–3 run again, then a
   separate Enter. A paste that never shows there gets no Enter ("The text never
   showed in the agent's input - not sent", paste cleared, text kept): the keys
   may have gone into a dialog the phone cannot read. Claude's placeholders for
   an image path (`[Image #`) and a collapsed paste (`[Pasted text #1 +12 lines]`,
   or `[Pasted text #2]` for one long line; captured from 2.1.348), and OpenCode's paste summary (`[Pasted ~4 lines]`, for 3+ lines or
   over 150 characters, from its 1.19.6 source) count as shown, but only a new one: markers already in the box
   before the paste are an earlier paste's. Never `terminal.send`: it can wait up to 60 s for a desk draft
   before its Enter.
5. After Enter pocketd confirms from the agent's own log: the log it will write
   to is known before the paste (for Claude the running session's, from
   `~/.claude/sessions/<pid>.json`, even before its first line), and the user
   message must appear after the offset it had (same words; spacing, Claude's
   `<pasted_content>` wrapper and photo paths ignored), within about 5 s. A
   screen showing it queued behind the turn (`Queued · ctrl+enter to send now`)
   counts too. Still in its row a second later and not in the log: one more
   guarded Enter. Without a log, the text leaving its row confirms it (750 ms).
   With a log, only the log (or the queued marker) confirms it: the text gone
   from its row but never in the log is unsure, because the paste may never
   have landed. Neither: "Couldn't tell if it was sent - check the screen". A refusal before
   any Enter clears the paste with Ctrl-U once per line plus two; after an
   Enter nothing is ever cleared.
6. `agent.send` answers `{"sent": "seen" | "queued" | "trusted", "log_offset",
   "log_file"}`; an unsure error carries the same two in its `data`. The queued
   marker counts only on the row right after the message's last line, above the
   box, with the message gone from the box.
   "Send again" sends `retry: true`, `since` and `since_file`: the first answer's
   offset and file, or, when no answer came (a dropped link), the chat's own
   cursor taken before the first try. pocketd then types nothing if the log has
   the message or it shows queued, and presses only Enter if it is still in the
   box. With a log but no usable `since` (none, another file, past the end) it
   types nothing and answers "Couldn't tell": "Send again" can never make a
   duplicate. A retry that fails stays unsure on the phone; it never goes back
   to the composer.

## Error codes (pocketd → phone)

| Code | Name | Phone shows |
| --- | --- | --- |
| -32020 | PROMPT_CHANGED | the card is replaced by what is on screen |
| -32021 | NO_PROMPT | the prompt is gone (answered at the desk) |
| -32022 | UNCONFIRMED | "look again" / "check the screen"; the card and text stay |
| -32023 | SCREEN_CHANGED | "The screen changed - look again" |
| -32024 | PROMPT_SHOWING | "Answer it from its card" |

## Facts from real agents

Captured screens and their keys are in `fixtures/<agent>/` (each prompt folder
has a `NOTES.md`). Measured on scratch terminals, 2026-12-09:

- Claude 2.1.341 lower-cased its footers mid-week; footer matching is
  case-insensitive. The ticked box is `[✔]`.
- agy: Enter on any option row submits the ticked set unchanged; an empty submit
  is accepted; Enter on the Write-in row opens a text field. agy never shortens a
  command (3,400 chars wrapped whole); a command taller than the read window is
  not parsed, so it gets no card.
- Captured 2026-12-16 (`tool/capture-screen.sh`): Codex 0.177.4's folder trust
  (`› 1. Trust and continue` / `2. Back to Agent Command Center`, footer
  `enter continue · esc back · ^c quit`) is a high-risk choice like Claude's and
  agy's, its Trust held. agy 1.5.32 asks before a file write only with an ask rule
  (`permissions.ask: ["write_file(*)"]`): "Allow creation of this file?" with
  Yes/No, the path as the command. agy asks several questions one at a time
  (`Question 1/2`, `→ Next`, last `enter Submit All`); each is a card of its own,
  the next pushed after the answer (as Claude's tabs). Claude collapses a paste of
  12 lines or one 1,500-char line; 3 short lines stay as text.
- Codex parks a question as a strip ("shift+← to answer"); hc's `terminal.keys`
  accepts `shift+left`. Codex has no multi-select tool. Its approvals need its
  footer as the last line.
- Sends: one-line, three-line and 1,470-char messages arrived as one message
  with nothing left behind on Claude, Codex and agy; a message sent while an
  agent works is queued by the agent. Codex once lost the Enter of a send a few
  seconds after its splash (1 of 6); it did not happen again. Ctrl-U clears one
  line per press on all three.

## Not verified

- On a real phone: everything above.
- The second Enter and the "Couldn't tell" path on a real agent.
- agy: an edit of an existing file (its wording may differ from "creation"), a
  diff taller than the read window (no card), a multi-select inside a
  several-question call (shown, answered at the desk).
- Pastes under 4 chars: their Enter is trusted, not confirmed.
