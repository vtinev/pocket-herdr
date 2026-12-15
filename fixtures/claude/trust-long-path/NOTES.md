# Claude trust prompt with a wrapped path

Captured 2026-12-15 with Claude Code 2.1.347 under hc (200x120), `hc read`, trailing
blanks trimmed. First run of `claude` in a fresh folder outside home, whose path is 221
characters:

`/tmp/pocket-trust/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb/cccccccccccccccccccccccccccccccccccccccccccccccccc/dddddddddddddddddddddddddddddddddddddddddddddddddd`

Claude wraps the path onto a second row (indented one space) and never shortens it. Answered
"No, exit": Claude printed that the folder isn't trusted and exited with code 1.
