# 07a. `term_read`: every screen read of `serve.rs` through one method

**Scope:** `pocketd/crates/pocketd/src/serve.rs`, `pocketd/crates/pocketd/src/wire_io.rs`,
`pocketd/crates/pocketd/tests/tmux.rs`.
Do not touch anything else. Do not commit.

Executes the first part of the "Session facade" row of `00-contracts.md`:
`term_read(&self, t: &str, lines: u64) -> Result<String, RpcError>` on `Session`. A `tmux-`
address goes to tmux, anything else to herdr-core exactly as before. tmux reading comes in plan
12; until then the tmux branch answers `UNSUPPORTED` (-32045, new in `wire_io.rs`).

**Prerequisites:** plan 06 is done (must print `ok`):

```sh
grep -q 'fn ready(&self) -> Result<(), RpcError>' pocketd/crates/pocketd/src/serve.rs && grep -q 'fn serve_with' pocketd/crates/pocketd/tests/tmux.rs && ! grep -q 'fn term_read' pocketd/crates/pocketd/src/serve.rs && echo ok
```

`serve.rs` is about 2,800 lines: never read it whole. Every change to it is made by the script
in step 2, which checks each piece of old text first and writes nothing unless all match.

## Rules

1. `term_read(t, lines)`: when `t` starts with `tmux-`, return `unsupported("screen")`. Else
   `connected(&self.hc)?`, call herdr-core `terminal.read` with `{"terminal": t, "lines": lines}`,
   map its error with `hc_error`, return the text. This is exactly what every call site did.
2. `unsupported(capability)` (a free function next to `unsure`): `RpcError` with code
   `UNSUPPORTED`, data `{"capability": <capability>}`, message
   `"Model control isn't available for tmux yet"` for `model`, else `"Not available for tmux yet"`.
3. Every herdr-core `terminal.read` in `Session` goes through `term_read`: the `screen.read`
   arm, `read_text` (now `read_text(&self, t) -> Result<String, RpcError>`, a one-line wrapper
   with `SCREEN_READ_LINES`), `guard`'s screen read, `answer`'s, `read_prompt`, `read_asks`.
   Their callers only test `is_ok`/`is_err` or map the error away, so they do not change.
4. Functions whose `hc: &Hc` parameter was only used for reading lose it (clippy `-D warnings`
   rejects unused parameters' callers otherwise): `read_text`, `read_until`, `open_model_picker`,
   `set_opencode_model`. `guard`, `model_ready`, `send_line`, `submit` keep theirs (`guard`
   still asks herdr-core for `terminal.list`).
5. Left alone on purpose: the read inside `poll_live`'s spawned task (it opens its own
   herdr-core connection off the session loop; plan 12 gives tmux its own live read) and
   `screen.rs` (the streaming attach stays herdr-core only in section A).
6. herdr-core behaviour is byte-identical: every existing test passes unchanged.

## Steps

- [ ] 1. **Add the failing test.** Append at the end of `pocketd/crates/pocketd/tests/tmux.rs`:

```rust

/// `UNSUPPORTED` for `capability`, as a tmux pane answers until its backend can do it.
fn assert_unsupported(r: &Value, capability: &str) {
    assert_eq!(r["error"]["code"], -32045, "{r}");
    assert_eq!(r["error"]["message"], "Not available for tmux yet", "{r}");
    assert_eq!(r["error"]["data"], json!({"capability": capability}), "{r}");
}

#[test]
fn a_tmux_pane_cannot_be_read_yet() {
    let dir = tempfile::tempdir().unwrap();
    for backend in ["tmux", "both"] {
        let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), backend);
        phone.hello();
        let r = phone.call("screen.read", json!({"terminal": "tmux-3"}));
        assert_unsupported(&r, "screen");
    }
    // A herdr-core terminal is still read from herdr-core.
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/a", "working")]);
    let mut phone = serve_with(dir.path(), &hc.path, "both");
    phone.hello();
    let r = phone.call("screen.read", json!({"terminal": "t1"}));
    assert!(r["result"]["text"].is_string(), "{r}");
    assert_eq!(hc.reads(), [("t1".to_string(), 0)]);
}
```

  Check: it fails (today `screen.read` on `tmux-3` asks herdr-core: -32030, not -32045):

```sh
(cd pocketd && cargo test -p pocketd --test tmux a_tmux_pane_cannot_be_read_yet) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **Apply the changes.** Run this from the repo root exactly as written. If it stops
  with "expected N match(es), found M; nothing written", the files are not in the state this
  plan expects: stop and report; do not edit around it.

```sh
python3 -I - <<'PY'
import pathlib, sys

SERVE = pathlib.Path("pocketd/crates/pocketd/src/serve.rs")
WIRE = pathlib.Path("pocketd/crates/pocketd/src/wire_io.rs")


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


apply(WIRE, [
    (
        "pub const AGENT_CHANGED: i64 = -32044;\n",
        "pub const AGENT_CHANGED: i64 = -32044;\n"
        "/// The agent's backend cannot do this (yet): data `{\"capability\": <name>}`, the\n"
        "/// message says why.\n"
        "pub const UNSUPPORTED: i64 = -32045;\n",
        1,
    ),
])

apply(SERVE, [
    # 1. screen.read: through the facade.
    (
        """                let hc = connected(&self.hc)?;
                let lines = params["lines"].as_u64().unwrap_or(SCREEN_READ_LINES);
                let read: hc::types::ReadResult = hc
                    .call("terminal.read", json!({"terminal": t, "lines": lines}))
                    .await
                    .map_err(|e| hc_error(&e))?;
                Ok(json!({"text": read.text, "screen_hash": screen_hash(&read.text)}))
""",
        """                let lines = params["lines"].as_u64().unwrap_or(SCREEN_READ_LINES);
                let text = self.term_read(t, lines).await?;
                Ok(json!({"text": text, "screen_hash": screen_hash(&text)}))
""",
        1,
    ),
    # 2. read_text: no herdr-core handle, an RpcError (every caller ignores its kind).
    ("read_text(hc, ", "read_text(", 6),
    (
        """    async fn read_text(&self, hc: &Hc, t: &str) -> Result<String, HcError> {
        let read: hc::types::ReadResult = hc
            .call(
                "terminal.read",
                json!({"terminal": t, "lines": SCREEN_READ_LINES}),
            )
            .await?;
        Ok(read.text)
    }
""",
        """    async fn read_text(&self, t: &str) -> Result<String, RpcError> {
        self.term_read(t, SCREEN_READ_LINES).await
    }

    /// The screen of `t` with its last `lines` of scrollback (0: the visible screen). A
    /// `tmux-` address is a tmux pane; anything else is read from herdr-core as before.
    async fn term_read(&self, t: &str, lines: u64) -> Result<String, RpcError> {
        if t.starts_with("tmux-") {
            return Err(unsupported("screen"));
        }
        let read: hc::types::ReadResult = connected(&self.hc)?
            .call("terminal.read", json!({"terminal": t, "lines": lines}))
            .await
            .map_err(|e| hc_error(&e))?;
        Ok(read.text)
    }
""",
        1,
    ),
    # 3. read_until, open_model_picker and set_opencode_model only read: no handle.
    ("read_until(hc, ", "read_until(", 8),
    (
        "    async fn read_until(&self, hc: &Hc, t: &str, done: impl Fn(&str) -> bool) -> Option<String> {\n",
        "    async fn read_until(&self, t: &str, done: impl Fn(&str) -> bool) -> Option<String> {\n",
        1,
    ),
    ("open_model_picker(hc, ", "open_model_picker(", 3),
    (
        """    async fn open_model_picker(
        &self,
        hc: &Hc,
        t: &str,
""",
        """    async fn open_model_picker(
        &self,
        t: &str,
""",
        1,
    ),
    ("set_opencode_model(hc, ", "set_opencode_model(", 1),
    (
        "    async fn set_opencode_model(&self, hc: &Hc, t: &str, id: &str) -> Result<Value, RpcError> {\n",
        "    async fn set_opencode_model(&self, t: &str, id: &str) -> Result<Value, RpcError> {\n",
        1,
    ),
    # 4. guard reads the screen through the facade (its terminal.list stays herdr-core's).
    (
        """        let now: hc::types::ReadResult = hc
            .call(
                "terminal.read",
                json!({"terminal": t, "lines": SCREEN_READ_LINES}),
            )
            .await
            .map_err(|e| hc_error(&e))?;
""",
        """        let now = self.term_read(t, SCREEN_READ_LINES).await?;
""",
        1,
    ),
    ("        if parse_prompt(agent.kind, &now.text).is_some() {\n",
     "        if parse_prompt(agent.kind, &now).is_some() {\n", 1),
    ("                Some(h) if h == screen_hash(&now.text) => Ok(true),\n",
     "                Some(h) if h == screen_hash(&now) => Ok(true),\n", 1),
    # 5. answer's read of the visible screen.
    (
        """        let hc = connected(&self.hc)?;
        // What is on screen now, not what the phone saw.
        let read: hc::types::ReadResult = hc
            .call("terminal.read", json!({"terminal": t, "lines": 0}))
            .await
            .map_err(|e| hc_error(&e))?;
        let prompt = match parse_prompt(kind, &read.text) {
""",
        """        // What is on screen now, not what the phone saw.
        let text = self.term_read(t, 0).await?;
        let prompt = match parse_prompt(kind, &text) {
""",
        1,
    ),
    # 6. read_prompt.
    (
        """        let read: hc::types::ReadResult = connected(&self.hc)?
            .call("terminal.read", json!({"terminal": t, "lines": 0}))
            .await
            .map_err(|e| hc_error(&e))?;
        Ok(parse_prompt(kind, &read.text))
""",
        """        let text = self.term_read(t, 0).await?;
        Ok(parse_prompt(kind, &text))
""",
        1,
    ),
    # 7. read_asks: the blocked agent's screen through the facade.
    (
        """    async fn read_asks(&mut self, terminals: &[Terminal]) -> HashMap<String, Ask> {
        let Some(hc) = self.hc.as_ref() else {
            return HashMap::new();
        };
""",
        """    async fn read_asks(&mut self, terminals: &[Terminal]) -> HashMap<String, Ask> {
        if self.hc.is_none() {
            return HashMap::new();
        }
""",
        1,
    ),
    (
        """                    let screen: Result<hc::types::ReadResult, _> = hc
                        .call("terminal.read", json!({"terminal": t.address, "lines": 0}))
                        .await;
                    match screen {
                        Ok(read) => parse_prompt(agent.kind, &read.text).map(|p| {
""",
        """                    match self.term_read(&t.address, 0).await {
                        Ok(text) => parse_prompt(agent.kind, &text).map(|p| {
""",
        1,
    ),
    (
        """                            eprintln!("pocketd: reading {} failed: {e}", t.address);
""",
        """                            eprintln!("pocketd: reading {} failed: {}", t.address, e.message);
""",
        1,
    ),
    # 8. the UNSUPPORTED error, next to `unsure`.
    (
        """/// Something may or may not have landed""",
        """/// What a tmux pane cannot do yet: `UNSUPPORTED`, naming the capability.
fn unsupported(capability: &str) -> RpcError {
    let why = if capability == "model" {
        "Model control isn't available for tmux yet"
    } else {
        "Not available for tmux yet"
    };
    RpcError::new(UNSUPPORTED, why).with_data(json!({"capability": capability}))
}

/// Something may or may not have landed""",
        1,
    ),
])

for path, text in DONE.items():
    path.write_text(text)
    print(f"{path}: written")
PY
```

  Check: it builds with no warning and the new test passes:

```sh
(cd pocketd && cargo build -p pocketd 2>&1 | grep -E '^(warning|error)' ; true)
(cd pocketd && cargo test -p pocketd --test tmux)
```

  The first command must print nothing.

- [ ] 3. **Format, lint, and prove herdr-core did not move.** Run `(cd pocketd && cargo fmt)`,
  then `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then the whole suite
  `(cd pocketd && cargo test)`. Every existing test must pass unchanged. If one fails, compare
  `serve.rs` with the edits of step 2; never change an existing test and never add
  `#[allow(...)]`.

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
grep -q 'async fn term_read(&self, t: &str, lines: u64) -> Result<String, RpcError>' pocketd/crates/pocketd/src/serve.rs
grep -q 'pub const UNSUPPORTED: i64 = -32045;' pocketd/crates/pocketd/src/wire_io.rs
grep -q 'fn unsupported(capability: &str) -> RpcError' pocketd/crates/pocketd/src/serve.rs
test "$(grep -c '"terminal.read"' pocketd/crates/pocketd/src/serve.rs)" -eq 2
! grep -n 'read_text(hc\|read_until(hc\|open_model_picker(hc\|set_opencode_model(hc' pocketd/crates/pocketd/src/serve.rs
grep -q 'fn a_tmux_pane_cannot_be_read_yet' pocketd/crates/pocketd/tests/tmux.rs
echo "plan 07a ok"
```
