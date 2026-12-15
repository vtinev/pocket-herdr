# 19b. Typing into a tmux pane from the phone: guarded, checked, granted

**Scope:** `pocketd/crates/pocketd/src/serve.rs`, `pocketd/crates/pocketd/src/tmux.rs`,
`pocketd/crates/pocketd/tests/tmux.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §C ("require expected run_id on new backend
writes ... Validate exact live screen before typing and again before submit using existing send
guards ... pane replacement ... No replay on reconnect") with `00-contracts.md` ("Session
facade": `term_type`, `term_keys`; "Grants": `keys`, `send`). The send, keys, guard and run
checks of release 1 are reused unchanged; only where they read the record and how bytes travel
differs. Read `docs/answering.md` ("Typing") before this plan.

**Prerequisites:** plan 19a is done (must print `ok`):

```sh
grep -q 'pub async fn type_bytes(&self, pane: u32' pocketd/crates/pocketd/src/tmux.rs && grep -q 'Err((unsupported("send"), false))' pocketd/crates/pocketd/src/serve.rs && ! grep -q 'async fn live_terminal' pocketd/crates/pocketd/src/serve.rs && echo ok
```

`serve.rs` is about 3,100 lines: never read it whole. Every change to the source files is made
by the script in step 2, which checks each piece of old text first and writes nothing unless all
match.

## Rules

1. `term_type(t, bytes)` for a `tmux-` address: the pane's `PaneId` from the table (not listed
   → `NO_SUCH_TERMINAL`), THEN `tmux.check(id)` (another server or process at that pane id →
   `NO_SUCH_TERMINAL`), and only THEN `tmux.type_bytes`. Every failure before typing says
   "not landed" (`false`); `type_bytes`' own flag is passed on. Typing cannot be taken back,
   so the check comes first (a read checks after; plan 12).
2. `term_keys(t, keys)` for a pane: each key through `tmux::key_bytes` (unknown →
   `INVALID_PARAMS` "no key <k>"), all typed by one `term_type`.
3. `agent.keys`: when typing failed and surely did not land, a pane returns that error;
   herdr-core keeps its slower `terminal.keys` fallback.
4. `live_terminal(t)`: the record of `t` as its own backend lists it now (herdr-core's
   `terminal.list`, or `tmux.list(&Proc::system())`), never the table; `None` when not listed.
   `check_run` and `guard` use it, so `run_id` and the agent's kind are read fresh for panes
   too. `guard` keeps every rule of `docs/answering.md`: a readable prompt refuses
   (`PROMPT_SHOWING`), a shell is not guarded.
5. `guard`, `model_ready`, `send_line` and `submit` lose their `hc: &Hc` parameter (it only
   fed `guard`'s list); `agent.keys` and `agent.send` no longer require herdr-core up front.
6. `agent.models` and `agent.set_model` on a `tmux-` address answer `unsupported("model")` at
   once (model control is not in this release).
7. `GRANTS` becomes `["screen", "history", "keys", "send"]`. The tests name what is granted in
   one place, `GRANTED` in `tests/tmux.rs`, and build the expected reasons from it.

## Test table (real tmux; a pane runs a raw-mode recorder, so it is a `shell` agent)

| Test | Expected |
|---|---|
| send `-n 'q' "d";$(x) é漢<tab>z` with the listed `run_id`, then keys `up esc space tab enter` | `sent: trusted`; the recorder gets `ESC[200~` + the text + `ESC[201~` + `\r`, then `ESC[A ESC ␠ \t \r`, exactly |
| send with `run_id: "t1"` | `-32044`, nothing typed |
| `agent.models` on the pane | `-32045`, `{"capability": "model"}` |
| server restarted after the list; send, keys | `-32040` each; a new link's send reaches the new pane with nothing before it |
| send answered after the bytes landed, link dropped, new link sends `after` | the recorder holds `once` then `after`, each once |
| fake Claude showing a prompt; send, keys | `-32024` each |

## Steps

- [ ] 1. **Add the failing tests.** Run this from the repo root exactly as written. If it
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
    # What a pane can do, in one place: later plans add to GRANTED only.
    (
        """fn tmux_reasons() -> Value {
    let no = "Not available for tmux yet";
    json!({"keys": no, "send": no, "answer": no, "interrupt": no, "end": no,
           "model": "Model control isn't available for tmux yet"})
}
""",
        """/// What an agent in a tmux pane can do in this release (`tmux::GRANTS`).
const GRANTED: &[&str] = &["screen", "history", "keys", "send"];

/// Why it cannot do the rest (`launch` belongs to the machine: no reason).
fn tmux_reasons() -> Value {
    let mut reasons = serde_json::Map::new();
    for c in ["screen", "history", "keys", "send", "answer", "interrupt", "end", "model"] {
        if !GRANTED.contains(&c) {
            let why = if c == "model" {
                "Model control isn't available for tmux yet"
            } else {
                "Not available for tmux yet"
            };
            reasons.insert(c.to_string(), json!(why));
        }
    }
    Value::Object(reasons)
}
""",
        1,
    ),
    (
        """    assert_eq!(claude["capabilities"], json!(["screen", "history"]));
""",
        """    assert_eq!(claude["capabilities"], json!(GRANTED));
""",
        1,
    ),
    (
        """        n["params"]["upsert"][0]["capabilities"],
        json!(["screen", "history"]),
""",
        """        n["params"]["upsert"][0]["capabilities"],
        json!(GRANTED),
""",
        1,
    ),
    # Real typing through pocketd, before the stop/end test.
    (
        """#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {""",
        r'''/// A program for a pane that puts its terminal in raw mode, then writes every byte it
/// reads to the file named by its argument (created once raw mode is on).
const RECORDER: &str = "import os, sys, tty\ntty.setraw(0)\nout = open(sys.argv[1], 'wb', buffering=0)\nwhile True:\n    b = os.read(0, 4096)\n    if not b:\n        break\n    out.write(b)\n";

/// Starts a session `session` whose pane records what is typed into `file`; waits until
/// the recorder is in raw mode.
fn recorder(private: &PrivateTmux, session: &str, cwd: &str, file: &Path) {
    let arg = file.to_string_lossy().into_owned();
    private.run(&["new-session", "-d", "-s", session, "-c", cwd, "--", "python3", "-c", RECORDER, &arg]);
    until(|| file.exists());
}

/// What `agent.send` types into a shell for `text` (no control characters in it).
fn pasted(text: &str) -> Vec<u8> {
    [b"\x1b[200~", text.as_bytes(), b"\x1b[201~\r"].concat()
}

/// Waits until `file` holds at least `want`'s length, then checks it holds exactly `want`.
fn typed(file: &Path, want: &[u8]) {
    until(|| fs::read(file).is_ok_and(|got| got.len() >= want.len()));
    assert_eq!(String::from_utf8_lossy(&fs::read(file).unwrap()), String::from_utf8_lossy(want));
}

#[test]
fn real_what_the_phone_types_into_a_pane_arrives_exactly() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let file = dir.path().join("typed");
    recorder(&private, "a", &cwd, &file);
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let agent = r["result"]["agents"][0].clone();
    assert_eq!(agent["kind"], "shell", "{r}");
    assert_eq!(agent["capabilities"], json!(GRANTED));
    let run_id = agent["run_id"].clone();
    assert!(run_id.is_string(), "{r}");

    // A leading dash, quotes, a semicolon, `$( )`, UTF-8 and a tab: as they are.
    let text = "-n 'q' \"d\";$(x) é漢\tz";
    let r = phone.call("agent.send", json!({"terminal": "tmux-0", "text": text, "run_id": run_id}));
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    let r = phone.call("agent.keys", json!({"terminal": "tmux-0", "keys": ["up", "esc", "space", "tab", "enter"]}));
    assert_eq!(r["result"], json!({}), "{r}");
    let mut want = pasted(text);
    want.extend(b"\x1b[A\x1b \t\r");
    typed(&file, &want);

    // A run the phone no longer sees: refused, nothing typed.
    let r = phone.call("agent.send", json!({"terminal": "tmux-0", "text": "stale", "run_id": "t1"}));
    assert_eq!(r["error"]["code"], -32044, "{r}");
    // Model control stays unavailable.
    let r = phone.call("agent.models", json!({"terminal": "tmux-0"}));
    assert_eq!(r["error"]["code"], -32045, "{r}");
    assert_eq!(r["error"]["data"], json!({"capability": "model"}));
    let r = phone.call("agent.send", json!({"terminal": "tmux-0", "text": "last"}));
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    want.extend(pasted("last"));
    typed(&file, &want);
}

#[test]
fn real_a_pane_replaced_after_the_list_gets_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    recorder(&private, "a", &cwd, &dir.path().join("first"));
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    // The server restarts: `%0` is another pane, which the phone has not seen.
    private.stop();
    let second = dir.path().join("second");
    recorder(&private, "a", &cwd, &second);
    let r = phone.call("agent.send", json!({"terminal": "tmux-0", "text": "not for you"}));
    assert_eq!(r["error"]["code"], -32040, "{r}");
    let r = phone.call("agent.keys", json!({"terminal": "tmux-0", "keys": ["enter"]}));
    assert_eq!(r["error"]["code"], -32040, "{r}");
    // Listed again, the new pane takes what is sent to it, and nothing before it.
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("agent.send", json!({"terminal": "tmux-0", "text": "for you"}));
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    typed(&second, &pasted("for you"));
}

#[test]
fn real_nothing_is_typed_again_after_a_reconnect() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let file = dir.path().join("typed");
    recorder(&private, "a", &cwd, &file);
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    phone.send("agent.send", json!({"terminal": "tmux-0", "text": "once"}));
    typed(&file, &pasted("once"));
    // The link drops before the answer is read.
    drop(phone);
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    let r = phone.call("agent.send", json!({"terminal": "tmux-0", "text": "after"}));
    assert_eq!(r["result"]["sent"], "trusted", "{r}");
    typed(&file, &[pasted("once"), pasted("after")].concat());
}

#[test]
fn real_a_prompt_on_screen_refuses_typing() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    let claude = fake_agent("claude", BASH_PROMPT);
    let mut args = vec!["new-session", "-d", "-s", "a", "-x", "200", "-y", "120", "-c", &cwd, "--"];
    args.extend(claude.iter().map(String::as_str));
    private.run(&args);
    private.wait_for("%0", "claude");
    private.run(&["send-keys", "-t", "%0", "Enter"]);
    private.wait_text("%0", "Do you want to proceed?");
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    // A readable prompt is answered from its card, never typed over.
    let r = phone.call("agent.send", json!({"terminal": "tmux-0", "text": "yes"}));
    assert_eq!(r["error"]["code"], -32024, "{r}");
    let r = phone.call("agent.keys", json!({"terminal": "tmux-0", "keys": ["enter"]}));
    assert_eq!(r["error"]["code"], -32024, "{r}");
}

#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {''',
        1,
    ),
])

write_all()
PY
```

  Check: six tests fail (the two that list capabilities, and the four new `real_` ones):

```sh
(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux 2>&1 | grep -c '^test .* FAILED$') ; echo "(expected: 6)"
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
TMUX = "pocketd/crates/pocketd/src/tmux.rs"

apply(TMUX, [
    (
        """pub const GRANTS: &[&str] = &["screen", "history"];
""",
        """pub const GRANTS: &[&str] = &["screen", "history", "keys", "send"];
""",
        1,
    ),
])

apply(SERVE, [
    # 1. term_type: a pane must still be the listed one before any byte goes in.
    (
        """        if t.starts_with("tmux-") {
            return Err((unsupported("send"), false));
        }
""",
        """        if t.starts_with("tmux-") {
            // Typing cannot be taken back: the pane must still be the listed one first.
            let pane = self.pane_id(t).map_err(|e| (e, false))?;
            self.tmux
                .check(&pane)
                .await
                .map_err(|e| (tmux_error(e), false))?;
            return self
                .tmux
                .type_bytes(pane.pane, bytes)
                .await
                .map_err(|(e, landed)| (tmux_error(e), landed));
        }
""",
        1,
    ),
    # 2. term_keys: named keys become their bytes, typed the same way.
    (
        """        if t.starts_with("tmux-") {
            return Err(unsupported("keys"));
        }
""",
        """        if t.starts_with("tmux-") {
            let mut bytes = Vec::new();
            for k in keys {
                let b = crate::tmux::key_bytes(k)
                    .ok_or_else(|| RpcError::new(INVALID_PARAMS, format!("no key {k}")))?;
                bytes.extend(b);
            }
            return self.term_type(t, &bytes).await.map_err(|(e, _)| e);
        }
""",
        1,
    ),
    # 3. check_run and guard read the record from its own backend, now.
    (
        """    /// A write that names the run the phone saw (`run_id`) goes ahead only while that run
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
""",
        """    /// The record of `t` as its backend lists it now (herdr-core's `terminal.list`, or
    /// tmux's panes), never the cached table; `None` when it is not listed.
    async fn live_terminal(&self, t: &str) -> Result<Option<Terminal>, RpcError> {
        let list = if t.starts_with("tmux-") {
            self.tmux
                .list(&Proc::system())
                .await
                .map_err(tmux_error)?
        } else {
            connected(&self.hc)?
                .call::<hc::types::ListResult>("terminal.list", json!({}))
                .await
                .map_err(|e| hc_error(&e))?
                .terminals
        };
        Ok(list.into_iter().find(|x| x.address == t))
    }

    /// A write that names the run the phone saw (`run_id`) goes ahead only while that run
    /// is still the terminal's: its backend's list and `/proc` are read now, never the
    /// cached table. Without `run_id` nothing is read and nothing refused.
    async fn check_run(&self, t: &str, params: &Value) -> Result<(), RpcError> {
        let Some(want) = params.get("run_id").and_then(Value::as_str) else {
            return Ok(());
        };
        let now = self
            .live_terminal(t)
            .await?
            .and_then(|x| agents::run_id(&x, agent_from_terminal(&x)?.kind, &Proc::system()));
""",
        1,
    ),
    (
        """    async fn guard(
        &self,
        hc: &Hc,
        t: &str,
        params: &Value,
        stage: Stage,
    ) -> Result<bool, RpcError> {
        let list: hc::types::ListResult = hc
            .call("terminal.list", json!({}))
            .await
            .map_err(|e| hc_error(&e))?;
        let agent = list
            .terminals
            .iter()
            .find(|x| x.address == t)
            .and_then(agent_from_terminal)
""",
        """    async fn guard(&self, t: &str, params: &Value, stage: Stage) -> Result<bool, RpcError> {
        let agent = self
            .live_terminal(t)
            .await?
            .as_ref()
            .and_then(agent_from_terminal)
""",
        1,
    ),
    # 4. Nothing else needed herdr-core's handle: the callers lose it.
    ("self.guard(hc, ", "self.guard(", 4),
    (
        """                self.check_run(t, params).await?;
                let hc = connected(&self.hc)?;
                let keys = nav_keys(&params["keys"])?;
""",
        """                self.check_run(t, params).await?;
                let keys = nav_keys(&params["keys"])?;
""",
        1,
    ),
    (
        """        let log = self.log_for(&t);
        let hc = connected(&self.hc)?;
""",
        """        let log = self.log_for(&t);
""",
        1,
    ),
    ("self.send_line(hc, &t, ", "self.send_line(&t, ", 1),
    (
        """        &self,
        hc: &Hc,
        t: &str,
        params: &Value,
        text: &str,
""",
        """        &self,
        t: &str,
        params: &Value,
        text: &str,
""",
        1,
    ),
    (
        """        &self,
        hc: &Hc,
        t: &str,
        params: &Value,
        tail: &str,
""",
        """        &self,
        t: &str,
        params: &Value,
        tail: &str,
""",
        1,
    ),
    (".submit(hc, t, params, ", ".submit(t, params, ", 2),
    # 4b. agent.keys: tmux has no slower way to press keys; its error is the answer.
    (
        """                if let Err((_, maybe_typed)) = self.term_type(t, &bytes).await {
                    if maybe_typed {
                        return Err(RpcError::new(
                            UNCONFIRMED,
                            "Couldn't tell if the keys landed — look at the screen",
                        ));
                    }
""",
        """                if let Err((e, maybe_typed)) = self.term_type(t, &bytes).await {
                    if maybe_typed {
                        return Err(RpcError::new(
                            UNCONFIRMED,
                            "Couldn't tell if the keys landed — look at the screen",
                        ));
                    }
                    // tmux has no slower way to press keys.
                    if t.starts_with("tmux-") {
                        return Err(e);
                    }
""",
        1,
    ),
    # 5. Model control: never for a tmux pane; herdr-core's no longer passes a handle.
    (
        """        let t = param_str(params, "terminal")?.to_string();
        let hc = connected(&self.hc)?;
        let kind = self.model_ready(hc, &t, params).await?;
""",
        """        let t = param_str(params, "terminal")?.to_string();
        if t.starts_with("tmux-") {
            return Err(unsupported("model"));
        }
        let kind = self.model_ready(&t, params).await?;
""",
        1,
    ),
    (
        """        let t = param_str(params, "terminal")?.to_string();
        self.check_run(&t, params).await?;
        let id = param_str(params, "id")?.to_string();
        let hc = connected(&self.hc)?;
        let kind = self.model_ready(hc, &t, params).await?;
""",
        """        let t = param_str(params, "terminal")?.to_string();
        if t.starts_with("tmux-") {
            return Err(unsupported("model"));
        }
        self.check_run(&t, params).await?;
        let id = param_str(params, "id")?.to_string();
        let kind = self.model_ready(&t, params).await?;
""",
        1,
    ),
    (
        """    async fn model_ready(&self, hc: &Hc, t: &str, params: &Value) -> Result<AgentKind, RpcError> {
""",
        """    async fn model_ready(&self, t: &str, params: &Value) -> Result<AgentKind, RpcError> {
""",
        1,
    ),
])

write_all()
PY
```

  Check: it builds with no warning and the tmux tests pass:

```sh
(cd pocketd && cargo build -p pocketd 2>&1 | grep -E '^(warning|error)' ; true)
(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux)
```

  The first command must print nothing. Never change a test, never add a sleep.

- [ ] 3. **Format, lint, and prove herdr-core did not move.** Run `(cd pocketd && cargo fmt)`,
  then `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then the whole suite
  `(cd pocketd && cargo test)`. Every existing test (`send_confirm`, `commands`, `models`,
  `ask` included) must pass unchanged.

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
out="$(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux 2>&1)"
echo "$out" | tail -3
echo "$out" | grep -q '^test result: ok'
for t in real_what_the_phone_types_into_a_pane_arrives_exactly real_a_pane_replaced_after_the_list_gets_nothing real_nothing_is_typed_again_after_a_reconnect real_a_prompt_on_screen_refuses_typing; do echo "$out" | grep -q "^test $t ... ok$"; done
grep -q 'pub const GRANTS: &\[&str\] = &\["screen", "history", "keys", "send"\];' pocketd/crates/pocketd/src/tmux.rs
grep -q 'async fn live_terminal(&self, t: &str) -> Result<Option<Terminal>, RpcError>' pocketd/crates/pocketd/src/serve.rs
grep -q 'async fn guard(&self, t: &str, params: &Value, stage: Stage) -> Result<bool, RpcError>' pocketd/crates/pocketd/src/serve.rs
! grep -q 'hc: &Hc' pocketd/crates/pocketd/src/serve.rs
! grep -q 'unsupported("send")\|unsupported("keys")' pocketd/crates/pocketd/src/serve.rs
echo "plan 19b ok"
```
