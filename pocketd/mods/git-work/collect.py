#!/usr/bin/env python3
# Git work for PocketDevDesk: for each git repository one level under its roots, the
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
        {"type": "text", "text": text, "tone": "muted"}]})
    lines.append({"text": f"{name}: " + ", ".join(facts), "tone": "muted"})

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
    "strip": {"text": strip, "tone": "muted" if n else "ok"},
    "blocks": blocks,
    "widget": {"type": "list", "items": lines[:5] or [{"text": strip, "tone": "ok"}]},
}))
