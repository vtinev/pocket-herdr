# 28. Docs: starter, gallery, mods from git, and what a mod is

**Scope:** `docs/MODS.md`, `SECURITY.md`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §B6, first bullet. (The widget layouts
are documented by plan 13; this plan checks they are there and does not write them again.)

**Prerequisites:** plans 23 and 27 done, plan 10 (`pocketd mod new`), plan 13 (the widget layout docs)
and plan 14 (the gallery mods). Proof (must print `ok`):

```sh
grep -q 'ModCommand::Add { url }' pocketd/crates/pocketd/src/main.rs \
  && grep -q "key: const Key('git-install')" app/lib/ui/mods/gallery_page.dart \
  && grep -q 'ModCommand::New' pocketd/crates/pocketd/src/main.rs \
  && grep -q '#### Stat, list and meters' docs/MODS.md \
  && test -f pocketd/mods/disk/mod.json && test -f pocketd/mods/git-work/mod.json && test -f pocketd/mods/system-load/mod.json \
  && echo ok
```

If one of these is missing, stop and report which: the text below describes them as shipped.

## Rules

1. The text says plainly that a mod is a program that runs as you on your machine, and that you
   should read one before switching it on. It appears near the top of `docs/MODS.md` and in
   `SECURITY.md`.
2. Every fact below matches the code (and the Disk example's `shutil.disk_usage` order is fixed): `https://` only; clone flags; no symlinks, no submodules,
   at most 200 files and 5 MiB; `.pocket-origin.json` with `url`, `commit`, `digest`; `y` at the
   terminal; a hold in the app; off after install and after update; a mod changed on the machine
   is not updated. Do not add claims that are not in this plan.
3. Plain words, no marketing. Keep the existing sections; insert where each step says.

## Steps

- [x] 1. **What a mod is.** In `docs/MODS.md`, directly after the paragraph that ends
  ``until you turn the mod on for that machine in **Settings → Mods**.`` insert (one empty line
  before and after):

```markdown
**A mod is a program that runs as you on your machine.** It can read and change anything
you can. pocket-herdr never runs one by itself: every mod arrives switched off, and runs only
after you switch it on for that machine. Read a mod's files (at least `mod.json` and the
program it names) before you switch it on, as you would any script from the internet.
```

  Check: `grep -c 'A mod is a program that runs as you on your machine' docs/MODS.md` prints `1`.

- [x] 2. **Fix the Disk example.** `shutil.disk_usage` returns `(total, used, free)`; the example
  unpacks it in the wrong order. In `docs/MODS.md` replace the line

```python
used, total, free = shutil.disk_usage("/")
```

  with

```python
total, used, free = shutil.disk_usage("/")
```

  Check: `grep -c 'total, used, free = shutil.disk_usage' docs/MODS.md` prints `1` and
  `grep -c 'used, total, free' docs/MODS.md` prints `0`. (Plan 10's starter has its own copy of
  this script; not this plan's file.)

- [x] 3. **The starter.** Directly after the line
  ``That's it. Change `collect.py` and pull to refresh; there is nothing to restart.`` insert
  (one empty line before and after):

````markdown
### Or start from a starter

```bash
~/.pocket-herdr/bin/pocketd-* mod new my-mod
```

`mod new` writes `~/.config/pocket-herdr/mods/my-mod/` with a `mod.json` and a `collect.py`
that already work (the Disk example above, with every place and one of each common block),
then prints the folder and the two commands to try it. It refuses a name that is not a plain
folder name, and a folder that already exists.
````

  Check: `grep -c '^### Or start from a starter$' docs/MODS.md` prints `1`.

- [x] 4. **The `name` row.** In the `mod.json` table replace the row

```markdown
| `name` | yes | The folder name. |
```

  with

```markdown
| `name` | yes | The folder name. A mod shared by git installs under this name, which must be 1 to 64 letters, digits, `-`, `_` or `.`, starting with a letter or digit. |
```

  Check: `grep -c 'A mod shared by git installs under this name' docs/MODS.md` prints `1`.

- [x] 5. **Gallery and git.** Directly above the line `## Tips` insert (one empty line after):

````markdown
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

Installing writes `~/.config/pocket-herdr/mods/<name>/` and runs nothing; the mod arrives
switched off. When pocketd offers a newer version, the app shows **Update**. A gallery mod you
changed on the machine is shown as changed and left alone: move your copy away to get the
gallery's version again. **Remove** is a hold, and removes only an unchanged gallery copy.

## Add a mod from git

A mod someone shares as a git repository installs in two steps: fetch, read, then install.

**At the machine:**

```bash
~/.pocket-herdr/bin/pocketd-* mod add https://github.com/someone/disk-mod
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

````

  Check: `grep -c '^## Add a mod from git$' docs/MODS.md` and `grep -c '^## The gallery$' docs/MODS.md` each print `1`.

- [x] 6. **Sharing.** Replace the whole `## Share your mod` section (the heading and the paragraph
  under it, to the end of the file):

```markdown
## Share your mod

Made something useful? Open a pull request adding it under `pocketd/mods/` (if it is
broadly useful and has no dependencies beyond Python's standard library), or link it
in a discussion so others can copy the folder. See [CONTRIBUTING.md](../CONTRIBUTING.md).
```

  with

````markdown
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
````

  Check: `grep -c 'Put it in a public git repository' docs/MODS.md` prints `1`.

- [x] 7. **SECURITY.md.** Replace the bullet

```markdown
- **Mods run only when turned on,** per machine, from folders you put there. A mod
  button can never answer an agent.
```

  with

```markdown
- **Mods are programs that run as you.** A mod runs only after you switch it on, per
  machine, and a mod button can never answer an agent. Mods come from folders you put
  there, the gallery that ships with pocketd, or a git URL (`pocketd mod add <url>` at the
  machine, or pasted in the app). From git, pocketd accepts only `https://` URLs, runs git by
  argv with hooks, templates, credential helpers and every other transport switched off, runs
  nothing from the repository, and checks the folder (no symlinks or submodules, at most 200
  files and 5 MiB) before installing it. The phone sends only the URL; you see the exact
  program line and the files before a hold installs it. Every install or update arrives
  switched off, so a new version never runs because the old one was on. Read a mod before
  you switch it on.
```

  Check: `grep -c 'Mods are programs that run as you' SECURITY.md` prints `1`.

## Final check

```sh
set -e
test "$(grep -c 'A mod is a program that runs as you on your machine' docs/MODS.md)" = 1
test "$(grep -c '^### Or start from a starter$' docs/MODS.md)" = 1
test "$(grep -c '^## The gallery$' docs/MODS.md)" = 1
test "$(grep -c '^## Add a mod from git$' docs/MODS.md)" = 1
test "$(grep -c '^## Share your mod$' docs/MODS.md)" = 1
grep -q 'mod add https://github.com/someone/disk-mod' docs/MODS.md
grep -q '.pocket-origin.json' docs/MODS.md
grep -q 'at most 200 files and 5 MiB' docs/MODS.md
grep -q '`y` and Enter to install' docs/MODS.md
grep -q '#### Stat, list and meters' docs/MODS.md
grep -q 'Mods are programs that run as you' SECURITY.md
grep -q 'total, used, free = shutil.disk_usage' docs/MODS.md
! grep -q 'used, total, free' docs/MODS.md
! grep -q 'Mods run only when turned on' SECURITY.md
# Code fences are balanced (an odd count means a broken block).
test $(( $(grep -c '^```' docs/MODS.md) % 2 )) = 0
echo "plan 28 ok"
```
