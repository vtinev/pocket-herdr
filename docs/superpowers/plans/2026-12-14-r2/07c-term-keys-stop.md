# 07c. `term_keys`, `term_interrupt`, `term_kill`: the last herdr-core writes behind the facade

**Scope:** `pocketd/crates/pocketd/src/serve.rs`, `pocketd/crates/pocketd/tests/tmux.rs`.
Do not touch anything else. Do not commit.

Executes the last part of the "Session facade" row of `00-contracts.md` on `Session`:
`term_keys(&self, t: &str, keys: &[String]) -> Result<(), RpcError>`,
`term_interrupt(&self, t: &str) -> Result<(), RpcError>`,
`term_kill(&self, t: &str) -> Result<(), RpcError>`. A `tmux-` address goes to tmux (plans 19
and 21 fill those in; until then `UNSUPPORTED`), anything else to herdr-core exactly as before.
Read `docs/answering.md` once before this plan: the answer path's presses move here.

**Prerequisites:** plan 07b is done (must print `ok`):

```sh
grep -q 'async fn term_type(&self, t: &str, bytes: &\[u8\]) -> Result<(), (RpcError, bool)>' pocketd/crates/pocketd/src/serve.rs && grep -q 'async fn send_keys(&self, t: &str, keys: Value)' pocketd/crates/pocketd/src/serve.rs && echo ok
```

`serve.rs` is about 2,800 lines: never read it whole. Every change is made by the script in
step 2, which checks each piece of old text first and writes nothing unless all match.

## Rules

1. Each of the three methods: when `t` starts with `tmux-`, return `unsupported(<name>)` with
   `keys`, `interrupt`, `end` respectively, and do nothing. Else `connected(&self.hc)?`, then the
   same herdr-core call as today (`terminal.keys {terminal, keys}`, `terminal.interrupt
   {terminal}`, `terminal.kill {terminal}`), error mapped by `hc_error`.
2. Call sites: the `agent.interrupt` and `agent.end` arms (which then no longer need their own
   `let hc = connected(&self.hc)?;`), `agent.keys`' `terminal.keys` fallback (its `hc` stays: the
   arm's `guard` uses it), `answer`'s two presses (its two `let hc = connected(&self.hc)?;` go),
   and `send_keys`, which is removed: its four callers call `term_keys` with a `Vec<String>` or
   `&[String]` of the same key names.
3. herdr-core behaviour is byte-identical: every existing test passes unchanged.
4. After this plan no herdr-core `terminal.read/keys/interrupt/kill` and no `hc::type_bytes`
   is called from `serve.rs` outside the five `term_*` methods, except the live read in
   `poll_live`'s spawned task (plan 12 handles tmux there). `screen.rs` stays herdr-core only.

## Steps

- [ ] 1. **Add the failing test.** Append at the end of `pocketd/crates/pocketd/tests/tmux.rs`:

```rust

#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {
    let dir = tempfile::tempdir().unwrap();
    let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), "tmux");
    phone.hello();
    let r = phone.call("agent.interrupt", json!({"terminal": "tmux-3"}));
    assert_unsupported(&r, "interrupt");
    let r = phone.call("agent.end", json!({"terminal": "tmux-3"}));
    assert_unsupported(&r, "end");

    // With herdr-core too, its own terminals still stop and end there.
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/a", "working")]);
    let mut phone = serve_with(dir.path(), &hc.path, "both");
    phone.hello();
    let r = phone.call("agent.end", json!({"terminal": "tmux-3"}));
    assert_unsupported(&r, "end");
    let r = phone.call("agent.interrupt", json!({"terminal": "t1"}));
    assert_eq!(r["result"], json!({}), "{r}");
    assert!(hc.calls().iter().any(|c| c == "terminal.interrupt"));
    let r = phone.call("agent.end", json!({"terminal": "t1"}));
    assert_eq!(r["result"], json!({}), "{r}");
    assert_eq!(hc.kills(), vec![json!({"terminal": "t1"})]);
}
```

  Check: it fails (today `agent.interrupt` on `tmux-3` asks herdr-core: -32030, not -32045):

```sh
(cd pocketd && cargo test -p pocketd --test tmux a_tmux_pane_cannot_be_stopped_or_ended_yet) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **Apply the changes.** Run this from the repo root exactly as written. If it stops
  with "expected N match(es), found M; nothing written", the file is not in the state this
  plan expects: stop and report; do not edit around it.

```sh
python3 -I - <<'PY'
import pathlib, sys

SERVE = pathlib.Path("pocketd/crates/pocketd/src/serve.rs")


DONE = {}


def apply(path, edits):
    # Checks every edit first; nothing is written unless all of them, in every file, match.
    text = DONE.get(path, path.read_text())
    for n, (old, new, count) in enumerate(edits, 1):
        found = text.count(old)
        if found != count:
            sys.exit(f"{path} edit {n}: expected {count} match(es), found {found}; nothing written:\n{old}")
        text = text.replace(old, new)
    DONE[path] = text


apply(SERVE, [
    # 1. agent.interrupt and agent.end: through the facade, no handle of their own.
    (
        """                let hc = connected(&self.hc)?;
                hc.call::<Value>("terminal.interrupt", json!({"terminal": t}))
                    .await
                    .map_err(|e| hc_error(&e))?;
                Ok(json!({}))
""",
        """                self.term_interrupt(t).await?;
                Ok(json!({}))
""",
        1,
    ),
    (
        """                let hc = connected(&self.hc)?;
                hc.call::<Value>("terminal.kill", json!({"terminal": t}))
                    .await
                    .map_err(|e| hc_error(&e))?;
                Ok(json!({}))
""",
        """                self.term_kill(t).await?;
                Ok(json!({}))
""",
        1,
    ),
    # 2. agent.keys' slow fallback (its guard still needs the handle).
    (
        """                    hc.call::<Value>("terminal.keys", json!({"terminal": t, "keys": keys}))
                        .await
                        .map_err(|e| hc_error(&e))?;
                }
                Ok(json!({}))
""",
        """                    self.term_keys(t, &keys).await?;
                }
                Ok(json!({}))
""",
        1,
    ),
    # 3. answer: both presses through the facade; its two handles are not needed any more.
    (
        """        let hc = connected(&self.hc)?;
        let mut keys = keys.clone();
""",
        """        let mut keys = keys.clone();
""",
        1,
    ),
    (
        """            if !keys.is_empty() {
                hc.call::<Value>("terminal.keys", json!({"terminal": t, "keys": keys}))
                    .await
                    .map_err(|e| hc_error(&e))?;
            }
""",
        """            if !keys.is_empty() {
                self.term_keys(t, &keys).await?;
            }
""",
        1,
    ),
    (
        """        let hc = connected(&self.hc)?;
        // Marked answered before the send""",
        """        // Marked answered before the send""",
        1,
    ),
    (
        """        if hc
            .call::<Value>("terminal.keys", json!({"terminal": t, "keys": keys}))
            .await
            .is_err()
        {
""",
        """        if self.term_keys(t, &keys).await.is_err() {
""",
        1,
    ),
    # 4. send_keys goes: its four callers call term_keys with a list of key names.
    (
        "        self.send_keys(t, json!(opener)).await?;\n",
        "        self.term_keys(t, &opener).await?;\n",
        1,
    ),
    (
        """                    let keys = vec![dir; goal.abs_diff(state.cursor)];
                    self.send_keys(t, json!(keys)).await?;
""",
        """                    let keys = vec![dir.to_string(); goal.abs_diff(state.cursor)];
                    self.term_keys(t, &keys).await?;
""",
        1,
    ),
    (
        """self.send_keys(t, json!(["space"]))""",
        """self.term_keys(t, &["space".to_string()])""",
        1,
    ),
    (
        """self.send_keys(t, json!(["enter"]))""",
        """self.term_keys(t, &["enter".to_string()])""",
        1,
    ),
    (
        """    async fn send_keys(&self, t: &str, keys: Value) -> Result<(), RpcError> {
        let hc = connected(&self.hc)?;
        hc.call::<Value>("terminal.keys", json!({"terminal": t, "keys": keys}))
            .await
            .map_err(|e| hc_error(&e))?;
        Ok(())
    }

""",
        "",
        1,
    ),
    # 5. the three facade methods, right after term_type.
    (
        """            .map_err(|(e, landed)| (hc_error(&e), landed))
    }
""",
        """            .map_err(|(e, landed)| (hc_error(&e), landed))
    }

    /// Presses named keys (`down`, `space`, `enter` ...) on `t`. herdr-core presses each
    /// after a quiet moment. A `tmux-` address is a tmux pane.
    async fn term_keys(&self, t: &str, keys: &[String]) -> Result<(), RpcError> {
        if t.starts_with("tmux-") {
            return Err(unsupported("keys"));
        }
        connected(&self.hc)?
            .call::<Value>("terminal.keys", json!({"terminal": t, "keys": keys}))
            .await
            .map_err(|e| hc_error(&e))?;
        Ok(())
    }

    /// Stops what the agent on `t` is doing (herdr-core: its own interrupt key).
    async fn term_interrupt(&self, t: &str) -> Result<(), RpcError> {
        if t.starts_with("tmux-") {
            return Err(unsupported("interrupt"));
        }
        connected(&self.hc)?
            .call::<Value>("terminal.interrupt", json!({"terminal": t}))
            .await
            .map_err(|e| hc_error(&e))?;
        Ok(())
    }

    /// Ends the terminal `t` and what runs in it.
    async fn term_kill(&self, t: &str) -> Result<(), RpcError> {
        if t.starts_with("tmux-") {
            return Err(unsupported("end"));
        }
        connected(&self.hc)?
            .call::<Value>("terminal.kill", json!({"terminal": t}))
            .await
            .map_err(|e| hc_error(&e))?;
        Ok(())
    }
""",
        1,
    ),
])

for path, text in DONE.items():
    path.write_text(text)
    print(f"{path}: written")
PY
```

  Check: it builds with no warning (the first command prints nothing) and the new test passes:

```sh
(cd pocketd && cargo build -p pocketd 2>&1 | grep -E '^(warning|error)' ; true)
(cd pocketd && cargo test -p pocketd --test tmux)
```

- [ ] 3. **Format, lint, and prove herdr-core did not move.** Run `(cd pocketd && cargo fmt)`,
  then `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then the whole suite
  `(cd pocketd && cargo test)`. Every existing test must pass unchanged. If one fails, compare
  `serve.rs` with the edits of step 2; never change a test and never add `#[allow(...)]`.

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
grep -q 'async fn term_keys(&self, t: &str, keys: &\[String\]) -> Result<(), RpcError>' pocketd/crates/pocketd/src/serve.rs
grep -q 'async fn term_interrupt(&self, t: &str) -> Result<(), RpcError>' pocketd/crates/pocketd/src/serve.rs
grep -q 'async fn term_kill(&self, t: &str) -> Result<(), RpcError>' pocketd/crates/pocketd/src/serve.rs
! grep -n 'fn send_keys\|self.send_keys(' pocketd/crates/pocketd/src/serve.rs
test "$(grep -c '"terminal.keys"' pocketd/crates/pocketd/src/serve.rs)" -eq 1
test "$(grep -c '"terminal.interrupt"' pocketd/crates/pocketd/src/serve.rs)" -eq 1
test "$(grep -c '"terminal.kill"' pocketd/crates/pocketd/src/serve.rs)" -eq 1
test "$(grep -c 'connected(&self.hc)' pocketd/crates/pocketd/src/serve.rs)" -eq 12
grep -q 'fn a_tmux_pane_cannot_be_stopped_or_ended_yet' pocketd/crates/pocketd/tests/tmux.rs
echo "plan 07c ok"
```
