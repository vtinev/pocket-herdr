# Claude sends: screens and log timing

Prompt and input screens can be captured by hand with `tool/capture-screen.sh claude <case>`.

Captured 2026-12-10 from Claude Code 2.1.341 on a labelled scratch terminal in
`~/ph-test/c`, typed the way pocketd types: a bracketed paste through a framed
attach, then a separate `\r`. Tool: the owner's scratchpad `sendcap.py` (not kept).

| Case | Message | Paste → Enter | User line in the log after Enter |
| --- | --- | --- | --- |
| a | 3 lines, 57 chars | 5 ms | 260 ms |
| b | 1 line, 1,501 chars | 6 ms | 144 ms |
| c | ends in two image paths | 4 ms | 144 ms |
| d | sent while Claude works (queued) | 4 ms | 4,800 ms (when the turn ended) |
| e | 2 lines, into a resumed 7 MB session | 3 ms | 174 ms |

- Every message arrived once and whole. None of the five cases would have made
  today's screen check say "couldn't tell": the text left its row within 150 ms.
  The owner's duplicates are therefore not explained by slow redraws; the send
  path is made duplicate-proof instead (confirm from the log, retry never
  re-pastes text the log already has or the box still holds).
- A long paste is written to the log wrapped as
  `\n\n<pasted_content id="…">\n…\n</pasted_content id="…">` (`user-lines.jsonl`,
  second line): matching must strip that wrapper.
- Image paths stayed as text in the log (1×1 PNGs; real photos may differ).
- A message sent while Claude works shows above the box as `❯ <text>` with
  `⎿  Queued · ctrl+enter to send now` under it (`queued.txt`), and reaches the
  log only when the turn ends.
- Text waiting in the box before Enter: `in-box.txt`. The box after a send: `after-enter.txt`.
- `claude --resume <id>` keeps the same session id and log file.

## queued-mid-turn.jsonl

Captured 2026-12-10 (Claude Code 2.1.341, `~/ph-test/claude1`): a message sent
from the phone while a 25 s Bash loop ran. Claude moved the command to the
background and took the message inside the running turn ("absorbed_mid_turn").
The log has no user line for it: only `queue-operation` records and this
`attachment` record of type `queued_command`, whose `prompt` is the text.

## collapsed-paste (captured 2026-12-16, Claude Code 2.1.348, tmux 200x50)
Bracketed pastes (`tmux load-buffer` + `paste-buffer -p`) into the empty box, never submitted (Ctrl-C to quit). 12 lines of 40 chars: the box shows `❯ [Pasted text #1 +12 lines]` and `paste again to expand` under it (`collapsed-paste.txt`). Then a space and one 1,500-char line: `[Pasted text #1 +12 lines] [Pasted text #2]` (no line count; `collapsed-paste-second.txt`). Then a space and `a\nb\nc`: shown as text, not collapsed (`paste-three-lines-not-collapsed.txt`). `.ansi` files are `capture-pane -e`.
