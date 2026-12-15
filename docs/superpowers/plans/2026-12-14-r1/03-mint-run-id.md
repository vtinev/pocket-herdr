# 03 — pocketd mints `run_id` for every agent

Release plan §2 "Mint it in pocketd" and its "Tests". Names from `00-contracts.md`.

**Scope:** `pocketd/crates/agents/src/agent.rs`, `pocketd/crates/agents/src/lib.rs` (one `pub use`
line), `pocketd/crates/pocketd/src/state.rs`, `pocketd/crates/pocketd/tests/chat_rebind.rs`.
Do not touch anything else. Do not commit.

**Prerequisites:** plan 02 is done:

```sh
grep -q 'pub run_id: Option<String>,' pocketd/crates/agents/src/wire.rs && echo "02 done"
```

`agents` already depends on `hc` (see `pocketd/crates/agents/Cargo.toml`) and `agent.rs` already
imports `hc::types::Terminal`; `Proc` is `agents::proc::Proc` (`pocketd/crates/agents/src/proc.rs`).
No Cargo change is needed.

## Rules

1. `pub fn run_id(t: &Terminal, kind: AgentKind, proc: &Proc) -> Option<String>` in `agent.rs`,
   re-exported from the `agents` crate next to `agent_from_terminal`.
2. Kind `Shell`: always `Some(format!("t{}", t.created_ms))`, whatever the foreground, and even
   with no `/proc`. Why: a shell's foreground changes with every command it runs.
3. Any other kind: `p<pid>-<started_ms>` with `pid = t.foreground.pid` and
   `started_ms = proc.started_ms(pid)`. No foreground: `None`. `started_ms` is `None`: `None`.
4. `AgentTable::replace` (state.rs) sets `agent.run_id = run_id(&t, agent.kind, &proc)` for each
   agent, after `agent.ask = ...` and before the agent is serialised, with one
   `let proc = Proc::system();` made before the loop. Tests inject `/proc` with
   `POCKET_PROC_ROOT`. Because the agent is serialised after this line, a changed run is
   reported as a change (`agents.changed`).
5. The id comes from `/proc` only, so two pocketd processes give the same id for the same agent.

## Expected values (computed by running the tests below)

`Proc::started_ms(pid) = btime * 1000 + ticks * 10` (100 ticks per second).

| btime (s) | pid | ticks after boot | kind | run_id |
|---|---|---|---|---|
| 1_796_812_400 | 9 | 360_250 | Claude | `p9-1796816002500` |
| 1_796_812_400 | 10 | 500 | Claude | `p10-1796812405000` |
| 1_796_812_400 | 9 | (no stat file) | Codex | `None` |
| any | (no foreground) | | Codex | `None` |
| (no /proc) | 9 | | Codex | `None` |
| any or none | 9 or 10 | any | Shell, `created_ms` 1000 | `t1000` |

In `chat_rebind.rs`, `fake_proc` boots at `T1/1000 - 3600` = 1_796_812_400 and takes seconds:
pid 11 at `3600 + 30` s gives `p11-1796816030000`; pid 12 at `3600 + 600` s gives
`p12-1796816600000`; a shell terminal with `created_ms: T1` gives `t1796816000000`.

## Steps

- [x] 1. Unit tests first. In `pocketd/crates/agents/src/agent.rs`, inside `mod tests`, insert
  this block right before `    #[test]\n    fn a_just_started_pocket_agent_is_not_a_shell() {`
  (style: the other tests in that module; `term` is the module's helper, `created_ms` 1000):

```rust
    /// A fake `/proc` in `dir`: boot at `btime` seconds, and `(pid, ticks after boot)`.
    fn fake_proc(dir: &std::path::Path, btime: u64, procs: &[(i32, u64)]) -> Proc {
        std::fs::write(dir.join("stat"), format!("cpu 0\nbtime {btime}\n")).unwrap();
        for (pid, ticks) in procs {
            let mut rest = vec!["0".to_string(); 30];
            rest[0] = "S".into();
            rest[19] = ticks.to_string();
            std::fs::create_dir_all(dir.join(pid.to_string())).unwrap();
            std::fs::write(
                dir.join(pid.to_string()).join("stat"),
                format!("{pid} (claude code) {}", rest.join(" ")),
            )
            .unwrap();
        }
        Proc::at(dir)
    }

    #[test]
    fn an_agents_run_is_its_process_and_its_start() {
        let dir = tempfile::tempdir().unwrap();
        let proc = fake_proc(dir.path(), 1_796_812_400, &[(9, 360_250), (10, 500)]);
        let t = term(
            json!({"foreground": {"pid": 9, "name": "claude", "argv": ["claude"], "cwd": "/w"}}),
        );
        assert_eq!(
            run_id(&t, AgentKind::Claude, &proc).as_deref(),
            Some("p9-1796816002500")
        );
        // Another process at the same address is another run.
        let t = term(
            json!({"foreground": {"pid": 10, "name": "claude", "argv": ["claude"], "cwd": "/w"}}),
        );
        assert_eq!(
            run_id(&t, AgentKind::Claude, &proc).as_deref(),
            Some("p10-1796812405000")
        );
    }

    #[test]
    fn a_run_is_unknown_without_a_foreground_or_a_start_time() {
        let dir = tempfile::tempdir().unwrap();
        let proc = fake_proc(dir.path(), 1_796_812_400, &[]);
        let no_stat = term(
            json!({"foreground": {"pid": 9, "name": "codex", "argv": ["codex"], "cwd": "/w"}}),
        );
        assert_eq!(run_id(&no_stat, AgentKind::Codex, &proc), None);
        assert_eq!(run_id(&term(json!({})), AgentKind::Codex, &proc), None);
        let no_proc = Proc::at(&dir.path().join("missing"));
        assert_eq!(run_id(&no_stat, AgentKind::Codex, &no_proc), None);
    }

    #[test]
    fn a_shells_run_is_its_terminal_whatever_it_runs() {
        let dir = tempfile::tempdir().unwrap();
        let proc = fake_proc(dir.path(), 1_796_812_400, &[(9, 100), (10, 200)]);
        let idle =
            term(json!({"foreground": {"pid": 9, "name": "zsh", "argv": ["zsh"], "cwd": "/w"}}));
        let busy = term(
            json!({"foreground": {"pid": 10, "name": "sleep", "argv": ["sleep", "9"], "cwd": "/w"}}),
        );
        assert_eq!(
            run_id(&idle, AgentKind::Shell, &proc).as_deref(),
            Some("t1000")
        );
        assert_eq!(
            run_id(&busy, AgentKind::Shell, &proc).as_deref(),
            Some("t1000")
        );
        // No /proc at all: a shell still has its run.
        let no_proc = Proc::at(&dir.path().join("missing"));
        assert_eq!(
            run_id(&idle, AgentKind::Shell, &no_proc).as_deref(),
            Some("t1000")
        );
    }

```

  Check: must fail to compile now (`run_id` and `Proc` not found):

```sh
(cd pocketd && cargo test -p agents --lib agent::tests)
```

- [x] 2. In `pocketd/crates/agents/src/agent.rs`, change the imports at the top from

```rust
use crate::{Agent, AgentKind, Phase};
use hc::types::Terminal;
```

  to

```rust
use crate::proc::Proc;
use crate::{Agent, AgentKind, Phase};
use hc::types::Terminal;
```

  and insert this function right before the line `/// Running a command when the foreground is not the shell itself.`:

```rust
/// Which run of an agent a terminal holds: `p<pid>-<started_ms>` of its foreground process,
/// so another agent started at the same address is another run. A shell's foreground
/// changes with every command, so a shell is its terminal: `t<created_ms>`. `None` when
/// there is no foreground or `/proc` cannot tell when it started.
pub fn run_id(t: &Terminal, kind: AgentKind, proc: &Proc) -> Option<String> {
    if kind == AgentKind::Shell {
        return Some(format!("t{}", t.created_ms));
    }
    let pid = t.foreground.as_ref()?.pid;
    let started_ms = proc.started_ms(pid)?;
    Some(format!("p{pid}-{started_ms}"))
}

```

  In `pocketd/crates/agents/src/lib.rs` change `pub use agent::agent_from_terminal;` to
  `pub use agent::{agent_from_terminal, run_id};`.

  Check:

```sh
(cd pocketd && cargo test -p agents --lib agent::tests)
```

- [x] 3. Integration tests. Append this to the end of `pocketd/crates/pocketd/tests/chat_rebind.rs`
  (helpers `fake_proc`, `with_pid`, `with_args`, `codex_terminal`, `rollout`, `written_at`, `T1`
  already exist in that file; style: `a_new_agent_in_the_terminal_never_shows_the_last_ones_chat`):

```rust

/// The run id of the agent at `terminal` in an `agents.subscribe` snapshot.
fn run_in(snapshot: &serde_json::Value, terminal: &str) -> serde_json::Value {
    snapshot["result"]["agents"]
        .as_array()
        .unwrap()
        .iter()
        .find(|a| a["terminal"] == terminal)
        .unwrap_or_else(|| panic!("no {terminal} in {snapshot}"))["run_id"]
        .clone()
}

#[test]
fn another_agent_at_the_address_is_another_run() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/runs";
    let proc_root = dir.path().join("proc");
    // Seconds after boot (T1 - 1 h): the first codex at T1 + 30 s, the next at T1 + 10 min.
    fake_proc(&proc_root, &[(11, 3600 + 30), (12, 3600 + 600)]);
    let hc = FakeHc::start(
        dir.path(),
        vec![with_pid(codex_terminal("t1", cwd, T1), 11)],
    );
    let root = proc_root.to_string_lossy().into_owned();
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    phone.hello();
    let snapshot = phone.call("agents.subscribe", json!({}));
    assert_eq!(run_in(&snapshot, "t1"), "p11-1796816030000", "{snapshot}");

    hc.set_terminals(vec![with_pid(codex_terminal("t1", cwd, T1), 12)]);
    let changed = phone.notification("agents.changed");
    assert_eq!(
        changed["params"]["upsert"][0]["run_id"], "p12-1796816600000",
        "{changed}"
    );
}

#[test]
fn the_same_process_is_the_same_run_on_every_connection() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/same";
    let proc_root = dir.path().join("proc");
    fake_proc(&proc_root, &[(11, 3600 + 30)]);
    let hc = FakeHc::start(
        dir.path(),
        vec![with_pid(codex_terminal("t1", cwd, T1), 11)],
    );
    let root = proc_root.to_string_lossy().into_owned();
    let mut first = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    first.hello();
    let a = first.call("agents.subscribe", json!({}));
    let mut second = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    second.hello();
    let b = second.call("agents.subscribe", json!({}));
    assert_eq!(run_in(&a, "t1"), "p11-1796816030000", "{a}");
    assert_eq!(run_in(&a, "t1"), run_in(&b, "t1"));
}

fn shell_terminal(pid: i32, name: &str) -> serde_json::Value {
    json!({
        "address": "t1", "argv": ["/usr/bin/zsh"], "cwd": "/w/sh", "created_ms": T1,
        "state": "live",
        "foreground": {"pid": pid, "name": name, "argv": [name], "cwd": "/w/sh"}
    })
}

#[test]
fn a_shell_is_the_same_run_whatever_it_runs() {
    let dir = tempfile::tempdir().unwrap();
    let proc_root = dir.path().join("proc");
    fake_proc(&proc_root, &[(11, 3600 + 30), (12, 3600 + 600)]);
    let hc = FakeHc::start(dir.path(), vec![shell_terminal(11, "zsh")]);
    let root = proc_root.to_string_lossy().into_owned();
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    phone.hello();
    let snapshot = phone.call("agents.subscribe", json!({}));
    assert_eq!(run_in(&snapshot, "t1"), "t1796816000000", "{snapshot}");

    // It runs a command: the foreground is another process, the shell the same run.
    hc.set_terminals(vec![shell_terminal(12, "sleep")]);
    let changed = phone.notification("agents.changed");
    assert_eq!(
        changed["params"]["upsert"][0]["phase"], "working",
        "{changed}"
    );
    assert_eq!(
        changed["params"]["upsert"][0]["run_id"], "t1796816000000",
        "{changed}"
    );
}

#[test]
fn a_resumed_agent_is_a_new_run_with_the_same_log() {
    let dir = tempfile::tempdir().unwrap();
    let cwd = "/w/resume-run";
    let proc_root = dir.path().join("proc");
    fake_proc(&proc_root, &[(11, 3600 + 30), (12, 3600 + 600)]);
    let old = rollout(
        dir.path(),
        "rollout-old.jsonl",
        cwd,
        "2026-12-09T11:34:00.000Z",
    );
    written_at(&old, T1 + 60_000);
    let hc = FakeHc::start(
        dir.path(),
        vec![with_pid(codex_terminal("t1", cwd, T1), 11)],
    );
    let root = proc_root.to_string_lossy().into_owned();
    let mut phone = Phone::start_with(dir.path(), &hc.path, &[("POCKET_PROC_ROOT", &root)]);
    phone.hello();
    let snapshot = phone.call("agents.subscribe", json!({}));
    assert_eq!(run_in(&snapshot, "t1"), "p11-1796816030000", "{snapshot}");
    let sub = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert!(
        sub["result"]["cursor"]["file"]
            .as_str()
            .unwrap()
            .ends_with("rollout-old.jsonl"),
        "{sub}"
    );

    // It quits and `codex resume --last` starts in the same terminal.
    hc.set_terminals(vec![with_args(
        with_pid(codex_terminal("t1", cwd, T1), 12),
        &["resume", "--last"],
    )]);
    let changed = phone.notification("agents.changed");
    assert_eq!(
        changed["params"]["upsert"][0]["run_id"], "p12-1796816600000",
        "{changed}"
    );
    let again = phone.call("chat.subscribe", json!({"terminal": "t1"}));
    assert!(
        again["result"]["cursor"]["file"]
            .as_str()
            .unwrap()
            .ends_with("rollout-old.jsonl"),
        "{again}"
    );
}
```

  If a function named `run_in` or `shell_terminal` already exists in the file, stop and report.

  Check: the four new tests must FAIL now (`run_id` is `null`):

```sh
(cd pocketd && cargo test -p pocketd --test chat_rebind run)
```

- [x] 4. In `pocketd/crates/pocketd/src/state.rs` change the import line

```rust
use agents::{agent_from_terminal, Agent, Ask};
```

  to

```rust
use agents::proc::Proc;
use agents::{agent_from_terminal, run_id, Agent, Ask};
```

  and in `AgentTable::replace` find

```rust
        let mut changes = Changes::default();
        for t in terminals {
            let Some(mut agent) = agent_from_terminal(&t) else {
                continue;
            };
            agent.ask = asks.get(&t.address).cloned();
```

  and replace it with

```rust
        let mut changes = Changes::default();
        let proc = Proc::system();
        for t in terminals {
            let Some(mut agent) = agent_from_terminal(&t) else {
                continue;
            };
            agent.ask = asks.get(&t.address).cloned();
            agent.run_id = run_id(&t, agent.kind, &proc);
```

  The next line (`let json = serde_json::to_string(&agent)...`) must stay after the new line.

  Check:

```sh
(cd pocketd && cargo test -p pocketd --test chat_rebind)
(cd pocketd && cargo test -p pocketd --bin pocketd state::)
(cd pocketd && cargo test -p pocketd --test serve --test activity --test ask)
```

- [x] 5. Format and lint:

```sh
(cd pocketd && cargo fmt && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
```

  Never add `#[allow(...)]`.

## Final check

```sh
set -e
(cd pocketd && cargo test -p agents --lib agent::tests)
(cd pocketd && cargo test -p pocketd --test chat_rebind)
(cd pocketd && cargo test -p pocketd --bin pocketd state::)
(cd pocketd && cargo test -p pocketd --test serve --test activity --test ask)
(cd pocketd && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
grep -q 'pub fn run_id(t: &Terminal, kind: AgentKind, proc: &Proc) -> Option<String>' pocketd/crates/agents/src/agent.rs
grep -q 'pub use agent::{agent_from_terminal, run_id};' pocketd/crates/agents/src/lib.rs
grep -q 'agent.run_id = run_id(&t, agent.kind, &proc);' pocketd/crates/pocketd/src/state.rs
grep -q 'fn a_resumed_agent_is_a_new_run_with_the_same_log' pocketd/crates/pocketd/tests/chat_rebind.rs
echo "03 OK"
```
