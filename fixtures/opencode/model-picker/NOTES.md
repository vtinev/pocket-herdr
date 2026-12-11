# OpenCode model picker

Captured 2026-12-11, OpenCode 1.19.6, in a scratch folder (`hc read`).

- `00-typed.txt`: `/models` typed in the input (the `┃` block above `╹`), the command
  popup above it.
- `01-picker.txt`: entered: "Select model", a search line, then models under provider
  headings (which plain text cannot tell from models), `●` on the current one. The
  selected row is shown by colour only.
- `02-filtered.txt`: `qwen3.8` typed: only matching rows are left, provider on the right.
- `03-switched.txt`: Enter: the picker closed. OpenCode's own recent-models file
  (`~/.local/state/opencode/model.json`) changes, as when picked at the desk.
- `models-verbose.txt`: `opencode models --verbose`: `provider/model` lines, each with
  its JSON (`name` is what the picker shows).
