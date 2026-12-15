# 13. A tmux agent is blocked when its screen shows a prompt

**Scope:** `pocketd/crates/pocketd/src/serve.rs`, `pocketd/crates/pocketd/tests/tmux.rs`.
Do not touch anything else. Do not commit.

Executes the `00-contracts.md` row "Blocked panes": tmux has no status hook, so a pane whose
agent kind has a prompt parser is read on each tmux poll; when `parse_prompt` finds a prompt, its
record gets `status: {"state": "blocked", "app": <app name>}` and `status_ms` = when that prompt
(same ask id) was first seen. The existing prompt code (`read_asks`, the ask on the agent) then
works on it unchanged. Answering comes in plan 20.

**Prerequisites:** plan 12 is done (must print `ok`):

```sh
grep -q 'fn tmux_error(e: TmuxError) -> RpcError' pocketd/crates/pocketd/src/serve.rs && grep -q 'fn serve_real' pocketd/crates/pocketd/tests/tmux.rs && ! grep -q 'tmux_blocked' pocketd/crates/pocketd/src/serve.rs && python3 -c 'import tty' && echo ok
```

`serve.rs` is about 3,000 lines: never read it whole. Every change to it is made by the script
in step 2, which checks each piece of old text first and writes nothing unless all match.

## Rules

1. `prompt_app(kind)`: `Claude` → `"claude-code"`, `Codex` → `"codex"`, `Agy` → `"antigravity"`
   (the names herdr-core reports, which `agent_from_terminal` maps back), every other kind →
   `None`: no parser, never read for a prompt.
2. `blocked(list)` runs on every successful tmux list (`refresh_tmux`), for each record whose
   agent kind has an app: read the screen through the record's own `PaneId`
   (`tmux.read(id, 0, false)`; a failure is logged and the record is left as it is), then
   `parse_prompt(kind, screen)`. A prompt → `status = blocked` with that app, `status_ms` = the
   time kept for this pane if its ask id is the same as last time, else now (epoch ms). No
   prompt → the record is left as listed (no status) and its time is forgotten.
3. `read_asks` reads a tmux record's screen through that record's own `PaneId` too (the table
   may still hold the previous record of that address); herdr-core records as before.
4. A pane that runs no agent (kind `shell`) is never read for a prompt, whatever it shows.

## Test (real tmux, `tests/tmux.rs`)

A fake agent is `bash -c 'exec -a claude python3 -c "<script>" <fixture>'`: argv[0] is
`claude`, so it is recognised as Claude; it waits for a line, prints the captured prompt
`fixtures/claude/bash-permission/screens/05-blocked.txt` and waits, reading. A second pane runs the
same with argv[0] `sh`.

| Step | Expected |
|---|---|
| `agents.subscribe` before the prompt | `tmux-0` kind `claude`, phase `unknown`, no ask |
| Enter into `%0` (the agent prints its prompt) | `agents.changed`: `tmux-0` phase `needs_you`, ask command `touch marker.txt && ls -la`, kind `permission`, 4 choices |
| `agents.subscribe` again | the same `phase_since_ms` |
| Enter into `%1` (the `sh` pane prints the same screen) | `tmux-1` kind `shell`, no ask, phase not `needs_you` |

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
        """#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {""",
        r'''/// A fake agent for a pane, started with argv[0] `program`: it waits for a line on its
/// terminal, then prints the captured screen `fixtures/<rel>` and waits for ever, reading
/// what is typed.
fn fake_agent(program: &str, rel: &str) -> Vec<String> {
    let file = format!("{}/../../../fixtures/{rel}", env!("CARGO_MANIFEST_DIR"));
    let script = "import sys\nsys.stdin.readline()\nsys.stdout.write(open(sys.argv[1]).read())\nsys.stdout.flush()\nsys.stdin.read()\n";
    [
        "bash".to_string(),
        "-c".into(),
        format!("exec -a {program} python3 -c \"$1\" \"$0\""),
        file,
        script.into(),
    ]
    .to_vec()
}

const BASH_PROMPT: &str = "claude/bash-permission/screens/05-blocked.txt";

#[test]
fn real_a_prompt_on_screen_blocks_a_tmux_agent_and_carries_its_ask() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let claude = fake_agent("claude", BASH_PROMPT);
    let shell = fake_agent("sh", BASH_PROMPT);
    let mut args = vec!["new-session", "-d", "-s", "a", "-x", "200", "-y", "120", "-c", &cwd, "--"];
    args.extend(claude.iter().map(String::as_str));
    private.run(&args);
    let mut args = vec!["split-window", "-t", "=a:", "-c", &cwd, "--"];
    args.extend(shell.iter().map(String::as_str));
    private.run(&args);
    private.wait_for("%0", "claude");
    private.wait_for("%1", "sh");
    let mut phone = serve_real(dir.path(), &private, "tmux", "20");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let agents = &r["result"]["agents"];
    assert_eq!(agents[0]["kind"], "claude", "{r}");
    assert_eq!(agents[0]["phase"], "unknown");
    assert!(agents[0]["ask"].is_null());

    // The agent shows its prompt: the next poll finds it.
    private.run(&["send-keys", "-t", "%0", "Enter"]);
    let n = phone.notification("agents.changed");
    let agent = &n["params"]["upsert"][0];
    assert_eq!(agent["terminal"], "tmux-0", "{n}");
    assert_eq!(agent["phase"], "needs_you");
    assert_eq!(agent["ask"]["command"], "touch marker.txt && ls -la");
    assert_eq!(agent["ask"]["kind"], "permission");
    assert_eq!(agent["ask"]["choices"].as_array().unwrap().len(), 4);
    let since = agent["phase_since_ms"].clone();

    // The same prompt stays: same time, nothing new to tell.
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["result"]["agents"][0]["phase_since_ms"], since, "{r}");

    // The same text in a pane that runs no agent is no prompt.
    private.run(&["send-keys", "-t", "%1", "Enter"]);
    private.wait_text("%1", "Do you want to proceed?");
    let r = phone.call("screen.read", json!({"terminal": "tmux-1"}));
    assert!(r["result"]["text"].as_str().unwrap().contains("Do you want to proceed?"));
    let r = phone.call("agents.subscribe", json!({}));
    let shell = &r["result"]["agents"][1];
    assert_eq!(shell["kind"], "shell", "{r}");
    assert!(shell["ask"].is_null(), "{r}");
    assert_ne!(shell["phase"], "needs_you");
}

#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {''',
        1,
    ),
])

write_all()
PY
```

  Check: it fails (no `agents.changed` comes; the test waits 20 s for it):

```sh
(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux real_a_prompt_on_screen) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **Apply the changes.** Run this from the repo root exactly as written (same rule as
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

SERVE = "pocketd/crates/pocketd/src/serve.rs"

apply(SERVE, [
    # 1. The session remembers when each pane's prompt was first seen.
    (
        """    /// The records tmux gave last; kept, marked stale, when it stops answering.
    tmux_terms: Vec<Terminal>,
""",
        """    /// The records tmux gave last; kept, marked stale, when it stops answering.
    tmux_terms: Vec<Terminal>,
    /// Pane address -> (the ask id of the prompt it shows, when that prompt was first seen).
    tmux_blocked: HashMap<String, (String, u64)>,
""",
        1,
    ),
    (
        """        tmux_terms: Vec::new(),
        table: AgentTable::default(),
""",
        """        tmux_terms: Vec::new(),
        tmux_blocked: HashMap::new(),
        table: AgentTable::default(),
""",
        1,
    ),
    # 2. refresh_tmux: a pane's prompt makes its record blocked.
    (
        """            Ok(list) => self.tmux_terms = list,
""",
        """            Ok(list) => self.tmux_terms = self.blocked(list).await,
""",
        1,
    ),
    (
        """    /// herdr-core hung up (`both` only): its agents stay, stale, and tmux's go on.""",
        """    /// tmux has no status hook: the screen of each agent that has a prompt parser says
    /// when it is blocked. Its record then gets the status herdr-core would give it
    /// (`blocked`, its app), dated when that prompt (the same ask id) was first seen.
    async fn blocked(&mut self, mut list: Vec<Terminal>) -> Vec<Terminal> {
        let mut seen = HashMap::new();
        for t in list.iter_mut() {
            let Some(kind) = agent_from_terminal(t).map(|a| a.kind) else {
                continue;
            };
            let Some(app) = prompt_app(kind) else {
                continue;
            };
            let Some(pane) = PaneId::of(t) else {
                continue;
            };
            let text = match self.tmux.read(&pane, 0, false).await {
                Ok(text) => text,
                Err(e) => {
                    eprintln!("pocketd: reading {} failed: {e:?}", t.address);
                    continue;
                }
            };
            let Some(prompt) = parse_prompt(kind, &text) else {
                continue;
            };
            let since = match self.tmux_blocked.get(&t.address) {
                Some((id, ms)) if *id == prompt.ask.id => *ms,
                _ => std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .map_or(0, |d| d.as_millis() as u64),
            };
            seen.insert(t.address.clone(), (prompt.ask.id, since));
            t.status = Some(hc::types::Status {
                state: "blocked".into(),
                kind: None,
                msg: None,
                title: None,
                progress: None,
                app: Some(app.into()),
            });
            t.status_ms = Some(since);
        }
        self.tmux_blocked = seen;
        list
    }

    /// herdr-core hung up (`both` only): its agents stay, stale, and tmux's go on.""",
        1,
    ),
    # 3. read_asks reads a pane through its own record (it may be newer than the table's).
    (
        """                    match self.term_read(&t.address, 0).await {
                        Ok(text) => parse_prompt(agent.kind, &text).map(|p| {
""",
        """                    let screen = match PaneId::of(t) {
                        Some(pane) => self.tmux.read(&pane, 0, false).await.map_err(tmux_error),
                        None => self.term_read(&t.address, 0).await,
                    };
                    match screen {
                        Ok(text) => parse_prompt(agent.kind, &text).map(|p| {
""",
        1,
    ),
    # 4. The app name herdr-core reports for each kind that has a prompt parser.
    (
        """/// Whether an agent may be mid-turn, so its screen may have a live part""",
        """/// The app herdr-core names in a blocked status, for each agent kind whose prompts
/// pocketd can read; `None` for the others.
fn prompt_app(kind: AgentKind) -> Option<&'static str> {
    match kind {
        AgentKind::Claude => Some("claude-code"),
        AgentKind::Codex => Some("codex"),
        AgentKind::Agy => Some("antigravity"),
        _ => None,
    }
}

/// Whether an agent may be mid-turn, so its screen may have a live part""",
        1,
    ),
])

write_all()
PY
```

  Check: it builds with no warning and the test passes:

```sh
(cd pocketd && cargo build -p pocketd 2>&1 | grep -E '^(warning|error)' ; true)
(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux)
```

  The first command must print nothing. Never change the test, never add a sleep.

- [ ] 3. **Format, lint, whole suite.** Run `(cd pocketd && cargo fmt)`, then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then `(cd pocketd && cargo test)`.
  Every existing test must pass unchanged.

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
out="$(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux 2>&1)"
echo "$out" | tail -3
echo "$out" | grep -q '^test result: ok'
echo "$out" | grep -q '^test real_a_prompt_on_screen_blocks_a_tmux_agent_and_carries_its_ask ... ok$'
grep -q 'async fn blocked(&mut self, mut list: Vec<Terminal>) -> Vec<Terminal>' pocketd/crates/pocketd/src/serve.rs
grep -q 'fn prompt_app(kind: AgentKind) -> Option<&.static str>' pocketd/crates/pocketd/src/serve.rs
echo "plan 13 ok"
```
