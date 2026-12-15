# 22. Starting an agent in tmux

**Scope:** `pocketd/crates/pocketd/src/tmux.rs`, `pocketd/crates/pocketd/src/serve.rs`,
`pocketd/crates/pocketd/tests/tmux.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §C ("Start with `new-window -d -P -F
'#{pane_id}' -c <cwd> -- <argv>` in a session named `pocket` that pocketd creates detached when
it is missing, so the desktop's current window and focus do not change; return the new pane's
address. tmux hands a one-item command to a shell, so a one-item argv is started as `env
<program>`; the test starts a program whose name holds shell metacharacters and checks it ran
as one argument") with `00-contracts.md` ("Operations": `launch`; "Launch"; "Hello result").

**Prerequisites:** plan 21 is done (must print `ok`):

```sh
grep -q 'pub async fn kill(&self, pane: u32)' pocketd/crates/pocketd/src/tmux.rs && grep -q '^#!\[allow(dead_code)\]' pocketd/crates/pocketd/src/tmux.rs && grep -q '(tmux: plan 22)' pocketd/crates/pocketd/src/serve.rs && echo ok
```

`serve.rs` is about 3,100 lines: never read it whole. Every change to the source files is made
by the script in step 2, which checks each piece of old text first and writes nothing unless all
match.

## Rules

1. `Tmux::launch(cwd, argv)` runs, by argv and never through a shell:
   `new-window -d -P -F #{pane_id} -t =pocket: -c <cwd> [-- [env] <argv>]`.
   `env` is put in front only of a one-item argv; an empty argv has no `--` (tmux's own shell).
2. When that fails with no server (`TmuxError::NoServer`) or `can't find session`, it runs
   `new-session -d -s pocket -P -F #{pane_id} -c <cwd> [-- ...]` instead: the command is the new
   session's first window, so no stray shell window is left. When that fails with
   `duplicate session` (another launch made it meanwhile), the `new-window` runs once more.
   `-d` everywhere: no client's window or focus changes.
3. tmux's output must be one pane id (`%n`); `launch` returns `address_of` it (`tmux-<n>`),
   else `TmuxError::Failed("tmux gave no pane id: ...")`.
4. `agent.start` goes to tmux only when the backend is `tmux` (`start_in_tmux`); with `both`
   it stays herdr-core's. In tmux: the same `cwd` checks; a `template` →
   `INVALID_PARAMS` "templates need herdr-core"; `kind: "shell"` → empty argv; any other kind
   → `known_argv(kind)` (known and installed, else `INVALID_PARAMS`; the same check herdr-core's
   branch now calls). After the launch the tmux list is refreshed, so the new pane is in the
   table before the answer `{"terminal": "tmux-<n>"}`.
5. `hello`'s `launch` is `"tmux"` when the backend is `tmux`; otherwise as before.
6. `agents.kinds` no longer needs herdr-core: without it `templates` is `[]`.
7. `agent.put` on a `tmux-` address answers `UNSUPPORTED` with "Attaching files isn't
   available for tmux yet" (no `data`; `put` is not a capability) before anything else.
8. Everything in `tmux.rs` is used now: the `#![allow(dead_code)]` line and its comment go.

## Test table

| Test | Expected |
|---|---|
| fake tmux: no session, then `duplicate session`, then `%5` | `Ok("tmux-5")`; calls `new-window ... -- env claude`, `new-session -d -s pocket ... -- env claude`, `new-window ...` again |
| fake: four-item argv in `/w x`; empty argv | four items after `--` with no `env`; no `--` at all |
| fake prints `nonsense` | `Err(Failed(_))` |
| real, no server: launch `<dir>/it's a $(touch x);y` alone, then with `a b`, `$(c)`, `-x`, `'` | `tmux-0`, `tmux-1`; the program got exactly no arguments, then those four, in `cwd`; no file `x`; `pocket` windows `0 1` / `1 0` (the first stays current) |
| real serve: desk session (window 1 in front); `hello`, `agents.kinds` | `launch: "tmux"`; `{"agents": [claude], "templates": []}` |
| start `claude` in `a $(touch pwned) 'q'`, then `shell` | `tmux-2` (listed at once; the fake ran in that folder), `tmux-3`; desk windows unchanged, pocket `0 1` / `1 0`; no `pwned` |
| start a template; start `codex` (not installed); `agent.put` on `tmux-2` | `-32602`; `-32602`; `-32045` "Attaching files isn't available for tmux yet"; still four panes |

The serve test starts the private server with `HOME` set to the test's folder and
`SHELL=/bin/sh`: a login shell in a pane reads only the test's `.profile`, never the person's,
and finds only the fake `claude`.

## Steps

- [ ] 1. **Add the failing tests.** Run this from the repo root exactly as written. If it
  stops with "expected N match(es), found M; nothing written", the files are not in the state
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

TMUX = "pocketd/crates/pocketd/src/tmux.rs"
TESTS = "pocketd/crates/pocketd/tests/tmux.rs"

apply(TMUX, [
    # With a fake tmux: the calls `launch` makes, and what it refuses.
    (
        """        assert_eq!(t.kill(7).await, Err(TmuxError::NoPane));
    }
""",
        r'''        assert_eq!(t.kill(7).await, Err(TmuxError::NoPane));
    }

    #[tokio::test]
    async fn launch_makes_the_pocket_session_only_when_it_is_missing() {
        let dir = tempfile::tempdir().unwrap();
        // 1: no session `pocket`; 2: another launch made it meanwhile; 3: the window.
        let t = typist(
            dir.path(),
            "case $n in\n1) echo \"can't find session: pocket\" >&2; exit 1;;\n2) echo 'duplicate session: pocket' >&2; exit 1;;\n*) echo %5;;\nesac",
        );
        let one = vec!["claude".to_string()];
        let r = t.launch(std::path::Path::new("/w"), &one).await;
        assert_eq!(r.as_deref(), Ok("tmux-5"));
        assert_eq!(
            calls(dir.path()),
            [
                "new-window -d -P -F #{pane_id} -t =pocket: -c /w -- env claude ",
                "new-session -d -s pocket -P -F #{pane_id} -c /w -- env claude ",
                "new-window -d -P -F #{pane_id} -t =pocket: -c /w -- env claude ",
            ]
        );
    }

    #[tokio::test]
    async fn launch_passes_argv_after_a_double_dash_and_a_shell_as_nothing() {
        let dir = tempfile::tempdir().unwrap();
        let t = typist(dir.path(), "echo %12");
        let argv: Vec<String> = ["sh", "-lic", "exec \"$0\"", "codex"].map(String::from).to_vec();
        let r = t.launch(std::path::Path::new("/w x"), &argv).await;
        assert_eq!(r.as_deref(), Ok("tmux-12"));
        let r = t.launch(std::path::Path::new("/w"), &[]).await;
        assert_eq!(r.as_deref(), Ok("tmux-12"));
        assert_eq!(
            calls(dir.path()),
            [
                "new-window -d -P -F #{pane_id} -t =pocket: -c /w x -- sh -lic exec \"$0\" codex ",
                "new-window -d -P -F #{pane_id} -t =pocket: -c /w ",
            ]
        );
        // No pane id printed: a failure, not an address.
        let dir = tempfile::tempdir().unwrap();
        let t = typist(dir.path(), "echo nonsense");
        let r = t.launch(std::path::Path::new("/w"), &[]).await;
        assert!(matches!(r, Err(TmuxError::Failed(_))), "{r:?}");
    }
''',
        1,
    ),
    # On a real server: argv arrives as given; windows open behind the current one.
    (
        """            before[0].labels["tmux-pane-pid"],
            after[0].labels["tmux-pane-pid"]
        );
    }
}
""",
        r'''            before[0].labels["tmux-pane-pid"],
            after[0].labels["tmux-pane-pid"]
        );
    }

    #[tokio::test]
    async fn real_launch_runs_its_argv_as_given_in_a_window_behind() {
        use std::os::unix::fs::PermissionsExt;
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("w");
        // A program whose file name a shell would split, substitute and end at `;`. It
        // writes its arguments and folder to `argv.<count>`, then waits.
        let bin = private.folder("b");
        let program = format!("{bin}/it's a $(touch x);y");
        std::fs::write(
            &program,
            "#!/bin/sh\nprintf '%s\\n' \"$@\" \"$(pwd)\" > \"$(dirname \"$0\")/argv.$#\"\nexec sleep 100020\n",
        )
        .unwrap();
        std::fs::set_permissions(&program, std::fs::Permissions::from_mode(0o755)).unwrap();
        let cwd_path = std::path::Path::new(&cwd);

        // No server yet: the first launch starts one, with session `pocket` around it.
        let first = private.tmux.launch(cwd_path, std::slice::from_ref(&program)).await;
        assert_eq!(first.as_deref(), Ok("tmux-0"));
        let argv = [program.as_str(), "a b", "$(c)", "-x", "'"].map(String::from);
        let second = private.tmux.launch(cwd_path, &argv).await;
        assert_eq!(second.as_deref(), Ok("tmux-1"));

        let read = |n: usize| std::fs::read_to_string(format!("{bin}/argv.{n}"));
        until(|| read(0).is_ok_and(|s| s.ends_with('\n')) && read(4).is_ok_and(|s| s.ends_with('\n')));
        assert_eq!(read(0).unwrap(), format!("{cwd}\n"));
        assert_eq!(read(4).unwrap(), format!("a b\n$(c)\n-x\n'\n{cwd}\n"));
        assert!(!cwd_path.join("x").exists() && !std::path::Path::new(&bin).join("x").exists());
        // The first window stays the current one.
        let windows = private.run(&["list-windows", "-t", "=pocket", "-F", "#{window_index} #{window_active}"]);
        assert_eq!(windows, "0 1\n1 0\n");
    }
}
''',
        1,
    ),
])

apply(TESTS, [
    (
        """    assert_eq!(r["result"]["hc_version"], Value::Null);
    assert_eq!(r["result"]["launch"], Value::Null);
    assert_eq!(r["result"]["down"], json!([]));
""",
        """    assert_eq!(r["result"]["hc_version"], Value::Null);
    assert_eq!(r["result"]["launch"], "tmux");
    assert_eq!(r["result"]["down"], json!([]));
""",
        1,
    ),
    (
        """    assert!(alive(&private, "%0"));
}
""",
        r'''    assert!(alive(&private, "%0"));
}

/// `pocketd serve` on the private server, as `serve_real`, whose login shell (`/bin/sh`,
/// reading `$HOME/.profile`) finds a fake `claude` in `$HOME/bin` and nothing else. The fake
/// writes the folder it started in to `$HOME/started`, then waits.
fn serve_launcher(home: &Path, private: &PrivateTmux, backend: &str) -> Phone {
    let bin = home.join("bin");
    fs::create_dir_all(&bin).unwrap();
    let claude = bin.join("claude");
    fs::write(&claude, "#!/bin/sh\npwd > \"$HOME/started\"\nexec sleep 100021\n").unwrap();
    fs::set_permissions(&claude, fs::Permissions::from_mode(0o755)).unwrap();
    fs::write(home.join(".profile"), "export PATH=\"$HOME/bin:$PATH\"\n").unwrap();
    let tmux = private.wrapper();
    Phone::start_serve(
        home,
        &home.join("none.sock"),
        &["--backend", backend],
        &[
            ("POCKET_TMUX", tmux.as_str()),
            ("POCKET_PROC_ROOT", "/proc"),
            ("POCKET_TMUX_POLL_MS", "600000"),
            ("SHELL", "/bin/sh"),
        ],
    )
}

#[test]
fn real_start_opens_a_window_in_session_pocket_and_leaves_the_desktop_alone() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let home = dir.path();
    let cwd = folder(home, "a $(touch pwned) 'q'");
    // The desktop's session, its second window in front. The server starts here, so its
    // panes get this HOME and SHELL: a login shell in them reads the test's profile only.
    let out = Command::new(private.wrapper())
        .args(["new-session", "-d", "-s", "desk", "--", "sleep", "100022"])
        .env("HOME", home)
        .env("SHELL", "/bin/sh")
        .output()
        .unwrap();
    assert!(out.status.success(), "{out:?}");
    private.run(&["new-window", "-t", "=desk:", "--", "sleep", "100023"]);
    let windows = ["list-windows", "-a", "-F", "#{session_name} #{window_index} #{window_active}"];
    assert_eq!(private.run(&windows), "desk 0 0\ndesk 1 1\n");

    let mut phone = serve_launcher(home, &private, "tmux");
    let r = phone.hello();
    assert_eq!(r["result"]["launch"], "tmux", "{r}");
    let r = phone.call("agents.kinds", json!({}));
    assert_eq!(
        r["result"],
        json!({"agents": [{"kind": "claude", "label": "Claude Code"}], "templates": []}),
        "{r}"
    );

    let r = phone.call("agent.start", json!({"kind": "claude", "cwd": cwd}));
    assert_eq!(r["result"], json!({"terminal": "tmux-2"}), "{r}");
    until(|| fs::read_to_string(home.join("started")).is_ok_and(|s| s == format!("{cwd}\n")));
    // Listed at once: the chat the phone opens next can read it.
    let r = phone.call("agents.subscribe", json!({}));
    let listed = r["result"]["agents"].as_array().unwrap();
    assert!(listed.iter().any(|a| a["terminal"] == "tmux-2"), "{r}");
    // The login shell, as herdr-core starts it for `shell`.
    let r = phone.call("agent.start", json!({"kind": "shell", "cwd": cwd}));
    assert_eq!(r["result"], json!({"terminal": "tmux-3"}), "{r}");

    // The desktop's front window did not change; the new ones opened behind.
    assert_eq!(
        private.run(&windows),
        "desk 0 0\ndesk 1 1\npocket 0 1\npocket 1 0\n"
    );
    assert!(!home.join("pwned").exists() && !Path::new(&cwd).join("pwned").exists());

    // Templates are herdr-core's; an agent not installed is refused; files cannot be put.
    let r = phone.call("agent.start", json!({"template": "reviewer", "cwd": cwd}));
    assert_eq!(r["error"]["code"], -32602, "{r}");
    let r = phone.call("agent.start", json!({"kind": "codex", "cwd": cwd}));
    assert_eq!(r["error"]["code"], -32602, "{r}");
    let r = phone.call("agent.put", json!({"terminal": "tmux-2", "name": "a.png", "data": "AA=="}));
    assert_eq!(r["error"]["code"], -32045, "{r}");
    assert_eq!(r["error"]["message"], "Attaching files isn't available for tmux yet");
    let panes = private.run(&["list-panes", "-a", "-F", "#{pane_id}"]);
    assert_eq!(panes, "%0\n%1\n%2\n%3\n");
}
''',
        1,
    ),
])

write_all()
PY
```

  Check: the crate does not compile yet (`no method named launch`):

```sh
(cd pocketd && cargo test -p pocketd --no-run 2>&1 | grep -q 'no method named `launch`') && echo "fails as expected"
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

TMUX = "pocketd/crates/pocketd/src/tmux.rs"
SERVE = "pocketd/crates/pocketd/src/serve.rs"

apply(TMUX, [
    # Everything in this file is used now.
    (
        """// Used from plan 04 on; the last of these items is used by plan 22, which removes this line.
#![allow(dead_code)]

""",
        "\n",
        1,
    ),
    (
        """use std::collections::HashMap;
use std::ffi::OsString;
""",
        """use std::collections::HashMap;
use std::ffi::OsString;
use std::path::Path;
""",
        1,
    ),
    # Tmux::launch, after `kill`.
    (
        """    pub async fn kill(&self, pane: u32) -> Result<(), TmuxError> {
        let target = format!("%{pane}");
        self.run(&["kill-pane", "-t", &target]).await.map(|_| ())
    }
""",
        """    pub async fn kill(&self, pane: u32) -> Result<(), TmuxError> {
        let target = format!("%{pane}");
        self.run(&["kill-pane", "-t", &target]).await.map(|_| ())
    }

    /// Starts `argv` in `cwd` in a new window of session `pocket`, behind its current one
    /// (`-d`: no client's window or focus changes); the new pane's address. No server or
    /// no session `pocket`: a new detached session `pocket` holds it. tmux hands a
    /// one-item command to a shell, so one item is started as `env <program>`. An empty
    /// `argv` is tmux's own shell.
    pub async fn launch(&self, cwd: &Path, argv: &[String]) -> Result<String, TmuxError> {
        let cwd = cwd.to_string_lossy();
        let mut command: Vec<&str> = Vec::new();
        if !argv.is_empty() {
            command.push("--");
            if argv.len() == 1 {
                command.push("env");
            }
            command.extend(argv.iter().map(String::as_str));
        }
        let pane = "#{pane_id}";
        let head = ["new-window", "-d", "-P", "-F", pane, "-t", "=pocket:", "-c", &cwd];
        let window = [&head[..], &command].concat();
        let out = match self.run(&window).await {
            Err(TmuxError::NoServer) => self.new_session(&cwd, &command, &window).await,
            Err(TmuxError::Failed(e)) if e.starts_with("can't find session") => {
                self.new_session(&cwd, &command, &window).await
            }
            other => other,
        }?;
        let line = out.trim();
        address_of(line).ok_or_else(|| {
            TmuxError::Failed(format!(
                "tmux gave no pane id: {}",
                line.chars().take(STDERR_LINE).collect::<String>()
            ))
        })
    }

    /// Session `pocket`, detached, with the command as its first window. When another
    /// launch made it meanwhile, the command goes in a new window of it after all.
    async fn new_session(
        &self,
        cwd: &str,
        command: &[&str],
        window: &[&str],
    ) -> Result<String, TmuxError> {
        let head = ["new-session", "-d", "-s", "pocket", "-P", "-F", "#{pane_id}", "-c", cwd];
        let session = [&head[..], command].concat();
        match self.run(&session).await {
            Err(TmuxError::Failed(e)) if e.starts_with("duplicate session") => {
                self.run(window).await
            }
            other => other,
        }
    }
""",
        1,
    ),
])

apply(SERVE, [
    # 1. hello: tmux alone launches in tmux.
    (
        """        // Where `agent.start` goes: herdr-core while it is connected (tmux: plan 22).
        let launch = self.hc.as_ref().map(|_| "hc");
""",
        """        // Where `agent.start` goes: tmux when it is the only backend, else herdr-core
        // while it is connected.
        let launch = match self.backend {
            Backend::Tmux => Some("tmux"),
            _ => self.hc.as_ref().map(|_| "hc"),
        };
""",
        1,
    ),
    # 2. agents.kinds: templates are herdr-core's; none without it.
    (
        """            "agents.kinds" => {
                let hc = connected(&self.hc)?;
                let installed = crate::start::installed().await;
""",
        """            "agents.kinds" => {
                let installed = crate::start::installed().await;
""",
        1,
    ),
    (
        """                    .map(|(kind, label)| json!({"kind": kind, "label": label}))
                    .collect();
                let t: Value = hc
                    .call("templates.list", json!({}))
                    .await
                    .map_err(|e| hc_error(&e))?;
""",
        """                    .map(|(kind, label)| json!({"kind": kind, "label": label}))
                    .collect();
                let t: Value = match self.hc.as_ref() {
                    Some(hc) => hc
                        .call("templates.list", json!({}))
                        .await
                        .map_err(|e| hc_error(&e))?,
                    None => json!({"templates": []}),
                };
""",
        1,
    ),
    # 3. agent.start: to tmux when it is the only backend; a known agent's argv either way.
    (
        """            "agent.start" => {
                let hc = connected(&self.hc)?;
""",
        """            "agent.start" => {
                if self.backend == Backend::Tmux {
                    return self.start_in_tmux(params).await;
                }
                let hc = connected(&self.hc)?;
""",
        1,
    ),
    (
        """                } else {
                    let kind = param_str(params, "kind")?;
                    let known = crate::start::KNOWN.iter().any(|k| k.0 == kind);
                    if !known || !crate::start::installed().await.contains(&kind) {
                        return Err(RpcError::new(
                            INVALID_PARAMS,
                            format!("{kind} is not installed on this machine"),
                        ));
                    }
                    crate::start::agent_argv(kind)
                };
""",
        """                } else {
                    known_argv(param_str(params, "kind")?).await?
                };
""",
        1,
    ),
    (
        """fn unsupported(capability: &str) -> RpcError {""",
        """/// The argv that starts agent `kind` through the login shell; refused unless `kind` is
/// known and installed on this machine.
async fn known_argv(kind: &str) -> Result<Vec<String>, RpcError> {
    let known = crate::start::KNOWN.iter().any(|k| k.0 == kind);
    if !known || !crate::start::installed().await.contains(&kind) {
        return Err(RpcError::new(
            INVALID_PARAMS,
            format!("{kind} is not installed on this machine"),
        ));
    }
    Ok(crate::start::agent_argv(kind))
}

fn unsupported(capability: &str) -> RpcError {""",
        1,
    ),
    (
        """    /// The record of `t` as its backend lists it now (herdr-core's `terminal.list`, or""",
        """    /// `agent.start` when tmux is the only backend: a known agent, or the login shell for
    /// `shell`, in a new window of session `pocket` behind its current one. Templates are
    /// herdr-core's. The new pane is listed before the answer, so its chat can be read.
    async fn start_in_tmux(&mut self, params: &Value) -> Result<Value, RpcError> {
        let cwd = crate::fs::resolve(param_str(params, "cwd")?, &self.home)?;
        if !cwd.is_dir() {
            return Err(RpcError::new(INVALID_PARAMS, "cwd: not a folder")
                .with_data(json!({"kind": "not_found"})));
        }
        if !params["template"].is_null() {
            return Err(RpcError::new(INVALID_PARAMS, "templates need herdr-core"));
        }
        let kind = param_str(params, "kind")?;
        // No argv: tmux starts the machine's own shell.
        let argv = if kind == "shell" {
            Vec::new()
        } else {
            known_argv(kind).await?
        };
        let t = self.tmux.launch(&cwd, &argv).await.map_err(tmux_error)?;
        self.refresh_tmux().await;
        Ok(json!({"terminal": t}))
    }

    /// The record of `t` as its backend lists it now (herdr-core's `terminal.list`, or""",
        1,
    ),
    # 4. agent.put: herdr-core keeps the file; tmux has nowhere yet.
    (
        """            "agent.put" => {
                let t = param_str(params, "terminal")?;
                self.check_run(t, params).await?;
""",
        """            "agent.put" => {
                let t = param_str(params, "terminal")?;
                if t.starts_with("tmux-") {
                    return Err(RpcError::new(
                        UNSUPPORTED,
                        "Attaching files isn't available for tmux yet",
                    ));
                }
                self.check_run(t, params).await?;
""",
        1,
    ),
])

write_all()
PY
```

  Check: it builds with no warning and the tests pass:

```sh
(cd pocketd && cargo build -p pocketd 2>&1 | grep -E '^(warning|error)' ; true)
(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux && POCKET_TEST_TMUX=1 cargo test -p pocketd --bin pocketd tmux::)
```

  The first command must print nothing (a `dead_code` warning means something is left unused:
  stop and report). Never change a test, never add a sleep.

- [ ] 3. **Format, lint, whole suite.** Run `(cd pocketd && cargo fmt)`, then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then `(cd pocketd && cargo test)`;
  `tests/start.rs` (herdr-core's start) must pass unchanged.

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
out="$(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux 2>&1)"
echo "$out" | tail -3
echo "$out" | grep -q '^test result: ok'
echo "$out" | grep -q '^test real_start_opens_a_window_in_session_pocket_and_leaves_the_desktop_alone ... ok$'
unit="$(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --bin pocketd tmux:: 2>&1)"
for t in launch_makes_the_pocket_session_only_when_it_is_missing launch_passes_argv_after_a_double_dash_and_a_shell_as_nothing real_launch_runs_its_argv_as_given_in_a_window_behind; do echo "$unit" | grep -q "^test tmux::tests::$t ... ok$"; done
! grep -q 'allow(dead_code)' pocketd/crates/pocketd/src/tmux.rs
grep -q 'pub async fn launch(&self, cwd: &Path, argv: &\[String\]) -> Result<String, TmuxError>' pocketd/crates/pocketd/src/tmux.rs
grep -q 'async fn start_in_tmux(&mut self, params: &Value)' pocketd/crates/pocketd/src/serve.rs
grep -q 'Backend::Tmux => Some("tmux")' pocketd/crates/pocketd/src/serve.rs
echo "plan 22 ok"
```
