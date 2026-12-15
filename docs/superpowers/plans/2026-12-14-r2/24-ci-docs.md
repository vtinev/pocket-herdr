# 24. CI runs the real tmux tests; README and phone test say what tmux can do

**Scope:** `.github/workflows/ci.yml`, `README.md`, `docs/phone-test.md`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` (CI: tmux installed and
`POCKET_TEST_TMUX=1` for the cargo tests; docs: supported operations, limits, rollback to
herdr-core; the owner's phone checks listed in this folder's `README.md`). Run it last, after
every other plan of release 2.

**Prerequisites:** plan 22 is done and the files are as this plan expects (must print `ok`):

```sh
grep -q 'Backend::Tmux => Some("tmux")' pocketd/crates/pocketd/src/serve.rs && grep -q '^      - run: cargo test$' .github/workflows/ci.yml && ! grep -q '^## Backends' README.md && grep -q '^Cleanup: End all test agents from the phone' docs/phone-test.md && echo ok
```

## Rules

1. CI's `pocketd` job installs tmux (`apt-get`) before `cargo test`, and runs `cargo test` with
   `POCKET_TEST_TMUX: "1"`: the real tests then run, and fail when tmux is missing rather than
   being skipped. Every real test uses a private server of its own (`TMUX_TMPDIR`), so CI's
   environment needs nothing else.
2. README: a `## Backends` section after "How it works" (what each choice gives, what tmux
   cannot do yet, how to go back to herdr-core only), tmux in the diagram, and "Get started"
   no longer saying herdr-core is required.
3. `docs/phone-test.md`: section `## J. tmux (release 2)` before the cleanup line, with the
   owner's checks: tmux-only, mixed and hc-only machines; the desktop's windows keep their size
   and focus while the phone reads and types; Wi-Fi lost during a send; the targeted pane
   removed while its chat is open; rollback.
4. Every sentence states what the code does (plans 10 to 22). Do not add claims.

## Steps

- [ ] 1. **Apply the edits.** Run this from the repo root exactly as written. If it stops with
  "expected N match(es), found M; nothing written", a file is not in the state this plan
  expects: stop and report; do not edit around it.

```sh
python3 -I - <<'PY'
import pathlib, sys

DONE = {}


def apply(path, edits):
    # Checks every edit first; nothing is written unless all of them, in every file, match.
    path = pathlib.Path(path)
    text = DONE.get(path, path.read_text())
    for n, (old, new, count) in enumerate(edits, 1):
        found = text.count(old)
        if found != count:
            sys.exit(f"{path} edit {n}: expected {count} match(es), found {found}; nothing written:\n{old}")
        text = text.replace(old, new)
    DONE[path] = text


def write_all():
    for path, text in DONE.items():
        path.write_text(text)
        print(f"{path}: written")

CI = ".github/workflows/ci.yml"
README = "README.md"
PHONE = "docs/phone-test.md"

apply(CI, [
    (
        """      - run: cargo clippy --all-targets -- -D warnings
      - run: cargo test
""",
        """      - run: cargo clippy --all-targets -- -D warnings
      # The tmux tests run on a private tmux server of their own; without tmux they fail.
      - run: sudo apt-get update && sudo apt-get install -y tmux
      - run: cargo test
        env:
          POCKET_TEST_TMUX: "1"
""",
        1,
    ),
])

apply(README, [
    (
        """    H --> A["Claude Code, Codex,<br/>Gemini, OpenCode, ..."]
""",
        """    H --> A["Claude Code, Codex,<br/>Gemini, OpenCode, ..."]
    D -->|"or tmux"| T["tmux panes"]
    T --> A
""",
        1,
    ),
    (
        """`pocketd` reads the agents' own logs to build the chat and talks to herdr-core for everything else.

""",
        """`pocketd` reads the agents' own logs to build the chat and talks to herdr-core, or tmux, for everything else.

## Backends

Each machine serves its agents from herdr-core, from tmux, or from both. Test looks for both and proposes what it found; you confirm it under "Agents from" before Save, and the machine keeps it until you change it.

| Agents from | What the phone gets |
|---|---|
| **herdr-core** | Everything on this page. |
| **tmux** | Every pane of your tmux server as an agent: the list, the chat, the live screen, sending messages and keys, answering prompts, Stop, End (with a hold), and New agent. |
| **Both** | herdr-core's agents and tmux's panes in one list. An agent herdr-core runs inside a tmux pane is listed once, as herdr-core's. New agents start in herdr-core. |

What tmux cannot do yet:

- Only tmux's default server is read (the one plain `tmux` starts); servers on their own socket (`tmux -L` or `-S`) are not.
- Model control is unavailable for an agent in a pane: the model row says why. Photos and files cannot be attached.
- An agent's state is read from its screen: a prompt shows as needing you, a shell as idle, anything else as unknown rather than guessed.
- The live screen is redrawn from tmux about four times a second.
- pocketd never attaches, resizes or changes focus. A new agent opens in a window of a session named `pocket`, behind its current window. End closes that pane and nothing else.
- When tmux stops answering, its panes stay listed, dimmed, as the last state seen.

**Back to herdr-core only:** edit the machine, set "Agents from" to herdr-core, Test and Save. pocketd then serves exactly as before (`pocketd serve` without `--backend` is herdr-core only), and nothing on the machine needs undoing.

""",
        1,
    ),
    (
        """- A Linux machine (or WSL) with `sshd` and [herdr-core](https://herdr.dev) running your agents.
""",
        """- A Linux machine (or WSL) with `sshd`, running your agents under [herdr-core](https://herdr.dev) or in tmux.
""",
        1,
    ),
    (
        """3. **Test it.** Test checks SSH, finds `hc`, and installs `pocketd`. If anything fails it says what and what to do.
""",
        """3. **Test it.** Test checks SSH, installs `pocketd`, and looks for herdr-core and tmux. Confirm where the agents come from (see [Backends](#backends)) and Save. If anything fails it says what and what to do.
""",
        1,
    ),
])

apply(PHONE, [
    (
        """Cleanup: End all test agents from the phone, then `rm -r ~/ph-test /tmp/0phtrust`.""",
        """## J. tmux (release 2)

Needs a machine with tmux and no herdr-core (tmux only), and one with both. At the
desk, `tmux new -s desk` in a visible terminal: one pane runs `claude` in ~/ph-test/t, a second
pane (`Ctrl-b %`) a plain shell. Keep that terminal on screen throughout.

1. **Found and chosen:** Machines → Add the tmux-only machine → Test. Expect "Found tmux …" and
   tmux proposed under "Agents from"; Save. Both panes are on the list; the Claude chat's model
   row is dimmed with "Model control isn't available for tmux yet"; attaching a photo says
   "Attaching files isn't available for tmux yet" and keeps the typed text.
2. **The desktop keeps its window:** open the Claude pane's chat, then its live screen; send a
   message, press Esc and arrows from the screen keyboard. At the desk the panes keep their
   size, the same pane stays current, and the message arrives once.
3. **Prompt:** send "Run: touch marker.txt && ls -la". Expect a card showing the command
   within seconds; Yes → it runs, once.
4. **Stop and End:** send the 25-second counting command of A5; Stop → Claude stops. End on
   the shell pane needs a hold; only that pane closes, Claude's pane and the window stay.
5. **New agent:** New agent → Claude in ~/ph-test/t2. It appears on the list and its chat
   opens; at the desk nothing moves, and `tmux ls` shows a session `pocket` with it.
6. **Wi-Fi lost during a send:** type a line, turn Wi-Fi off as you tap Send, turn it back
   on. Expect the text kept or a clear "couldn't tell"; at the desk it arrived at most once,
   and nothing is typed again after the reconnect.
7. **Pane removed with its chat open:** with a pane's chat open, `tmux kill-pane -t <it>` at
   the desk. The chat says it is gone; sending does nothing anywhere. Then `tmux kill-server`
   and start tmux again: the old chat never types into the new panes.
8. **Mixed machine:** on the machine with both, choose Both. herdr-core's agents and the tmux
   panes share one list; an agent herdr-core runs inside tmux shows once. New agent starts in
   herdr-core. Stop herdr-core: its agents stay dimmed with "herdr-core stopped: reconnect to
   see its agents", the tmux panes keep working.
9. **herdr-core only, unchanged:** on an hc-only machine repeat A2 and E.
10. **Back to herdr-core:** edit the mixed machine, set "Agents from" to herdr-core, Test,
    Save. The tmux panes leave the list; herdr-core's agents work as before.

Cleanup: End all test agents from the phone, then `rm -r ~/ph-test /tmp/0phtrust`. In
tmux, `tmux kill-session -t desk` and, if you keep nothing of your own there,
`tmux kill-session -t pocket`.""",
        1,
    ),
])

write_all()
PY
```

- [ ] 2. **Run what CI will run.** tmux must be installed on this machine (`tmux -V`); then
  `(cd pocketd && POCKET_TEST_TMUX=1 cargo test)` must pass. The tests start and kill only
  servers of their own; never run `tmux kill-server` yourself.

## Final check

```sh
set -e
python3 -c 'import yaml; s = yaml.safe_load(open(".github/workflows/ci.yml"))["jobs"]["pocketd"]["steps"]; t = [x for x in s if x.get("run") == "cargo test"]; assert t[0]["env"] == {"POCKET_TEST_TMUX": "1"}, t; assert any("apt-get install -y tmux" in x.get("run", "") for x in s)'
grep -q '^## Backends$' README.md
grep -q '^\*\*Back to herdr-core only:\*\*' README.md
grep -q 'Model control is unavailable for an agent in a pane' README.md
grep -q '^## J. tmux (release 2)$' docs/phone-test.md
grep -q '^10\. \*\*Back to herdr-core:\*\*' docs/phone-test.md
tmux -V
out="$(cd pocketd && POCKET_TEST_TMUX=1 cargo test 2>&1)"
! echo "$out" | grep -q '^test result: FAILED'
echo "$out" | grep -q '^test real_start_opens_a_window_in_session_pocket_and_leaves_the_desktop_alone ... ok$'
echo "plan 24 ok"
```
