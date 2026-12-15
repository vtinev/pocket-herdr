# 04 — Every write is refused for a run that is no longer there (`AGENT_CHANGED`)

Release plan §2 "Guard every write". Names from `00-contracts.md`.

**Scope:** `pocketd/crates/pocketd/src/wire_io.rs`, `pocketd/crates/pocketd/src/serve.rs`,
`pocketd/crates/pocketd/tests/common/mod.rs`, `pocketd/crates/pocketd/tests/serve.rs`.
Do not touch anything else. Do not commit.

**Prerequisites:** plans 02 and 03 are done:

```sh
grep -q 'pub run_id: Option<String>,' pocketd/crates/agents/src/wire.rs && grep -q 'agent.run_id = run_id(&t, agent.kind, &proc);' pocketd/crates/pocketd/src/state.rs && echo "02+03 done"
```

## Rules

1. New error code in `wire_io.rs`, right after `LOG_UNREADABLE`:
   `pub const AGENT_CHANGED: i64 = -32044;`, message `"a new agent started here"`.
2. One method on `Session` in `serve.rs`: `async fn check_run(&self, t: &str, params: &Value) -> Result<(), RpcError>`.
   - `params["run_id"]` is not a string (missing, null, a number): return `Ok(())` at once. No hc
     call, not even `connected`. Behaviour is then exactly as today.
   - Otherwise: `connected(&self.hc)?`, then ONE hc call `terminal.list`, find the terminal whose
     `address == t`, build its agent with `agent_from_terminal`, and compute
     `agents::run_id(x, agent.kind, &Proc::system())`. Never read `self.table` here.
     Why: the cached table may still hold the old agent; the decision says a fresh read.
   - Terminal missing, `agent_from_terminal` gives `None`, `run_id` gives `None`, or the id differs
     from `params["run_id"]`: return `Err(RpcError::new(AGENT_CHANGED, "a new agent started here"))`.
3. `check_run` is the FIRST thing each write does after reading its `terminal` param, before any
   other param check, cache lookup or hc call: `agent.send`, `agent.interrupt`, `agent.end`,
   `agent.set_model`, `ask.answer` (both the single `choice_id` and the many `choice_ids` form go
   through `fn answer`), `agent.keys`, `agent.put`. Note: `ask.answer`, `agent.send` and
   `agent.set_model` are dispatched before `let hc = connected(&self.hc)?;` in `dispatch`
   (they call `self.answer`, `self.send`, `self.set_model`), so their check goes inside those
   three functions; the other four are arms of the `match method` in `dispatch`.
4. On refusal the only hc request made is that one `terminal.list`: nothing typed, no keys, no
   kill, no put, no screen read.

## Test support (fake hc)

The fake hc in `tests/common/mod.rs` records some calls (`keys_sent`, `kills`, `puts`, `raw_sent`,
`reads`) but not every method. Add:
- `calls: Mutex<Vec<String>>` in `struct Shared`, filled with the `method` of every request, on
  plain connections (`serve_hc`) and framed ones (`serve_framed`, channel 0);
- `pub fn calls(&self) -> Vec<String>`;
- `pub fn replace_terminals_quietly(&self, terminals: Vec<Value>)`: changes what `terminal.list`
  returns WITHOUT the event that `set_terminals` sends, so pocketd's table keeps the old agent.

After `hello`, pocketd starts a desk-layout task on its own connection that sends `hello` and one
`terminal.list` (see `crate::layout::sync`). The tests wait for that `terminal.list` before
counting, so it never lands inside a counted window.

## Expected values (computed by running the tests)

The tests' fake `/proc` boots at 1_796_812_400 s and starts pid 1 at `3600 + 30` s after boot,
so the current run of `claude_terminal("t1", ...)` (pid 1) is `p1-1796816030000`.
`p1-1796816000000` is a stale id. pid 2 has no stat file, so its run is unknown (`None`).

| Case | Expected |
|---|---|
| each of the 8 writes, `run_id: "p1-1796816000000"` | error -32044, calls since = `["terminal.list"]` |
| table still holds pid 1, hc now says pid 2, `run_id: "p1-1796816030000"` | same refusal |
| terminal gone from hc, same id | same refusal |
| `agent.interrupt` with `"p1-1796816030000"` | `{}`, calls since = `["terminal.list", "terminal.interrupt"]` |
| `agent.interrupt` without `run_id` | `{}`, calls since = `["terminal.interrupt"]` |
| `agent.end` with `"p1-1796816030000"` | `{}`, one kill |

## Steps

- [x] 1. Fake hc support, in `pocketd/crates/pocketd/tests/common/mod.rs`:

  a. In `struct Shared`, right before the comment line that starts with
  `/// The hc error kind and message` (above the field `kill_error`), add:

```rust
    /// The method of every request, plain or framed, in order.
    calls: Mutex<Vec<String>>,
```

  b. In `impl FakeHc`, right before the doc comment of `pub fn set_screens` (the line that
  starts with `/// The screens`), add:

```rust
    /// Change what hc reports without telling subscribers: pocketd's table keeps the old.
    pub fn replace_terminals_quietly(&self, terminals: Vec<Value>) {
        *self.shared.terminals.lock().unwrap() = terminals;
    }

    /// The method of every request so far, plain or framed, in order.
    pub fn calls(&self) -> Vec<String> {
        self.shared.calls.lock().unwrap().clone()
    }

```

  c. In `fn serve_framed`, find `let req: Value = serde_json::from_slice(&payload).unwrap();` and
  add right after it:

```rust
                shared
                    .calls
                    .lock()
                    .unwrap()
                    .push(req["method"].as_str().unwrap_or_default().to_string());
```

  d. In `fn serve_hc`, find `let req: Value = serde_json::from_str(&line).unwrap();` and add
  right after it:

```rust
        shared
            .calls
            .lock()
            .unwrap()
            .push(req["method"].as_str().unwrap_or_default().to_string());
```

  Check (everything still passes):

```sh
(cd pocketd && cargo test -p pocketd --test serve)
```

- [x] 2. Tests. Append to the end of `pocketd/crates/pocketd/tests/serve.rs` (style:
  `end_kills_the_terminal` in the same file):

```rust

/// A fake `/proc` in `dir`: boot at 2026-12-09T10:33:20Z, `pid` started `secs` after boot.
/// Returns its path for `POCKET_PROC_ROOT`.
fn proc_with(dir: &std::path::Path, pid: i32, secs: u64) -> String {
    let root = dir.join("proc");
    std::fs::create_dir_all(root.join(pid.to_string())).unwrap();
    std::fs::write(root.join("stat"), "btime 1796812400\n").unwrap();
    let mut rest = vec!["0".to_string(); 30];
    rest[0] = "S".into();
    rest[19] = (secs * 100).to_string();
    std::fs::write(
        root.join(pid.to_string()).join("stat"),
        format!("{pid} (claude) {}", rest.join(" ")),
    )
    .unwrap();
    root.to_string_lossy().into_owned()
}

/// pocketd after `hello`, once the desk layout's own `terminal.list` (on its own
/// connection) is in: what follows in `hc.calls()` is the phone's doing.
fn settled_phone(dir: &std::path::Path, hc: &FakeHc, env: &[(&str, &str)]) -> Phone {
    let mut phone = Phone::start_with(dir, &hc.path, env);
    phone.hello();
    assert!(hc.wait_until(|h| h.calls().iter().any(|c| c == "terminal.list")));
    phone
}

/// Every write, with a run id that is not the terminal's.
fn writes_with(run: &str) -> Vec<(&'static str, serde_json::Value)> {
    vec![
        (
            "agent.send",
            json!({"terminal": "t1", "text": "hello there", "run_id": run}),
        ),
        ("agent.interrupt", json!({"terminal": "t1", "run_id": run})),
        ("agent.end", json!({"terminal": "t1", "run_id": run})),
        (
            "agent.set_model",
            json!({"terminal": "t1", "id": "opus", "run_id": run}),
        ),
        (
            "ask.answer",
            json!({"terminal": "t1", "ask_id": "0123456789abcdef", "choice_id": "1", "run_id": run}),
        ),
        (
            "ask.answer",
            json!({"terminal": "t1", "ask_id": "0123456789abcdef", "choice_ids": ["1"], "run_id": run}),
        ),
        (
            "agent.keys",
            json!({"terminal": "t1", "keys": ["down"], "run_id": run}),
        ),
        (
            "agent.put",
            json!({"terminal": "t1", "name": "a.txt", "data": "aGk=", "run_id": run}),
        ),
    ]
}

fn assert_refused_after_one_list(phone: &mut Phone, hc: &FakeHc, run: &str) {
    for (method, params) in writes_with(run) {
        let before = hc.calls().len();
        let r = phone.call(method, params.clone());
        assert_eq!(r["error"]["code"], -32044, "{method} {params}: {r}");
        assert_eq!(r["error"]["message"], "a new agent started here", "{r}");
        assert_eq!(hc.calls()[before..], ["terminal.list"], "{method} {params}");
    }
    assert!(hc.keys_sent().is_empty() && hc.kills().is_empty() && hc.puts().is_empty());
    assert!(hc.raw_sent().is_empty(), "{:?}", hc.raw_sent());
}

#[test]
fn a_write_for_another_run_is_refused_before_anything_is_done() {
    let dir = tempfile::tempdir().unwrap();
    let root = proc_with(dir.path(), 1, 3600 + 30);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/app", "idle")]);
    let mut phone = settled_phone(dir.path(), &hc, &[("POCKET_PROC_ROOT", &root)]);
    assert_refused_after_one_list(&mut phone, &hc, "p1-1796816000000");
}

#[test]
fn the_cached_table_never_lets_an_old_run_write() {
    let dir = tempfile::tempdir().unwrap();
    let root = proc_with(dir.path(), 1, 3600 + 30);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/app", "idle")]);
    let mut phone = settled_phone(dir.path(), &hc, &[("POCKET_PROC_ROOT", &root)]);
    let snapshot = phone.call("agents.subscribe", json!({}));
    let seen = snapshot["result"]["agents"][0]["run_id"]
        .as_str()
        .unwrap()
        .to_string();
    assert_eq!(seen, "p1-1796816030000");

    // Another agent now runs there (pid 2, no start time); no event tells pocketd.
    let mut next = claude_terminal("t1", "/w/app", "idle");
    next["foreground"]["pid"] = json!(2);
    hc.replace_terminals_quietly(vec![next]);
    assert_refused_after_one_list(&mut phone, &hc, &seen);

    // The terminal is gone: refused the same way.
    hc.replace_terminals_quietly(vec![]);
    assert_refused_after_one_list(&mut phone, &hc, &seen);
}

#[test]
fn a_write_for_the_current_run_or_none_goes_ahead() {
    let dir = tempfile::tempdir().unwrap();
    let root = proc_with(dir.path(), 1, 3600 + 30);
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/app", "idle")]);
    let mut phone = settled_phone(dir.path(), &hc, &[("POCKET_PROC_ROOT", &root)]);

    let before = hc.calls().len();
    let r = phone.call(
        "agent.interrupt",
        json!({"terminal": "t1", "run_id": "p1-1796816030000"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(
        hc.calls()[before..],
        ["terminal.list", "terminal.interrupt"]
    );

    // No run id: as before, with no extra read.
    let before = hc.calls().len();
    let r = phone.call("agent.interrupt", json!({"terminal": "t1"}));
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(hc.calls()[before..], ["terminal.interrupt"]);

    let r = phone.call(
        "agent.end",
        json!({"terminal": "t1", "run_id": "p1-1796816030000"}),
    );
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(hc.kills(), vec![json!({"terminal": "t1"})]);
}
```

  Check: the two refusal tests must FAIL now (no -32044); the third may pass already:

```sh
(cd pocketd && cargo test -p pocketd --test serve run)
```

- [x] 3. In `pocketd/crates/pocketd/src/wire_io.rs`, after the line
  `pub const LOG_UNREADABLE: i64 = -32043;` add:

```rust
/// A write named a run (`run_id`) that is no longer the terminal's: another agent started
/// there, or it ended. Nothing was done.
pub const AGENT_CHANGED: i64 = -32044;
```

- [x] 4. In `pocketd/crates/pocketd/src/serve.rs`, add the method inside `impl Session`, right
  before the doc comment line `    /// The check before anything the person types into an agent's own terminal: the`
  (that comment belongs to the existing `fn guard`, which stays as it is):

```rust
    /// A write that names the run the phone saw (`run_id`) goes ahead only while that run
    /// is still the terminal's: hc's terminal list and `/proc` are read now, never the
    /// cached table. Without `run_id` nothing is read and nothing refused.
    async fn check_run(&self, t: &str, params: &Value) -> Result<(), RpcError> {
        let Some(want) = params.get("run_id").and_then(Value::as_str) else {
            return Ok(());
        };
        let hc = connected(&self.hc)?;
        let list: hc::types::ListResult = hc
            .call("terminal.list", json!({}))
            .await
            .map_err(|e| hc_error(&e))?;
        let now = list
            .terminals
            .iter()
            .find(|x| x.address == t)
            .and_then(|x| agents::run_id(x, agent_from_terminal(x)?.kind, &Proc::system()));
        if now.as_deref() != Some(want) {
            return Err(RpcError::new(AGENT_CHANGED, "a new agent started here"));
        }
        Ok(())
    }

```

  `Proc`, `agent_from_terminal` and `AGENT_CHANGED` (through `use crate::wire_io::*;`) are already
  in scope.

- [x] 5. Call it first in every write. Seven places in `serve.rs`; in each, add exactly one line
  right after the `let t = ...` line shown, and change nothing else:

  | Where | Existing line | Add after it |
  |---|---|---|
  | `dispatch`, arm `"agent.interrupt" => {` | `let t = param_str(params, "terminal")?;` | `self.check_run(t, params).await?;` |
  | `dispatch`, arm `"agent.end" => {` | `let t = param_str(params, "terminal")?;` | `self.check_run(t, params).await?;` |
  | `dispatch`, arm `"agent.put" => {` | `let t = param_str(params, "terminal")?;` | `self.check_run(t, params).await?;` |
  | `dispatch`, arm `"agent.keys" => {` | `let t = param_str(params, "terminal")?;` | `self.check_run(t, params).await?;` |
  | `async fn send(` | `let t = param_str(params, "terminal")?.to_string();` | `self.check_run(&t, params).await?;` |
  | `async fn set_model(` | `let t = param_str(params, "terminal")?.to_string();` | `self.check_run(&t, params).await?;` |
  | `async fn answer(` | `let t = param_str(params, "terminal")?;` | `self.check_run(t, params).await?;` |

  Do not add it to `agent.start`, `agent.models`, `screen.read`, `chat.*` or `fs.*`: they are not
  in the list. Do not call it from the existing `fn guard`.

  Check:

```sh
(cd pocketd && cargo test -p pocketd --test serve)
grep -c 'self.check_run(' pocketd/crates/pocketd/src/serve.rs
```

  The grep must print `7`.

- [x] 6. Run the other suites that drive these writes, then format and lint:

```sh
(cd pocketd && cargo test -p pocketd --test ask --test send_confirm --test models --test chat_rebind)
(cd pocketd && cargo fmt && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
```

  If a test fails, the `check_run` line is not right after `let t = ...`, or something else was
  changed. Never add `#[allow(...)]`; `tests/common/mod.rs` already has `#![allow(dead_code)]` at
  its top, leave that line as it is and add no other.

## Final check

```sh
set -e
(cd pocketd && cargo test -p pocketd --test serve)
(cd pocketd && cargo test -p pocketd --test ask --test send_confirm --test models --test chat_rebind)
(cd pocketd && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
grep -q 'pub const AGENT_CHANGED: i64 = -32044;' pocketd/crates/pocketd/src/wire_io.rs
grep -q 'async fn check_run(&self, t: &str, params: &Value) -> Result<(), RpcError>' pocketd/crates/pocketd/src/serve.rs
test "$(grep -c 'self.check_run(' pocketd/crates/pocketd/src/serve.rs)" -eq 7
grep -q '"a new agent started here"' pocketd/crates/pocketd/src/serve.rs
grep -q 'pub fn replace_terminals_quietly' pocketd/crates/pocketd/tests/common/mod.rs
grep -q 'fn the_cached_table_never_lets_an_old_run_write' pocketd/crates/pocketd/tests/serve.rs
echo "04 OK"
```
