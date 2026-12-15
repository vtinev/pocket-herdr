# Writing a mod

A mod adds your own page to pocket-herdr, and optionally a line on the home screen.
It is a folder on one of your machines with a `mod.json` and a program that prints
JSON. The program can be anything: Python, a shell script, a compiled binary.

`pocketd` lists the mods on a machine and runs them when the phone asks. Nothing runs
until you turn the mod on for that machine in **Settings → Mods**.

![A mod page with meters next to the Python script that draws it](images/pocket-herdr-mods.png)

## Your first mod in five minutes

This one shows how full the root disk is.

**1. Make the folder** on the machine (the one you added in the app):

```bash
mkdir -p ~/.config/pocket-herdr/mods/disk
cd ~/.config/pocket-herdr/mods/disk
```

**2. Describe it** in `mod.json`:

```json
{
  "name": "disk",
  "title": "Disk",
  "version": "1.0.0",
  "collect": {"argv": ["python3", "./collect.py"], "timeout_s": 20},
  "places": ["page", "home_strip"]
}
```

**3. Write the program**, `collect.py`. It prints one JSON document and exits:

```python
import json, shutil

used, total, free = shutil.disk_usage("/")
pct = round(100 * used / total)
tone = "bad" if pct >= 90 else "warn" if pct >= 75 else "ok"

print(json.dumps({
    "strip": {"text": f"Disk {pct}% used", "tone": tone},
    "blocks": [
        {"type": "meter", "label": "Root disk", "value": pct, "max": 100},
        {"type": "stat", "label": "Free", "value": f"{free // 2**30} GiB"},
        {"type": "button", "label": "Refresh", "arg": "refresh"},
    ],
}))
```

**4. Check it** on the machine:

```bash
python3 collect.py                          # see what it prints
~/.pocket-herdr/bin/pocketd-* mod check .   # runs it the way the phone will
```

`mod check` prints `OK Disk 1.0.0`, or what is wrong, and exits non-zero on a
problem. (`pocketd` is installed by the app the first time it connects; the file
name ends in its version.)

**5. Turn it on.** In the app: **Settings → Mods**, find Disk under the machine and
switch it on. It gets its own page, and its line appears on the home screen.

That's it. Change `collect.py` and pull to refresh; there is nothing to restart.

## The folder

```
~/.config/pocket-herdr/mods/<name>/
  mod.json
  collect.py      (or any program)
```

`<name>` is a plain folder name: no `/`, not `.` or `..`.

## mod.json

| Key | Required | What it is |
|---|---|---|
| `name` | yes | The folder name. |
| `title` | yes | What the app shows. |
| `version` | yes | `1.2.3`. A bundled mod is replaced only by a higher bundled version. |
| `collect.argv` | yes | The program and its arguments, as a list. |
| `collect.timeout_s` | no | Seconds before it is stopped. Default 20, at most 60. |
| `places` | yes | `page` (its own page), `home_strip` (one line on the home screen) and/or `widget` (its own home-screen widget). |
| `icon` | no | One of the app's icon names (below). Shown on the home strip and in Settings; the puzzle when it is missing or unknown. |

Icon names: gauge, chart, bars, disk, cpu, server, cloud, network, battery, bolt, thermometer, clock, calendar, money, git, bug, test, rocket, shield, key, bell, mail, chat, list, box, book, terminal, robot, star, heart. They are a fixed set so a mod never sends pictures to the
phone; to add one, add it to `app/lib/ui/mods/mod_icon.dart` in a pull request.

About `argv`:

- It is a list, never a shell string. `["sh -c 'x'"]` is a program literally called
  `sh -c 'x'` and fails. Write `["sh", "-c", "x"]` if you need a shell.
- A first item starting with `./` is a file inside the mod folder.
- The program runs with the mod folder as its working directory and no stdin.
- Output is capped at 1 MiB.

## What the program prints

One JSON document on stdout: either an object `{"strip": {...}, "blocks": [...]}`, or
just an array of blocks. Anything on stderr is ignored unless the program fails.

### The home strip

```json
{"strip": {"text": "Claude 7-Day 82% used", "tone": "warn"}}
```

One short line on the home screen, shown only when `places` has `home_strip`. A
`warn` or `bad` strip draws attention; an `ok` one stays plain text. Keep it under
about 40 characters so it fits on one line.

### The home-screen widget

```json
{"widget": {"type": "rings", "unit": "used", "items": [
  {"label": "Claude", "logo": "claude", "value": 42, "max": 100},
  {"label": "Codex", "logo": "openai", "value": 81, "max": 100, "tone": "warn"}
]}}
```

Shown when `places` has `widget` and the person adds the **Mod** widget to their home
screen (Android asks which mod when there is more than one). `rings` draws a pill of
rings, each filled to `value` out of `max` (default 100), with its logo, percentage
and `unit` (what the percentage is) inside. Give up to six, most important first: the
pill shows as many as its width holds, so a narrow one shows the first few. Rings are white, and turn the attention colour from 90% (`tone: "bad"`
forces it). `logo` is one of `claude`, `openai`, `gemini`, `opencode`,
`antigravity`, `copilot`, `terminal` or an icon name (below); anything else shows the label's
first letter. Unknown widget types are skipped.

The widget is drawn when the home strips run and shows its time once it is older
than 15 minutes; a tap opens the mod's page.

#### Stat, list and meters

Three more layouts are drawn with the phone's own text, so they follow its font
size and TalkBack reads them:

```json
{"widget": {"type": "stat", "items": [
  {"label": "Root", "value": "26%", "tone": "warn"},
  {"label": "Free", "value": "694 GiB"}
]}}
```

| Type | Items | Shows |
|---|---|---|
| `stat` | Up to 3 `{label, value, tone?}`; `value` is text or a number. | Figures side by side, each value large over its label. |
| `list` | Up to 5 lines, each a string or `{text, tone?}`. | One line each, under the mod's title when the widget is tall enough. |
| `meters` | Up to 4 `{label, value, max?, tone?}` (`max` defaults to 100), and an optional `unit` for the whole widget. | A bar each, with its label and percentage (then `unit`). |

Items past the limit are dropped and an item of the wrong shape is skipped. A
narrow or short widget shows the first items that fit. `tone: "bad"`, and a meter
from 90%, draws in the attention colour; `muted` is grey; everything else is white.
An old reading is dimmed with its time, as for rings.

### Blocks

Every block is an object with a `type`. Unknown types are skipped, so a mod written
for a newer app still works on an older one.

| Type | Fields | Shows |
|---|---|---|
| `card` | `title`, `children`, `logo`? | A rounded card around other blocks; `logo` (a logo or icon name, as for widgets) shows before the title. |
| `row` | `children` | Blocks side by side. |
| `stat` | `label`, `value` | A small label over a big value. |
| `meter` | `label`, `value`, `max`, `resets_at`?, `note`?, `suffix`? | A bar with its percentage, then `suffix` (`used`, `left`) so it is clear what it counts. Warns from 75%, red from 90%. |
| `chart` | `series` | A small bar chart of numbers. |
| `list` | `items` | A bulleted list of strings. |
| `text` | `text`, `tone`? | A line of text. |
| `markdown` | `text` | Markdown: bold, code, links, lists. |
| `badge` | `text`, `tone`? | A small pill, like a plan name. |
| `button` | `label`, `arg` or `url` | `arg` runs the program again with that string as its last argument; `url` opens a link. |

`tone` is `muted`, `ok`, `warn` or `bad`. `resets_at` is Unix seconds.

```json
{"type": "card", "title": "Claude Code", "children": [
  {"type": "badge", "text": "Max", "tone": "ok"},
  {"type": "meter", "label": "5-Hour", "value": 42, "max": 100, "note": "Heading for 80% by reset"}
]}
```

### Buttons

A button with `"arg": "refresh"` runs `collect` again as `python3 ./collect.py refresh`
and shows the new output. Use it for refreshes or small actions on your own machine.
A button can never answer an agent: approving what agents do stays with the cards.

### When something goes wrong

If the program fails, times out, or prints something that is not JSON, the error shows
on the mod's own page with Try again. Nothing else in the app is affected.

## Tips

- **Be quick.** The home strip runs when a machine connects and then at most every five
  minutes. Cache slow lookups in a file next to the script.
- **Keep secrets on the machine.** The phone only ever sees what you print.
- **Test without the phone:** `python3 collect.py | python3 -m json.tool`.
- **Look at a real one:** [Plan Quotas](../pocketd/mods/plan-quotas/collect.py) reads
  Claude Code and Codex usage and shows meters, badges and a strip.

## Share your mod

Made something useful? Open a pull request adding it under `pocketd/mods/` (if it is
broadly useful and has no dependencies beyond Python's standard library), or link it
in a discussion so others can copy the folder. See [CONTRIBUTING.md](../CONTRIBUTING.md).
