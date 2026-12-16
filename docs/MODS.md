# Writing a mod

A mod adds your own page to PocketDevDesk, and optionally a line on the home screen.
It is a folder on one of your machines with a `mod.json` and a program that prints
JSON. The program can be anything: Python, a shell script, a compiled binary.

`pocketd` lists the mods on a machine and runs them when the phone asks. Nothing runs
until you turn the mod on for that machine in **Settings → Mods**.

**A mod is a program that runs as you on your machine.** It can read and change anything
you can. PocketDevDesk never runs one by itself: every mod arrives switched off, and runs only
after you switch it on for that machine. Read a mod's files (at least `mod.json` and the
program it names) before you switch it on, as you would any script from the internet.

![A mod page with meters next to the Python script that draws it](images/pocketdevdesk-mods.png)

## Your first mod in five minutes

This one shows how full the root disk is.

**1. Make the folder** on the machine (the one you added in the app):

```bash
mkdir -p ~/.config/pocketdevdesk/mods/disk
cd ~/.config/pocketdevdesk/mods/disk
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

total, used, free = shutil.disk_usage("/")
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
~/.pocketdevdesk/bin/pocketd-* mod check .   # runs it the way the phone will
```

`mod check` prints `OK Disk 1.0.0`, or what is wrong, and exits non-zero on a
problem. (`pocketd` is installed by the app the first time it connects; the file
name ends in its version.)

**5. Turn it on.** In the app: **Settings → Mods**, find Disk under the machine and
switch it on. It gets its own page, and its line appears on the home screen.

That's it. Change `collect.py` and pull to refresh; there is nothing to restart.

### Or start from a starter

```bash
~/.pocketdevdesk/bin/pocketd-* mod new my-mod
```

`mod new` writes `~/.config/pocketdevdesk/mods/my-mod/` with a `mod.json` and a `collect.py`
that already work (the Disk example above, with every place and one of each common block),
then prints the folder and the two commands to try it. It refuses a name that is not a plain
folder name, and a folder that already exists.

## The folder

```
~/.config/pocketdevdesk/mods/<name>/
  mod.json
  collect.py      (or any program)
```

`<name>` is a plain folder name: no `/`, not `.` or `..`.

## mod.json

| Key | Required | What it is |
|---|---|---|
| `name` | yes | The folder name. A mod shared by git installs under this name, which must be 1 to 64 letters, digits, `-`, `_` or `.`, starting with a letter or digit. |
| `title` | yes | What the app shows. |
| `version` | yes | `1.2.3`. A bundled mod is replaced only by a higher bundled version. |
| `collect.argv` | yes | The program and its arguments, as a list. |
| `collect.timeout_s` | no | Seconds before it is stopped. Default 20, at most 60. |
| `places` | yes | `page` (its own page), `home_strip` (one line on the home screen), `widget` (its own home-screen widget) and/or `tab` (a button in the bottom bar that opens its page). Each is something the mod offers; the person turns each one on or off in Settings › Mods. |
| `options` | no | Settings the person changes on the phone (below). |
| `icon` | no | One of the app's icon names (below). Shown on the home strip and in Settings; the puzzle when it is missing or unknown. |

Icon names: gauge, chart, bars, disk, cpu, server, cloud, network, battery, bolt, thermometer, clock, calendar, money, git, bug, test, rocket, shield, key, bell, mail, chat, list, box, book, terminal, robot, star, heart. They are a fixed set so a mod never sends pictures to the
phone; to add one, add it to `app/lib/ui/mods/mod_icon.dart` in a pull request.

### Where it shows, and options

Turning a mod on in Settings › Mods shows its rows under it:

- **Line on the home screen** (when `places` has `home_strip`): on until the person
  turns it off. Off, the mod no longer runs for the home screen.
- **Button in the bottom bar** (when `places` has `tab`): off until the person turns it
  on. One mod at a time has it; choosing another replaces it.
- One row per option.

Options are declared in mod.json and reach your program as environment variables:

```json
"options": [
  {"key": "compact", "label": "Compact list", "type": "switch"},
  {"key": "unit", "label": "Unit", "type": "choice", "choices": ["mb", "gb"]},
  {"key": "root", "label": "Folder", "type": "text", "default": "~/Projects"}
]
```

| Field | What it is |
|---|---|
| `key` | `a-z`, `0-9` and `_`, at most 32. Your program reads `POCKETDEVDESK_OPT_<KEY>` (upper case), e.g. `POCKETDEVDESK_OPT_UNIT`. |
| `label` | What the phone shows. |
| `type` | `switch` (`true` or `false`), `choice` (one of `choices`) or `text` (one line, at most 200 characters). |
| `default` | Used until the person changes it. Empty: `false` for a switch, the first choice for a choice. |

Every declared option is always set, to the person's value or its default. pocketd
refuses a value the mod did not declare or does not accept, so your program can trust
the shape; a text option is still the person's text, so treat it as data, never as a
command. A mod.json with a bad option is listed with its error.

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

A mod with `widget` in `places` that prints no `widget` gets one made from its page:
the first `meter`, `stat` or `list` block (inside cards and rows too) decides the kind,
and every block of that kind fills it, in page order (a meter's `suffix` becomes the
unit).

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

## The gallery

Four mods come with pocketd. Install them from the app: **Settings → Mods**, then
**Add mods** under the machine. They need Python 3 (Git work also needs git), and use only
its standard library.

| Mod | Shows | Widget |
|---|---|---|
| Plan Quotas | Plan limits and usage of the coding agents on the machine. pocketd writes it by itself, as before, so it has no Install or Remove. | `rings` |
| Disk | How full the disks are (the example above). | `stat` |
| Git work | For each git repository one level under your project folders: the branch, uncommitted files and commits not pushed. It never fetches. | `list` |
| System load | Load against the number of cores, memory in use, temperatures and uptime. | `meters` |

Git work looks in `~/Projects`, `~/src`, `~/code`, `~/work` and `~/dev` (those that exist)
and shows at most 30 repositories. To choose the folders, put a `config.json` beside its
`collect.py`: `{"roots": ["~/Projects"]}`. Installing an update keeps that file.

Installing writes `~/.config/pocketdevdesk/mods/<name>/` and runs nothing; the mod arrives
switched off. When pocketd offers a newer version, the app shows **Update**. A gallery mod you
changed on the machine is shown as changed and left alone: move your copy away to get the
gallery's version again. **Remove** is a hold, and removes only an unchanged gallery copy.

## Add a mod from git

A mod someone shares as a git repository installs in two steps: fetch, read, then install.

**At the machine:**

```bash
~/.pocketdevdesk/bin/pocketd-* mod add https://github.com/someone/disk-mod
```

It prints what it fetched: the mod's title, version and name, where it came from, the commit,
the exact program line it will run once you switch it on, and every file with its size. Type
`y` and Enter to install; anything else installs nothing and deletes what was fetched.

**From the phone:** **Settings → Mods → Add mods** under the machine, then **Add from a git
URL**. Paste the URL and tap **Fetch**: the app shows the same facts. Hold **Install on
<machine>** to install. Nothing installs from a tap, or while the machine is unreachable.

What pocketd accepts and does:

- Only `https://<host>/<path>`, with letters, digits, `.`, `_`, `~`, `-` and `/`. No user
  name, port, query, `ssh://`, `git://` or `file://`. Private repositories that need a
  password are not supported.
- It runs `git clone` by argv, shallow, without tags or submodules, with hooks, templates,
  credential helpers and every transport but https switched off, for at most 60 seconds, into
  pocketd's private work folder beside the mods folder. Nothing from the repository runs, while fetching or
  installing.
- The fetched folder must hold a `mod.json` at the top with `name`, `title`, `version` and
  `collect.argv`, no symlinks, no submodules, at most 200 files and 5 MiB in all. Its `name`
  must be free on the machine.
- Installed, the mod's folder has a `.pocket-origin.json` with the URL, the commit and a
  digest of its files.

**Updating:** add the same URL again. pocketd shows the installed commit, the new one and the
files that changed. A mod you changed on the machine since it was installed is not updated: move
your copy away first.

**Every install and update arrives switched off.** The app keeps a mod's switch per version, so
a new version never runs because the old one was on: read it, then switch it on again.

## Tips

- **Be quick.** The home strip runs when a machine connects and then at most every five
  minutes. Cache slow lookups under `~/.cache/pocketdevdesk/<mod>/`, never in the mod folder: a changed folder looks edited and is no longer updated or removed.
- **Keep secrets on the machine.** The phone only ever sees what you print.
- **Test without the phone:** `python3 collect.py | python3 -m json.tool`.
- **Look at a real one:** [Plan Quotas](../pocketd/mods/plan-quotas/collect.py) reads
  Claude Code and Codex usage and shows meters, badges and a strip.

## Share your mod

Made something useful? Put it in a public git repository so others can add it by URL. The
repository is the mod folder itself, with `mod.json` at the top:

```
disk-mod/          (the repository)
  mod.json         "name" is the folder it installs as
  collect.py       (or any program; argv[0] "./collect.py" is a file in the folder)
  README.md        (optional; it is copied too)
```

No symlinks, no submodules, at most 200 files and 5 MiB. Tell people the URL, and that they
should read it before switching it on.

If it is broadly useful and needs nothing beyond Python's standard library, you can also open
a pull request adding it under `pocketd/mods/`. See [CONTRIBUTING.md](../CONTRIBUTING.md).
