# agy (Antigravity CLI 1.5.27) prompt captures

Capture new screens by hand with `tool/capture-screen.sh agy <case>` (private tmux, scratch repo, scrubbed `snap`).

Captured with `agy -i "<prompt>"` in a fresh folder under hc (200x120). Paths scrubbed to /work/demo, account line to `demo user (plan)`. Frames are `hc read` output, trailing blanks trimmed. Messages sent with `hc send` show as `> <text>` (the `<hc from=..>` wrapper was removed).

Modes: shift+tab cycles `auto` -> `plan` -> default (no label). The first `agy` run starts in `auto` (edits and safe commands auto-approved, so `touch` ran with no prompt). Shell approval was captured in the default mode (no mode label in the footer).

## trust-folder (first run in a new folder)
Blocks before anything else. Header "Do you trust the contents of this project?", options `> Yes, I trust this folder` / `  No, exit`. Footer `↑/↓ Navigate · enter Confirm`. Keys: down/up moves `>`, enter confirms. After Yes the banner and `>` input appear.

## shell-command (default mode)
Block "Command / Requesting permission for: <cmd> / Run this command?" with four options:
1. Yes, run command; 2. Yes, and always allow in this conversation for commands that start with '<word>'; 3. Yes, and always allow for commands that start with '<word>' (Persist to settings.json); 4. No, cancel.
Footer `↑/↓ Navigate · tab Amend · ctrl+g edit/expand command` then `esc to cancel`. Cursor `>` on 1. Keys: up/down move, enter confirms. A digit key selects at once without enter (pressing 4 declined: "User declined the tool call", then "Interrupted · What should Antigravity CLI do instead?"). After Yes: `Ran <cmd>.` plus output, back to an empty `>` input.

## file-write
No approval screen appeared in default mode, for a new file in the workspace and for one outside it (`● Edited 1 file (x) (ctrl+o to expand)` and done); again on 1.5.32. Captured with an ask rule, see file-write below.

## question-single (built-in question tool)
`? <title>` then block `Question` / `Question 1/1: <text>` with `> 1. Red / 2. Green / 3. Blue / 4. Write-in...`. Footer `↑/↓ Navigate · enter Select · esc Skip` then `esc to cancel`. Keys: up/down, enter. After: `? <title>` / `> Red` and the model's reply.

## question-multi (same tool, multi-select)
Same block with checkboxes `> 1. [ ] cheese`, `[x]` when ticked. Footer `↑/↓ Navigate · space Toggle · enter Submit · esc Skip`. Keys: space toggles the row under `>`, enter submits. Only cheese was ticked; after: `> cheese`.

## plan-text-only
In auto mode a "plan for approval" request wrote implementation_plan.md and printed "Review it with /artifact and reply to approve ..." with a footer `1 artifact · /artifact to review`. No blocking screen; approval is a normal text reply.

## trust-long-path (captured 2026-12-15, agy 1.5.30, 200x120)
The trust prompt for a folder whose path (221 characters) is wider than the terminal:
`/tmp/pocket-trust/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb/cccccccccccccccccccccccccccccccccccccccccccccccccc/dddddddddddddddddddddddddddddddddddddddddddddddddd`.
agy word-wraps it onto three rows and breaks after the hyphen (`/tmp/pocket-` then `trust/...`),
so joining the rows with nothing between them gives the path back. No ellipsis. Answered No, exit: agy exited.

## file-write (captured 2026-12-16, agy 1.5.32, tmux 200x50)
Default mode still writes without asking; it asks only with an ask rule, here for the session only: `agy --settings '{"permissions":{"ask":["write_file(*)"]}}'` (never saved), then shift+tab twice to the default mode. Prompt "Create a file hello.txt containing the line hi. Nothing else." Screen: `● Edited 1 file (hello.txt)`, title `Create file` over a `────` rule, `/work/demo/hello.txt  +1`, the diff `  1  +  hi`, `Allow creation of this file?`, `> 1. Yes, allow creation` / `  2. No, deny creation`, footer `  ↑/↓ Navigate · f full diff` (with the cursor on 2: `↑/↓ Navigate · tab Amend · f full diff`) then `esc to cancel`. No "always" row. Enter on Yes wrote the file (`03-after-yes`). "Append the line bye to hello.txt" made the same "Create file" screen with `+  bye` (`04-second-write`, the model rewrote the file); down+enter on No: `User declined the tool call`, `Interrupted · What should Antigravity CLI do instead?` (`05-after-no`). An edit of an existing file with another wording was not seen.

## question-two (captured 2026-12-16, agy 1.5.32)
"Call your question tool once, with two questions in that one call: colour (red, green) and fruit (apple, pear)." Prints `? colour` / `? fruit`, then the block for one question at a time: `Question 1/2: colour`, `> 1. red / 2. green / 3. Write-in...`, footer `↑/↓ Navigate · → Next · enter Select · esc Skip`. Enter on a row answers it and shows `Question 2/2: fruit` with footer `↑/↓ Navigate · ← Back · enter Submit All · esc Skip`. Left goes back to question 1 with its answer marked `> 1. ✓ red` (`04-back-to-first`); Right returns (`05-forward-again`). Enter on pear submitted both: `? colour` / `> red` / `? fruit` / `> pear` and the reply (`07-after-submit`).
