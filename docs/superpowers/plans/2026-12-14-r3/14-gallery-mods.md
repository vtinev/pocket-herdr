# 14: Three gallery mods: Disk, Git work, System load

Release plan: `docs/superpowers/plans/2026-12-14-previews-gallery.md` §B3, first two checkboxes (the mods and their tests). Names from `00-contracts.md` (Gallery mods: folders `pocketd/mods/plan-quotas`, `disk`, `git-work`, `system-load`).

**Scope:** `pocketd/mods/disk/mod.json`, `pocketd/mods/disk/collect.py`, `pocketd/mods/git-work/mod.json`, `pocketd/mods/git-work/collect.py`, `pocketd/mods/system-load/mod.json`, `pocketd/mods/system-load/collect.py` (all new), `pocketd/crates/pocketd/tests/mods.rs`. Do not touch anything else (not `pocketd/mods/plan-quotas`). Do not commit.

## Prerequisites

Plan 10 (its test helper `fn pocketd(home, args)` in `tests/mods.rs` is used here). Proof (prints `ok`):

```sh
grep -q 'fn pocketd(home: &Path, args: &\[&str\]) -> std::process::Output' pocketd/crates/pocketd/tests/mods.rs && echo ok
```

## Rules

1. Python standard library only. Each prints ONE JSON document and exits 0; each has a page (`blocks`), a home strip (`strip`) and a widget, and `places` `["page", "home_strip", "widget"]`. A button's `arg` (`refresh`) may arrive as the last argument and is ignored.
2. Disk: the root disk, and home when it is on another device. Meter and free/size per disk; strip `Disk <worst>% used` with tone `ok` below 75, `warn` from 75, `bad` from 90; widget `stat` with at most 3 items (`Root` %, `Free`, `Home` %).
3. Git work:
   - Roots come from `config.json` beside the script (`{"roots": ["~/Projects"]}`); with no such file, the ones that exist among `~/Projects`, `~/src`, `~/code`, `~/work`, `~/dev`. A broken `config.json` prints one `bad` text saying what is wrong.
   - A repository is a folder one level under a root, not starting with `.`, holding `.git`. Sorted by name, at most 30 (then a muted line `Showing the first 30 of N repositories.`).
   - For each: `git -C <repo> status --porcelain=v2 --branch` by argv (a list, never a shell string), stdin closed, 5 s timeout, with `GIT_OPTIONAL_LOCKS=0`. It never fetches. Counted as uncommitted: lines starting `1 `, `2 `, `u `, `? `. Not pushed: the `+N` of `# branch.ab`. No `# branch.ab` line means no upstream: shown as `(branch, no upstream)`, not counted.
   - A repository with work gets a card titled with its folder name and the text `<branch> · <N> uncommitted · <M> not pushed` (only the parts that are not zero), tone `warn`. Clean ones are listed in one card titled `Clean` as `name (branch)`.
   - Strip: `<n> repo(s) with work not pushed` (`warn`), or `All <k> repos pushed` (`ok`). Widget `list`: `name: N uncommitted, M not pushed` per repository with work (at most 5), or the strip text.
   - No repository: one muted message. `git` missing: one `bad` message `git is not installed on this machine.`
4. System load: reads `$POCKET_PROC_ROOT` (default `/proc`; the same variable pocketd's own tests use). Without `<proc>/loadavg` it prints ONLY a JSON list with one muted text block naming `/proc`. Otherwise: 1-minute load per core, memory in use from `MemTotal` − `MemAvailable`, uptime, temperatures from `/sys/class/thermal/thermal_zone*` (0–150 °C only). Strip `Load <l1> on <cores> cores · memory <m>%`, tone `warn` when load per core ≥ 1 or memory ≥ 90, else `ok`. Widget `meters`: `Load` (value load, max cores), `Memory` (max 100), and `Hottest` when there is a temperature.
5. Tests check shape, never machine values, except Git work, which runs against repositories the test makes.

## Steps

- [ ] 1. Add the tests. At the END of `pocketd/crates/pocketd/tests/mods.rs` (after plan 10's `mod_new_refuses_a_bad_name_and_writes_nothing`), append exactly:

```rust
/// The gallery mods' source folders, `pocketd/mods/<id>`.
fn gallery_src(id: &str) -> std::path::PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../mods")
        .join(id)
}

/// Runs a gallery mod's collect.py with HOME at `home`, and parses what it prints.
fn run_collect(id: &str, home: &Path, env: &[(&str, &str)]) -> Value {
    let out = std::process::Command::new("python3")
        .arg(gallery_src(id).join("collect.py"))
        .env("HOME", home)
        .envs(env.iter().copied())
        .output()
        .expect("python3");
    assert!(
        out.status.success(),
        "{id}: {}",
        String::from_utf8_lossy(&out.stderr)
    );
    serde_json::from_slice(&out.stdout).unwrap_or_else(|e| panic!("{id}: {e}"))
}

#[test]
fn the_gallery_mods_pass_mod_check() {
    // Plan Quotas is left out: it looks for every agent installed on this machine.
    let home = tempfile::tempdir().unwrap();
    for id in ["disk", "git-work", "system-load"] {
        let dir = gallery_src(id);
        let out = pocketd(home.path(), &["mod", "check", dir.to_str().unwrap()]);
        assert!(
            out.status.success(),
            "{id}: {}",
            String::from_utf8_lossy(&out.stderr)
        );
        assert!(String::from_utf8_lossy(&out.stdout).starts_with("OK "));
        let m: Value =
            serde_json::from_str(&fs::read_to_string(dir.join("mod.json")).unwrap()).unwrap();
        assert_eq!(m["name"], id);
        assert_eq!(m["places"], json!(["page", "home_strip", "widget"]), "{id}");
    }
}

#[test]
fn disk_prints_a_strip_blocks_and_a_stat_widget() {
    let home = tempfile::tempdir().unwrap();
    let v = run_collect("disk", home.path(), &[]);
    assert!(v["strip"]["text"].as_str().unwrap().starts_with("Disk "));
    assert!(!v["blocks"].as_array().unwrap().is_empty());
    assert_eq!(v["widget"]["type"], "stat");
    let items = v["widget"]["items"].as_array().unwrap();
    assert!((1..=3).contains(&items.len()), "{v}");
    for i in items {
        assert!(i["label"].is_string() && i["value"].is_string(), "{i}");
    }
}

#[test]
fn system_load_prints_meters_or_says_it_has_no_proc() {
    let home = tempfile::tempdir().unwrap();
    let v = run_collect("system-load", home.path(), &[]);
    assert!(v["strip"]["text"].as_str().unwrap().starts_with("Load "));
    assert!(["ok", "warn"].contains(&v["strip"]["tone"].as_str().unwrap()));
    assert_eq!(v["widget"]["type"], "meters");
    let items = v["widget"]["items"].as_array().unwrap();
    assert!((2..=4).contains(&items.len()), "{v}");
    for i in items {
        assert!(i["label"].is_string(), "{i}");
        assert!(i["value"].is_number() && i["max"].is_number(), "{i}");
    }
    let none = run_collect(
        "system-load",
        home.path(),
        &[("POCKET_PROC_ROOT", "/nonexistent-proc")],
    );
    let blocks = none.as_array().expect("a bare list of blocks");
    assert_eq!(blocks.len(), 1);
    assert_eq!(blocks[0]["type"], "text");
    assert!(blocks[0]["text"].as_str().unwrap().contains("/proc"));
}

/// `git <args>` in `dir`, with no config from the machine; panics on failure.
fn git(dir: &Path, args: &[&str]) {
    let out = std::process::Command::new("git")
        .args([
            "-c",
            "user.name=t",
            "-c",
            "user.email=t@t",
            "-c",
            "init.defaultBranch=main",
        ])
        .args(args)
        .current_dir(dir)
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .env("GIT_CONFIG_GLOBAL", "/dev/null")
        .output()
        .expect("git");
    assert!(
        out.status.success(),
        "git {args:?}: {}",
        String::from_utf8_lossy(&out.stderr)
    );
}

#[test]
fn git_work_reports_clean_dirty_and_unpushed_repositories() {
    let home = tempfile::tempdir().unwrap();
    let projects = home.path().join("Projects");
    fs::create_dir_all(&projects).unwrap();
    git(home.path(), &["init", "-q", "--bare", "remote.git"]);
    for name in ["clean", "dirty", "ahead"] {
        git(&projects, &["clone", "-q", "../remote.git", name]);
        let repo = projects.join(name);
        fs::write(repo.join("a.txt"), name).unwrap();
        git(&repo, &["add", "a.txt"]);
        git(&repo, &["commit", "-q", "-m", "one"]);
        git(
            &repo,
            &["push", "-q", "origin", &format!("HEAD:refs/heads/{name}")],
        );
        git(
            &repo,
            &[
                "branch",
                "-q",
                "--set-upstream-to",
                &format!("origin/{name}"),
            ],
        );
    }
    fs::write(projects.join("dirty/a.txt"), "changed").unwrap();
    fs::write(projects.join("dirty/new.txt"), "new").unwrap();
    git(
        &projects.join("ahead"),
        &["commit", "-q", "--allow-empty", "-m", "two"],
    );
    // Not a repository: not listed.
    fs::create_dir_all(projects.join("notes")).unwrap();

    let v = run_collect("git-work", home.path(), &[]);
    assert_eq!(v["strip"]["text"], "2 repos with work not pushed", "{v}");
    assert_eq!(v["strip"]["tone"], "warn");
    let card = |title: &str| {
        v["blocks"]
            .as_array()
            .unwrap()
            .iter()
            .find(|b| b["title"] == title)
            .unwrap_or_else(|| panic!("no card {title}: {v}"))
            .clone()
    };
    assert_eq!(card("dirty")["children"][0]["text"], "main · 2 uncommitted");
    assert_eq!(card("ahead")["children"][0]["text"], "main · 1 not pushed");
    assert_eq!(
        card("Clean")["children"][0]["items"],
        json!(["clean (main)"])
    );
    assert!(v["blocks"].to_string().find("notes").is_none(), "{v}");
    assert_eq!(v["widget"]["type"], "list");
    assert_eq!(
        v["widget"]["items"],
        json!([
            {"text": "ahead: 1 not pushed", "tone": "warn"},
            {"text": "dirty: 2 uncommitted", "tone": "warn"},
        ])
    );
}
```

Style: `mod_new_writes_a_starter_that_passes_mod_check` (plan 10). Plan Quotas is left out of the `mod check` test on purpose: it looks for every agent installed on the machine and can take 20 s. Run them; they must FAIL (the folders do not exist yet):

```sh
(cd pocketd && cargo test -p pocketd --test mods) && echo 'UNEXPECTED PASS' || echo 'fails as expected'
```

Expected: the 4 new tests fail (the 12 older ones pass).

- [ ] 2. Create the Disk mod. `pocketd/mods/disk/mod.json`, exactly one line plus a newline:

```json
{"name":"disk","title":"Disk","version":"1.0.0","icon":"disk","collect":{"argv":["python3","./collect.py"],"timeout_s":20},"places":["page","home_strip","widget"]}
```

`pocketd/mods/disk/collect.py`:

```python
#!/usr/bin/env python3
# Disk for pocket-herdr: how full the root disk is, and home when it is a disk of its
# own. Python standard library only. Takes no arguments (a button may pass "refresh").
import json
import os
import shutil


def tone(pct):
    return "bad" if pct >= 90 else "warn" if pct >= 75 else "ok"


def gib(n):
    return f"{n / 2**30:.1f} GiB"


places = [("Root", "/")]
home = os.path.expanduser("~")
try:
    if os.stat(home).st_dev != os.stat("/").st_dev:
        places.append(("Home", home))
except OSError:
    pass

blocks, items, worst = [], [], 0
for label, path in places:
    total, used, free = shutil.disk_usage(path)
    pct = round(100 * used / total) if total else 0
    worst = max(worst, pct)
    blocks.append({"type": "meter", "label": f"{label} ({path})", "value": pct,
                   "max": 100, "suffix": "used"})
    blocks.append({"type": "row", "children": [
        {"type": "stat", "label": "Free", "value": gib(free)},
        {"type": "stat", "label": "Size", "value": gib(total)},
    ]})
    items.append({"label": label, "value": f"{pct}%", "tone": tone(pct)})
    if label == "Root":
        items.append({"label": "Free", "value": gib(free)})
blocks.append({"type": "button", "label": "Refresh", "arg": "refresh"})

print(json.dumps({
    "strip": {"text": f"Disk {worst}% used", "tone": tone(worst)},
    "blocks": blocks,
    "widget": {"type": "stat", "items": items[:3]},
}))
```

- [ ] 3. Create the Git work mod. `pocketd/mods/git-work/mod.json`:

```json
{"name":"git-work","title":"Git work","version":"1.0.0","icon":"git","collect":{"argv":["python3","./collect.py"],"timeout_s":30},"places":["page","home_strip","widget"]}
```

`pocketd/mods/git-work/collect.py`:

```python
#!/usr/bin/env python3
# Git work for pocket-herdr: for each git repository one level under its roots, the
# branch, uncommitted files and commits not pushed. It never fetches. Python standard
# library only. Roots come from config.json beside this file: {"roots": ["~/Projects"]}.
import json
import os
import subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_ROOTS = ["~/Projects", "~/src", "~/code", "~/work", "~/dev"]
MAX_REPOS = 30


def say(text, tone="muted"):
    print(json.dumps({"strip": {"text": text, "tone": tone},
                      "blocks": [{"type": "text", "text": text, "tone": tone}],
                      "widget": {"type": "list", "items": [{"text": text, "tone": tone}]}}))
    raise SystemExit(0)


def roots():
    try:
        with open(os.path.join(HERE, "config.json"), encoding="utf-8") as fh:
            given = json.load(fh)
    except FileNotFoundError:
        return [p for p in (os.path.expanduser(r) for r in DEFAULT_ROOTS) if os.path.isdir(p)]
    except (OSError, ValueError) as e:
        say(f"config.json: {e}", "bad")
    found = given.get("roots") if isinstance(given, dict) else None
    if not isinstance(found, list) or not all(isinstance(r, str) for r in found):
        say('config.json: expected {"roots": ["~/Projects"]}', "bad")
    return [os.path.expanduser(r) for r in found]


def repos():
    out = []
    for root in roots():
        try:
            entries = sorted(os.scandir(root), key=lambda e: e.name)
        except OSError:
            continue
        for e in entries:
            if e.name.startswith(".") or not e.is_dir():
                continue
            if os.path.exists(os.path.join(e.path, ".git")):
                out.append(e.path)
    return out


def status(repo):
    """(branch, changed files, commits not pushed or None without an upstream), or an error."""
    env = dict(os.environ, GIT_OPTIONAL_LOCKS="0", GIT_TERMINAL_PROMPT="0")
    r = subprocess.run(["git", "-C", repo, "status", "--porcelain=v2", "--branch"],
                       stdin=subprocess.DEVNULL, capture_output=True, text=True,
                       timeout=5, env=env)
    if r.returncode != 0:
        raise RuntimeError(r.stderr.strip().splitlines()[-1] if r.stderr.strip() else "git failed")
    branch, ahead, changed = "?", None, 0
    for line in r.stdout.splitlines():
        if line.startswith("# branch.head "):
            branch = line[len("# branch.head "):]
        elif line.startswith("# branch.ab "):
            ahead = int(line.split()[2].lstrip("+"))
        elif line[:2] in ("1 ", "2 ", "u ", "? "):
            changed += 1
    return branch, changed, ahead


all_repos = repos()
if not all_repos:
    say("No git repositories found. List their folders in config.json beside collect.py.")
shown = all_repos[:MAX_REPOS]
busy, clean, lines = [], [], []
for repo in shown:
    name = os.path.basename(repo)
    try:
        branch, changed, ahead = status(repo)
    except FileNotFoundError:
        say("git is not installed on this machine.", "bad")
    except subprocess.TimeoutExpired:
        busy.append({"type": "card", "title": name, "logo": "git", "children": [
            {"type": "text", "text": "git took longer than 5 s", "tone": "warn"}]})
        continue
    except (OSError, RuntimeError, ValueError) as e:
        busy.append({"type": "card", "title": name, "logo": "git", "children": [
            {"type": "text", "text": str(e), "tone": "bad"}]})
        continue
    facts = []
    if changed:
        facts.append(f"{changed} uncommitted")
    if ahead:
        facts.append(f"{ahead} not pushed")
    if not facts:
        clean.append(f"{name} ({branch})" if ahead is not None else f"{name} ({branch}, no upstream)")
        continue
    text = f"{branch} · " + " · ".join(facts)
    busy.append({"type": "card", "title": name, "logo": "git", "children": [
        {"type": "text", "text": text, "tone": "warn"}]})
    lines.append({"text": f"{name}: " + ", ".join(facts), "tone": "warn"})

n = len(lines)
strip = (f"{n} repo{'s' if n != 1 else ''} with work not pushed" if n
         else f"All {len(shown)} repos pushed")
blocks = busy
if clean:
    blocks.append({"type": "card", "title": "Clean", "children": [{"type": "list", "items": clean}]})
if len(all_repos) > MAX_REPOS:
    blocks.append({"type": "text", "tone": "muted",
                   "text": f"Showing the first {MAX_REPOS} of {len(all_repos)} repositories."})
blocks.append({"type": "button", "label": "Refresh", "arg": "refresh"})
print(json.dumps({
    "strip": {"text": strip, "tone": "warn" if n else "ok"},
    "blocks": blocks,
    "widget": {"type": "list", "items": lines[:5] or [{"text": strip, "tone": "ok"}]},
}))
```

- [ ] 4. Create the System load mod. `pocketd/mods/system-load/mod.json`:

```json
{"name":"system-load","title":"System load","version":"1.0.0","icon":"cpu","collect":{"argv":["python3","./collect.py"],"timeout_s":20},"places":["page","home_strip","widget"]}
```

`pocketd/mods/system-load/collect.py`:

```python
#!/usr/bin/env python3
# System load for pocket-herdr: load against the cores, memory in use, temperatures and
# uptime, from /proc and /sys. Python standard library only. Takes no arguments.
import glob
import json
import os

PROC = os.environ.get("POCKET_PROC_ROOT", "/proc")

if not os.path.isfile(os.path.join(PROC, "loadavg")):
    print(json.dumps([{"type": "text", "tone": "muted",
                       "text": "System load reads /proc, which this machine does not have."}]))
    raise SystemExit(0)


def read(name):
    with open(os.path.join(PROC, name), encoding="utf-8") as fh:
        return fh.read()


cores = os.cpu_count() or 1
load1, load5, load15 = (float(x) for x in read("loadavg").split()[:3])
mem = {}
for line in read("meminfo").splitlines():
    key, _, rest = line.partition(":")
    parts = rest.split()
    if parts:
        mem[key] = int(parts[0])
total = mem.get("MemTotal", 0)
avail = mem.get("MemAvailable", 0)
mem_pct = round(100 * (total - avail) / total) if total else 0
up_s = int(float(read("uptime").split()[0]))
up = f"{up_s // 86400}d {up_s % 86400 // 3600}h" if up_s >= 86400 else f"{up_s // 3600}h {up_s % 3600 // 60}m"

temps = []
for zone in sorted(glob.glob("/sys/class/thermal/thermal_zone*")):
    try:
        with open(os.path.join(zone, "type"), encoding="utf-8") as fh:
            kind = fh.read().strip()
        with open(os.path.join(zone, "temp"), encoding="utf-8") as fh:
            celsius = int(fh.read().strip()) / 1000
    except (OSError, ValueError):
        continue
    if 0 < celsius < 150:
        temps.append((kind, round(celsius)))

per_core = load1 / cores
busy = per_core >= 1 or mem_pct >= 90
strip = f"Load {load1:.2f} on {cores} cores · memory {mem_pct}%"

blocks = [
    {"type": "meter", "label": "Load (1 min) per core", "value": round(100 * per_core),
     "max": 100, "note": f"{load1:.2f} · {load5:.2f} · {load15:.2f} on {cores} cores"},
    {"type": "meter", "label": "Memory", "value": mem_pct, "max": 100, "suffix": "used",
     "note": f"{avail // 1024} MiB available of {total // 1024} MiB"},
    {"type": "row", "children": [
        {"type": "stat", "label": "Uptime", "value": up},
        {"type": "stat", "label": "Cores", "value": str(cores)},
    ]},
]
if temps:
    blocks.append({"type": "card", "title": "Temperatures", "logo": "thermometer",
                   "children": [{"type": "list", "items": [f"{k}: {c} °C" for k, c in temps]}]})

meters = [
    {"label": "Load", "value": round(load1, 2), "max": cores},
    {"label": "Memory", "value": mem_pct, "max": 100},
]
if temps:
    meters.append({"label": "Hottest", "value": max(c for _, c in temps), "max": 100})

print(json.dumps({
    "strip": {"text": strip, "tone": "warn" if busy else "ok"},
    "blocks": blocks,
    "widget": {"type": "meters", "items": meters},
}))
```

- [ ] 5. Make the scripts executable and try each by hand:

```sh
chmod 755 pocketd/mods/disk/collect.py pocketd/mods/git-work/collect.py pocketd/mods/system-load/collect.py
for m in disk git-work system-load; do python3 pocketd/mods/$m/collect.py | python3 -m json.tool >/dev/null && echo "$m ok"; done
POCKET_PROC_ROOT=/nonexistent python3 pocketd/mods/system-load/collect.py
```

Expected: `disk ok`, `git-work ok`, `system-load ok`, then `[{"type": "text", "tone": "muted", "text": "System load reads /proc, which this machine does not have."}]`.

- [ ] 6. Run the tests; all 16 in `mods` must pass:

```sh
(cd pocketd && cargo test -p pocketd --test mods)
```

Expected: `test result: ok. 16 passed`. Needs `python3` and `git` on PATH. If `git_work_reports_clean_dirty_and_unpushed_repositories` fails, the message shows the whole output: compare `collect.py` with step 3. Never change the tests.

- [ ] 7. Format and lint the tests:

```sh
(cd pocketd && cargo fmt && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
```

Fix what clippy reports in the code you added; never add `#[allow(...)]`.

## Tests and the rule each covers

| Test (in `pocketd/crates/pocketd/tests/mods.rs`) | Rules |
|---|---|
| `the_gallery_mods_pass_mod_check` (the real `pocketd mod check` on each folder, HOME empty; name and places) | 1 |
| `disk_prints_a_strip_blocks_and_a_stat_widget` (1–3 items, text values) | 1, 2 |
| `system_load_prints_meters_or_says_it_has_no_proc` (2–4 numeric meters; `POCKET_PROC_ROOT=/nonexistent-proc` gives one text block) | 1, 4 |
| `git_work_reports_clean_dirty_and_unpushed_repositories` (a bare remote and three clones under `$HOME/Projects`: `dirty` has a changed and a new file → `main · 2 uncommitted`; `ahead` has one commit not pushed → `main · 1 not pushed`; `clean` → `clean (main)`; a plain folder `notes` is not listed; strip `2 repos with work not pushed`; widget lines sorted by name) | 3 |

Expected values were taken from running these scripts: on this machine (24 cores, WSL) the tests pass, `mod check` prints `OK Disk 1.0.0`, `OK Git work 1.0.0`, `OK System load 1.0.0`.

## Final check

```sh
set -e
(cd pocketd && cargo test -p pocketd --test mods)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
for m in disk git-work system-load; do
  test -x pocketd/mods/$m/collect.py
  python3 -c "import json,sys; m=json.load(open('pocketd/mods/$m/mod.json')); assert m['name']=='$m' and m['places']==['page','home_strip','widget'], m"
  python3 pocketd/mods/$m/collect.py | python3 -m json.tool >/dev/null
done
grep -q '"--porcelain=v2", "--branch"' pocketd/mods/git-work/collect.py
grep -q 'GIT_OPTIONAL_LOCKS="0"' pocketd/mods/git-work/collect.py
! grep -qE '"(fetch|pull)"' pocketd/mods/git-work/collect.py
! grep -q 'shell=True' pocketd/mods/git-work/collect.py
echo 'plan 14 ok'
```
