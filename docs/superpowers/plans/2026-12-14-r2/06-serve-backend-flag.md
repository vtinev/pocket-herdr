# 06. `serve --backend hc|tmux|both`, the hello gate, and hello's new fields

**Scope:** `pocketd/crates/pocketd/src/serve.rs`, `pocketd/crates/pocketd/src/main.rs`,
`pocketd/crates/pocketd/src/backend.rs`, `pocketd/crates/pocketd/tests/common/mod.rs`,
`pocketd/crates/pocketd/tests/tmux.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §A, third checkbox (the flag, skipping herdr-core
in tmux-only mode, tolerating a missing herdr-core in mixed mode at hello). Names come from
`00-contracts.md` ("CLI", "`serve::run`", "Hello gate", "Hello result" rows).

**Prerequisites:** plan 05 is done (must print `ok`):

```sh
grep -q 'pub fn hc_socket(session: &str)' pocketd/crates/pocketd/src/backend.rs && grep -q 'Command::Backends { session }' pocketd/crates/pocketd/src/main.rs && grep -q '^pub async fn run(session: &str) -> i32 {' pocketd/crates/pocketd/src/serve.rs && echo ok
```

`serve.rs` is about 2,800 lines: never read it whole. Every change to it is made by the script
in step 2, which checks that each piece of old text is found exactly as often as expected.

## Rules

1. `pocketd serve [--session S] [--backend hc|tmux|both]`, default `hc`.
   `serve::run(session, backend)`.
2. herdr-core's socket path is resolved (and an unsafe `--session` refused, exit 1) only when
   the backend includes herdr-core (`hc`, `both`). `tmux` alone uses no socket at all.
3. `hello` connects to herdr-core only when the backend includes it. In `hc` a failure is
   `hello`'s error, as today. In `both` the failure is tolerated: the error goes to stderr and
   `"hc"` is in `down` (once, however many hellos). A later hello that connects removes it.
4. `hello`'s result gains `"backend"` (`"hc"|"tmux"|"both"`), `"launch"` (`"hc"` while herdr-core
   is connected, else `null`; plan 22 makes tmux-only say `"tmux"`) and `"down"` (a list, `[]`
   when nothing is down). `"hc_version"` is `null` without herdr-core.
5. The gate: a new `Session.ready: bool`, set by `hello` once herdr-core is connected (or not
   needed / tolerated as down). `fn ready(&self) -> Result<(), RpcError>` gives `HELLO_REQUIRED`
   until then. It runs in `dispatch` right after `hello` and `preview.ports` (which needs
   neither), so it now also covers `ask.answer`, `agent.send`, `agent.models`,
   `agent.set_model`; `mods.run` checks `self.ready` instead of `self.hc.is_none()`.
6. `let hc = connected(&self.hc)?;` no longer sits before `match method`: each arm that calls
   herdr-core takes it itself (`agent.interrupt`, `agent.end`, `agent.put`, `agent.keys`,
   `agents.kinds`, `agent.start`, `screen.read`). Every other arm (`agents.subscribe`, `chat.*`,
   `fs.*`, `mods.list`, `commands.list`, `screen.subscribe/unsubscribe`) works without it.
7. `connected` behind the gate: `None` means this link has no herdr-core, so its error is
   `HC_NOT_RUNNING` (-32030) with the message `herdr-core is not connected`.
8. With `--backend hc` (the default) everything behaves as before: all existing tests pass
   unchanged.

## Steps

- [ ] 1. **Add the failing tests.**

  a. In `pocketd/crates/pocketd/tests/common/mod.rs`, replace these three lines (in
  `impl Phone`):

```rust
    pub fn start_with(home: &Path, socket: &Path, env: &[(&str, &str)]) -> Phone {
        let mut child = Command::new(env!("CARGO_BIN_EXE_pocketd"))
            .arg("serve")
```

  with:

```rust
    pub fn start_with(home: &Path, socket: &Path, env: &[(&str, &str)]) -> Phone {
        Phone::start_serve(home, socket, &[], env)
    }

    /// As [`Phone::start_with`], with arguments after `serve` (`--backend tmux`).
    pub fn start_serve(home: &Path, socket: &Path, args: &[&str], env: &[(&str, &str)]) -> Phone {
        let mut child = Command::new(env!("CARGO_BIN_EXE_pocketd"))
            .arg("serve")
            .args(args)
```

  b. Append at the end of `pocketd/crates/pocketd/tests/tmux.rs`:

```rust

/// `pocketd serve --backend <backend>` with a fake tmux that has no server (`POCKET_TMUX`)
/// and herdr-core's socket at `socket`; the fake logs its calls to `<dir>/bin/tmux.log`.
fn serve_with(dir: &Path, socket: &Path, backend: &str) -> Phone {
    let bin = dir.join("bin");
    fake_tmux(&bin, NO_SERVER);
    let tmux = bin.join("tmux").to_string_lossy().into_owned();
    Phone::start_serve(
        dir,
        socket,
        &["--backend", backend],
        &[("POCKET_TMUX", tmux.as_str())],
    )
}

#[test]
fn tmux_alone_says_hello_without_herdr_core() {
    let dir = tempfile::tempdir().unwrap();
    let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), "tmux");
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["error"]["code"], -32002, "{r}");

    let r = phone.hello();
    assert_eq!(r["result"]["backend"], "tmux", "{r}");
    assert_eq!(r["result"]["hc_version"], Value::Null);
    assert_eq!(r["result"]["launch"], Value::Null);
    assert_eq!(r["result"]["down"], json!([]));
    assert_eq!(r["result"]["pocketd_version"], VERSION);

    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["result"]["agents"], json!([]), "{r}");
    // A herdr-core terminal cannot be read: there is no herdr-core on this link.
    let r = phone.call("screen.read", json!({"terminal": "t1"}));
    assert_eq!(r["error"]["code"], -32030, "{r}");
    assert_eq!(r["error"]["message"], "herdr-core is not connected");
}

#[test]
fn both_without_herdr_core_says_hello_with_herdr_core_down() {
    let dir = tempfile::tempdir().unwrap();
    let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), "both");
    let r = phone.hello();
    assert_eq!(r["result"]["backend"], "both", "{r}");
    assert_eq!(r["result"]["down"], json!(["hc"]));
    assert_eq!(r["result"]["hc_version"], Value::Null);
    assert_eq!(r["result"]["launch"], Value::Null);
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["result"]["agents"], json!([]), "{r}");
    // A second hello still finds it down, and says so once.
    let r = phone.hello();
    assert_eq!(r["result"]["down"], json!(["hc"]), "{r}");
}

#[test]
fn both_with_herdr_core_serves_its_agents() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/a", "working")]);
    let mut phone = serve_with(dir.path(), &hc.path, "both");
    let r = phone.hello();
    assert_eq!(r["result"]["backend"], "both", "{r}");
    assert_eq!(r["result"]["down"], json!([]));
    assert_eq!(r["result"]["hc_version"], "0.1.23");
    assert_eq!(r["result"]["launch"], "hc");
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(r["result"]["agents"][0]["terminal"], "t1", "{r}");
}

#[test]
fn herdr_core_is_the_default_backend() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    let r = phone.hello();
    assert_eq!(r["result"]["backend"], "hc", "{r}");
    assert_eq!(r["result"]["launch"], "hc");
    assert_eq!(r["result"]["down"], json!([]));
    assert_eq!(r["result"]["hc_version"], "0.1.23");

    // Without herdr-core it fails at hello, as before.
    let mut phone = serve_with(dir.path(), &dir.path().join("none.sock"), "hc");
    let r = phone.hello();
    assert_eq!(r["error"]["code"], -32030, "{r}");
}

/// `pocketd serve --session <session> --backend <backend>` with stdin closed and no
/// `POCKET_HC_SOCKET`: whether it ran (and stopped at end of input) or refused to start.
fn serve_session(session: &str, backend: &str) -> bool {
    Command::new(env!("CARGO_BIN_EXE_pocketd"))
        .args(["serve", "--session", session, "--backend", backend])
        .stdin(std::process::Stdio::null())
        .env_remove("POCKET_HC_SOCKET")
        .output()
        .unwrap()
        .status
        .success()
}

#[test]
fn tmux_alone_never_looks_for_a_herdr_core_socket() {
    // An unsafe session name is refused only where herdr-core's socket is looked for.
    assert!(serve_session("a b", "tmux"));
    assert!(!serve_session("a b", "both"));
    assert!(!serve_session("a b", "hc"));
}
```

  Check: the five new tests fail (`--backend` is an unknown argument, so pocketd exits at once
  and the harness panics with "pocketd closed its output"); the seven older ones still pass:

```sh
(cd pocketd && cargo test -p pocketd --test tmux) ; echo "exit=$?  (expected: non-zero, 5 failed)"
```

- [ ] 2. **Apply the changes.** Run this from the repo root exactly as written. It edits
  `serve.rs` (14 edits), `main.rs` (3) and `backend.rs` (1, removing the `#![allow(dead_code)]`
  that plan 01 put there: everything in it is used now). If it stops with "expected N
  match(es), found M", the file is not in the state this plan expects: stop and report; do not
  edit around it.

```sh
python3 -I - <<'PY'
import pathlib, sys

SERVE = pathlib.Path("pocketd/crates/pocketd/src/serve.rs")
MAIN = pathlib.Path("pocketd/crates/pocketd/src/main.rs")
BACKEND = pathlib.Path("pocketd/crates/pocketd/src/backend.rs")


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
    # 1. imports: Backend in, hc::Env out (the socket path now comes from backend.rs).
    (
        "use crate::state::AgentTable;\n",
        "use crate::backend::Backend;\nuse crate::state::AgentTable;\n",
        1,
    ),
    (
        "use hc::{Env, EventStream, Hc, HcError};\n",
        "use hc::{EventStream, Hc, HcError};\n",
        1,
    ),
    # 2. three new fields on Session.
    (
        "    hc: Option<Hc>,\n",
        "    hc: Option<Hc>,\n"
        "    /// Which terminals this link serves (`serve --backend`).\n"
        "    backend: Backend,\n"
        "    /// A hello succeeded: every other request is answered from now on.\n"
        "    ready: bool,\n"
        "    /// Sources that failed at hello (`both` only): their agents are missing, not gone.\n"
        "    down: Vec<&'static str>,\n",
        1,
    ),
    # 3. run: takes the backend; tmux alone resolves no herdr-core socket.
    (
        """pub async fn run(session: &str) -> i32 {
    let socket = match std::env::var_os("POCKET_HC_SOCKET") {
        Some(p) => PathBuf::from(p),
        None => match hc::socket_path(session, &Env::from_process()) {
            Ok(p) => p,
            Err(e) => {
                eprintln!("pocketd: {e}");
                return 1;
            }
        },
    };
""",
        """pub async fn run(session: &str, backend: Backend) -> i32 {
    // tmux alone needs no herdr-core socket, not even a valid session name for one.
    let socket = if backend.hc() {
        match crate::backend::hc_socket(session) {
            Ok(p) => p,
            Err(e) => {
                eprintln!("pocketd: {e}");
                return 1;
            }
        }
    } else {
        PathBuf::new()
    };
""",
        1,
    ),
    (
        "        hc: None,\n",
        "        hc: None,\n        backend,\n        ready: false,\n        down: Vec::new(),\n",
        1,
    ),
    # 4. mods.run waits for hello, not for herdr-core.
    (
        "            if self.hc.is_none() {\n                return Err(hello_first());\n",
        "            if !self.ready {\n                return Err(hello_first());\n",
        1,
    ),
    # 5. dispatch: the gate is `ready`; preview.ports stays free of it.
    (
        """        if method == "hello" {
            return self.hello(params).await;
        }
        if method == "ask.answer" {
""",
        """        if method == "hello" {
            return self.hello(params).await;
        }
        // Needs neither hello nor herdr-core.
        if method == "preview.ports" {
            return Ok(json!({"ports": crate::preview::listening(&Proc::system())}));
        }
        self.ready()?;
        if method == "ask.answer" {
""",
        1,
    ),
    (
        """        if method == "preview.ports" {
            return Ok(json!({"ports": crate::preview::listening(&Proc::system())}));
        }
        let hc = connected(&self.hc)?;
        match method {
""",
        """        match method {
""",
        1,
    ),
    # 6. each arm that calls herdr-core takes the handle itself.
    (
        "                self.check_run(t, params).await?;\n",
        "                self.check_run(t, params).await?;\n                let hc = connected(&self.hc)?;\n",
        4,
    ),
    (
        """            "agents.kinds" => {
                let installed""",
        """            "agents.kinds" => {
                let hc = connected(&self.hc)?;
                let installed""",
        1,
    ),
    (
        """            "agent.start" => {
                let cwd""",
        """            "agent.start" => {
                let hc = connected(&self.hc)?;
                let cwd""",
        1,
    ),
    (
        """            "screen.read" => {
                let t = param_str(params, "terminal")?;
""",
        """            "screen.read" => {
                let t = param_str(params, "terminal")?;
                let hc = connected(&self.hc)?;
""",
        1,
    ),
    # 7. hello: connect herdr-core only when it is served; in `both` a failure is `down`.
    (
        """        if self.hc.is_none() {
            let hc = Hc::connect(&self.socket).await.map_err(|e| hc_error(&e))?;
            let (terminals, events) = Hc::subscribe(&self.socket, json!({}))
                .await
                .map_err(|e| hc_error(&e))?;
            self.hc = Some(hc);
            let asks = self.read_asks(&terminals).await;
            self.table.replace(terminals, &asks);
            let active = self.log_times();
            self.table.set_active(&active);
            forward_events(events, self.input.clone());
            // Sessions the phone started that the desk app does not show yet.
            tokio::spawn(crate::layout::sync(
                self.socket.clone(),
                self.home.clone(),
                Vec::new(),
            ));
        }
        let hc = self.hc.as_ref().expect("connected above");
        let core: Value = hc
            .call("hello", json!({"generation": 1}))
            .await
            .map_err(|e| hc_error(&e))?;
        Ok(json!({
            "pocketd_version": VERSION,
            "hc_version": core["version"],
            "machine": machine_name(),
            "user": std::env::var("USER").unwrap_or_else(|_| "unknown".into()),
        }))
    }
""",
        """        if self.backend.hc() && self.hc.is_none() {
            match self.connect_hc().await {
                Ok(()) => self.down.retain(|d| *d != "hc"),
                // With tmux too, the link works without herdr-core: its agents are missing.
                Err(e) if self.backend.tmux() => {
                    eprintln!("pocketd: herdr-core: {}", e.message);
                    if !self.down.contains(&"hc") {
                        self.down.push("hc");
                    }
                }
                Err(e) => return Err(e),
            }
        }
        self.ready = true;
        let hc_version = match self.hc.as_ref() {
            Some(hc) => {
                let core: Value = hc
                    .call("hello", json!({"generation": 1}))
                    .await
                    .map_err(|e| hc_error(&e))?;
                core["version"].clone()
            }
            None => Value::Null,
        };
        // Where `agent.start` goes: herdr-core while it is connected (tmux: plan 22).
        let launch = self.hc.as_ref().map(|_| "hc");
        Ok(json!({
            "pocketd_version": VERSION,
            "hc_version": hc_version,
            "machine": machine_name(),
            "user": std::env::var("USER").unwrap_or_else(|_| "unknown".into()),
            "backend": self.backend.as_str(),
            "launch": launch,
            "down": self.down,
        }))
    }

    /// Connect to herdr-core, take its terminals into the table and follow its events.
    async fn connect_hc(&mut self) -> Result<(), RpcError> {
        let hc = Hc::connect(&self.socket).await.map_err(|e| hc_error(&e))?;
        let (terminals, events) = Hc::subscribe(&self.socket, json!({}))
            .await
            .map_err(|e| hc_error(&e))?;
        self.hc = Some(hc);
        let asks = self.read_asks(&terminals).await;
        self.table.replace(terminals, &asks);
        let active = self.log_times();
        self.table.set_active(&active);
        forward_events(events, self.input.clone());
        // Sessions the phone started that the desk app does not show yet.
        tokio::spawn(crate::layout::sync(
            self.socket.clone(),
            self.home.clone(),
            Vec::new(),
        ));
        Ok(())
    }
""",
        1,
    ),
    # 8. herdr-core missing after hello: say so, not "send hello first".
    (
        """fn connected(hc: &Option<Hc>) -> Result<&Hc, RpcError> {
    hc.as_ref().ok_or_else(hello_first)
}
""",
        """impl Session {
    /// The gate for everything but `hello` and `preview.ports`.
    fn ready(&self) -> Result<(), RpcError> {
        if self.ready {
            Ok(())
        } else {
            Err(hello_first())
        }
    }
}

/// herdr-core, for a request that needs it. Behind [`Session::ready`]: `None` means this
/// link has no herdr-core (`--backend tmux`, or it was down at hello in `both`).
fn connected(hc: &Option<Hc>) -> Result<&Hc, RpcError> {
    hc.as_ref()
        .ok_or_else(|| RpcError::new(HC_NOT_RUNNING, "herdr-core is not connected"))
}
""",
        1,
    ),
])

apply(MAIN, [
    (
        """        #[arg(long, default_value = "default")]
        session: String,
    },
    /// Print what this machine has""",
        """        #[arg(long, default_value = "default")]
        session: String,
        /// Which terminals to serve: herdr-core's, tmux's, or both.
        #[arg(long, value_enum, default_value_t = backend::Backend::Hc)]
        backend: backend::Backend,
    },
    /// Print what this machine has""",
        1,
    ),
    ("        Command::Serve { session } => {\n", "        Command::Serve { session, backend } => {\n", 1),
    ("runtime.block_on(serve::run(&session))", "runtime.block_on(serve::run(&session, backend))", 1),
])

apply(BACKEND, [
    (
        "// Used from plan 06 on (serve --backend), which removes this line.\n#![allow(dead_code)]\n\n",
        "\n",
        1,
    ),
])

for path, text in DONE.items():
    path.write_text(text)
    print(f"{path}: written")
PY
```

  Check: `(cd pocketd && cargo build -p pocketd)` succeeds with no warning, and the new tests
  pass:

```sh
(cd pocketd && cargo test -p pocketd --test tmux)
```

- [ ] 3. **Format, lint, and prove nothing else moved.** Run `(cd pocketd && cargo fmt)`, then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then the whole suite
  `(cd pocketd && cargo test)`. Every existing test must pass unchanged; if one fails, compare
  your `serve.rs` with the edits in step 2 rather than changing the test. Never add
  `#[allow(...)]`.

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
test "$(cd pocketd && cargo test -p pocketd --test tmux 2>&1 | grep -c '\.\.\. ok$')" -eq 12
grep -q '^pub async fn run(session: &str, backend: Backend) -> i32 {' pocketd/crates/pocketd/src/serve.rs
grep -q 'fn ready(&self) -> Result<(), RpcError>' pocketd/crates/pocketd/src/serve.rs
grep -q 'async fn connect_hc(&mut self) -> Result<(), RpcError>' pocketd/crates/pocketd/src/serve.rs
test "$(grep -c 'let hc = connected(&self.hc)?;' pocketd/crates/pocketd/src/serve.rs)" -eq 15
grep -q 'default_value_t = backend::Backend::Hc' pocketd/crates/pocketd/src/main.rs
! grep -n 'allow(' pocketd/crates/pocketd/src/backend.rs
grep -q 'pub fn start_serve' pocketd/crates/pocketd/tests/common/mod.rs
echo "plan 06 ok"
```
