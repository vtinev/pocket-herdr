# 20. Answering a prompt in a tmux pane

**Scope:** `pocketd/crates/pocketd/src/tmux.rs`, `pocketd/crates/pocketd/tests/tmux.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §C ("Add approvals last using captured
fixtures ... and existing hold and bulk rules"). Plans 12, 13 and 19b already route everything
`ask.answer` does through the facade: it reads the screen (`term_read`), checks the `run_id`
(`check_run`) and presses keys (`term_keys`). This plan proves the whole path on a real pane with
a captured Claude prompt, and grants `answer`. No `serve.rs` change. Read `docs/answering.md`
before this plan.

**Prerequisites:** plan 19b is done (must print `ok`):

```sh
grep -q 'pub const GRANTS: &\[&str\] = &\["screen", "history", "keys", "send"\];' pocketd/crates/pocketd/src/tmux.rs && grep -q 'fn real_a_prompt_on_screen_refuses_typing' pocketd/crates/pocketd/tests/tmux.rs && echo ok
```

## Rules

1. `GRANTS` becomes `["screen", "history", "keys", "send", "answer"]`; `GRANTED` in
   `tests/tmux.rs` too.
2. Nothing else changes: the answer rules of `docs/answering.md` (ask id re-read on screen,
   once only, `run_id`) hold for panes because they run on the same code.

## Test (real tmux)

A fake Claude (argv[0] `claude`) in a 200×120 pane waits for a line, prints
`fixtures/claude/bash-permission/screens/05-blocked.txt`, then turns its terminal raw and
records every byte typed into a file (created once raw: the test waits for it).

| Step | Expected |
|---|---|
| `agents.subscribe` | phase `needs_you`, capabilities = `GRANTED` (with `answer`), ask command `touch marker.txt && ls -la` |
| answer with ask id `0000000000000000` | `-32020` (PROMPT_CHANGED), nothing typed |
| answer with the right ask and `run_id: "p1-1"` | `-32044` (AGENT_CHANGED), nothing typed |
| answer choice `1` with the listed `run_id` | `{}`; the agent receives exactly `1` |
| the same ask again (choice `4`), screen unchanged | `-32021`, "already answered; waiting for the agent" |
| `agent.send` while the prompt shows | `-32024`; the agent has still received only `1` |

## Steps

- [ ] 1. **Add the failing test.** Run this from the repo root exactly as written. If it
  stops with "expected N match(es), found M; nothing written", the file is not in the state
  this plan expects: stop and report; do not edit around it.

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

TESTS = "pocketd/crates/pocketd/tests/tmux.rs"

apply(TESTS, [
    (
        """const GRANTED: &[&str] = &["screen", "history", "keys", "send"];
""",
        """const GRANTED: &[&str] = &["screen", "history", "keys", "send", "answer"];
""",
        1,
    ),
    (
        """#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {""",
        r'''/// A fake agent for a pane, started with argv[0] `program`: it waits for a line, prints
/// the captured screen `fixtures/<rel>`, then puts its terminal in raw mode and writes every
/// byte typed into it to `file` (created once raw mode is on).
fn fake_agent_recording(program: &str, rel: &str, file: &Path) -> Vec<String> {
    let screen = format!("{}/../../../fixtures/{rel}", env!("CARGO_MANIFEST_DIR"));
    let script = "import os, sys, tty\nsys.stdin.readline()\nsys.stdout.write(open(sys.argv[1]).read())\nsys.stdout.flush()\ntty.setraw(0)\nout = open(sys.argv[2], 'wb', buffering=0)\nwhile True:\n    b = os.read(0, 4096)\n    if not b:\n        break\n    out.write(b)\n";
    [
        "bash".to_string(),
        "-c".into(),
        format!("exec -a {program} python3 -c \"$1\" \"$0\" \"$2\""),
        screen,
        script.into(),
        file.to_string_lossy().into_owned(),
    ]
    .to_vec()
}

#[test]
fn real_a_prompt_in_a_pane_is_answered_once_with_its_keys() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let file = dir.path().join("typed");
    let claude = fake_agent_recording("claude", BASH_PROMPT, &file);
    let mut args = vec!["new-session", "-d", "-s", "a", "-x", "200", "-y", "120", "-c", &cwd, "--"];
    args.extend(claude.iter().map(String::as_str));
    private.run(&args);
    private.wait_for("%0", "claude");
    private.run(&["send-keys", "-t", "%0", "Enter"]);
    until(|| file.exists());
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let agent = r["result"]["agents"][0].clone();
    assert_eq!(agent["phase"], "needs_you", "{r}");
    assert_eq!(agent["capabilities"], json!(GRANTED));
    let ask = agent["ask"].clone();
    assert_eq!(ask["command"], "touch marker.txt && ls -la");

    // A prompt the person did not see: refused, nothing pressed.
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "tmux-0", "ask_id": "0000000000000000", "choice_id": "1", "run_id": agent["run_id"]}),
    );
    assert_eq!(r["error"]["code"], -32020, "{r}");
    // A run the phone no longer sees: refused, nothing pressed.
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "tmux-0", "ask_id": ask["id"], "choice_id": "1", "run_id": "p1-1"}),
    );
    assert_eq!(r["error"]["code"], -32044, "{r}");

    let r = phone.call(
        "ask.answer",
        json!({"terminal": "tmux-0", "ask_id": ask["id"], "choice_id": "1", "run_id": agent["run_id"]}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    typed(&file, b"1");
    // Once only: the same prompt is not answered twice, though the screen still shows it.
    let r = phone.call(
        "ask.answer",
        json!({"terminal": "tmux-0", "ask_id": ask["id"], "choice_id": "4", "run_id": agent["run_id"]}),
    );
    assert_eq!(r["error"]["code"], -32021, "{r}");
    assert_eq!(r["error"]["message"], "already answered; waiting for the agent");
    let r = phone.call("agent.send", json!({"terminal": "tmux-0", "text": "x"}));
    assert_eq!(r["error"]["code"], -32024, "{r}");
    assert_eq!(fs::read(&file).unwrap(), b"1");
}

#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {''',
        1,
    ),
])

write_all()
PY
```

  Check: four tests fail, all on the capability list (`answer` is not granted yet):

```sh
(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux 2>&1 | grep -c '^test .* FAILED$') ; echo "(expected: 4)"
```

- [ ] 2. **Grant `answer`.** Run this from the repo root exactly as written (same rule as
  step 1):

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

TMUX = "pocketd/crates/pocketd/src/tmux.rs"

apply(TMUX, [
    (
        """pub const GRANTS: &[&str] = &["screen", "history", "keys", "send"];
""",
        """pub const GRANTS: &[&str] = &["screen", "history", "keys", "send", "answer"];
""",
        1,
    ),
])

write_all()
PY
```

  Check: `(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux)` passes. If the
  new test fails anywhere but on the capability list, stop and report: the answer path should
  not need a change.

- [ ] 3. **Format, lint, whole suite.** Run `(cd pocketd && cargo fmt)`, then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then `(cd pocketd && cargo test)`.

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
out="$(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux 2>&1)"
echo "$out" | tail -3
echo "$out" | grep -q '^test result: ok'
echo "$out" | grep -q '^test real_a_prompt_in_a_pane_is_answered_once_with_its_keys ... ok$'
grep -q 'pub const GRANTS: &\[&str\] = &\["screen", "history", "keys", "send", "answer"\];' pocketd/crates/pocketd/src/tmux.rs
grep -q 'const GRANTED: &\[&str\] = &\["screen", "history", "keys", "send", "answer"\];' pocketd/crates/pocketd/tests/tmux.rs
echo "plan 20 ok"
```
