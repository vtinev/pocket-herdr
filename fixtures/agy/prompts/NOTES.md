# agy (Antigravity CLI 1.5.27) prompt captures

Captured with `agy -i "<prompt>"` in a fresh folder under hc (200x120). Paths scrubbed to /work/demo, account line to `demo user (plan)`. Frames are `hc read` output, trailing blanks trimmed. Messages sent with `hc send` show as `> <text>` (the `<hc from=..>` wrapper was removed).

Modes: shift+tab cycles `auto` -> `plan` -> default (no label). The first `agy` run starts in `auto` (edits and safe commands auto-approved, so `touch` ran with no prompt). Shell approval was captured in the default mode (no mode label in the footer).

## trust-folder (first run in a new folder)
Blocks before anything else. Header "Do you trust the contents of this project?", options `> Yes, I trust this folder` / `  No, exit`. Footer `↑/↓ Navigate · enter Confirm`. Keys: down/up moves `>`, enter confirms. After Yes the banner and `>` input appear.

## shell-command (default mode)
Block "Command / Requesting permission for: <cmd> / Run this command?" with four options:
1. Yes, run command; 2. Yes, and always allow in this conversation for commands that start with '<word>'; 3. Yes, and always allow for commands that start with '<word>' (Persist to settings.json); 4. No, cancel.
Footer `↑/↓ Navigate · tab Amend · ctrl+g edit/expand command` then `esc to cancel`. Cursor `>` on 1. Keys: up/down move, enter confirms. A digit key selects at once without enter (pressing 4 declined: "User declined the tool call", then "Interrupted · What should Antigravity CLI do instead?"). After Yes: `Ran <cmd>.` plus output, back to an empty `>` input.

## file-write
No approval screen appeared in default mode, for a new file in the workspace and for one outside it (`● Edited 1 file (x) (ctrl+o to expand)` and done). Not captured.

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
