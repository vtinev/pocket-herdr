# Writing a mod

A mod is a folder on a machine. The phone shows what it prints. pocketd lists mods and
runs them; nothing runs until the person turns the mod on for that machine in Settings.

## The folder

```
~/.config/pocket-herdr/mods/<name>/
  mod.json
  collect.py      (any program: Python, a binary, a script with a shebang)
```

`<name>` is a plain folder name (no `/`, not `.` or `..`).

## mod.json

```json
{"name": "disk", "title": "Disk", "icon": "disk", "version": "1.0.0",
 "collect": {"argv": ["python3", "./collect.py"], "timeout_s": 20},
 "places": ["page", "home_strip"]}
```

- `argv` is a list, never a shell string: `["sh -c 'x'"]` is a program called `sh -c 'x'`
  and fails. A first item starting with `./` is inside the mod folder. The program runs
  with the mod folder as its working directory and no stdin.
- `timeout_s` defaults to 20 and is capped at 60. Output is capped at 1 MiB.
- `places`: `page` (its own page) and/or `home_strip` (one line on the home screen).
- `version` is `1.2.3`. A bundled mod is rewritten only when the bundled version is higher.

## What collect prints

One JSON document on stdout: an object `{"strip": {...}, "blocks": [...]}`, or just an
array of blocks. Blocks are objects with a `type`. Unknown types are skipped.
`tone` is `muted`, `ok`, `warn` or `bad`.

```json
{"type": "card",     "title": "Claude Code", "children": [ ...blocks ]}
{"type": "row",      "children": [ ...blocks ]}
{"type": "stat",     "label": "Credits left", "value": "$12.40"}
{"type": "meter",    "label": "5-Hour", "value": 42, "max": 100, "resets_at": 1790000000, "note": "Heading for 80% by reset"}
{"type": "chart",    "series": [1, 3, 2, 5]}
{"type": "list",     "items": ["one", "two"]}
{"type": "text",     "text": "Signed out", "tone": "bad"}
{"type": "markdown", "text": "**bold** and `code`"}
{"type": "badge",    "text": "Pro", "tone": "ok"}
{"type": "button",   "label": "Refresh", "arg": "refresh"}
{"type": "button",   "label": "Open usage", "url": "https://example.com/usage"}
{"type": "strip",    "text": "Claude 7-Day 82% used", "tone": "warn"}
```

`resets_at` is Unix seconds. A button with `arg` runs `collect` again with that string
added as the last argument. A button can never answer an agent.

If the program fails, times out or prints something that is not JSON, the error shows in
the mod's own space and nothing else is affected.

## Check it

```
pocketd mod check ~/.config/pocket-herdr/mods/disk
```

Runs `collect` once and prints `OK` or the problem. It exits non-zero on a problem.

## A whole mod

`mod.json` as above, and `collect.py`:

```python
import json, shutil

used, total, free = shutil.disk_usage("/")
pct = round(100 * used / total)
tone = "bad" if pct >= 90 else "warn" if pct >= 75 else "ok"
blocks = [{"type": "meter", "label": "Root disk", "value": pct, "max": 100},
          {"type": "stat", "label": "Free", "value": f"{free // 2**30} GiB"},
          {"type": "button", "label": "Refresh", "arg": "refresh"}]
print(json.dumps({"strip": {"text": f"Disk {pct}% used", "tone": tone}, "blocks": blocks}))
```
