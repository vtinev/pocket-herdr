# Codex model picker

Captured 2026-12-11, codex-cli 0.175.0, in a scratch folder (`hc read`).

- `00-typing.txt`, `00-typed.txt` (codex-cli 0.177.1, 2026-12-13): `/mod` and `/model`
  typed. It suggests `› /model  choose what model…` above its input as soon as `/mod`
  is in, so the suggestion is no proof that the whole command arrived.
- `01-model.txt`: `/model` entered: "Select Model and Effort", numbered rows, `›` on the
  selected row, "(current)" after the current model.
- `02-effort.txt`: Enter on the current model: "Select Reasoning Level for GPT-6.2-Astra",
  its current level selected. Footer: "enter default · s session · esc back".
- `03-effort-other.txt`: Up, then Enter on GPT-6.2-Sol: its default level selected.
- `04-switched.txt`: `s`: "Model changed to gpt-6.2-sol low for this session only".
  `~/.codex/config.toml` unchanged.
