# 10. `Tmux::list`: every tmux pane as a terminal record

**Scope:** `pocketd/crates/pocketd/src/tmux.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §B (list panes; identity of the server;
duplicate linked windows, Unicode, newline titles, pane removal, server restart) with the names
of `00-contracts.md` ("Operations": `list`, "Pane → record": `terminal`). Nothing calls them
from `serve` yet (plan 11 does); the `#![allow(dead_code)]` line at the top of `tmux.rs` stays.

**Prerequisites:** plan 07c is done (must print `ok`):

```sh
grep -q 'async fn term_kill' pocketd/crates/pocketd/src/serve.rs && grep -q 'pub fn parse_titles' pocketd/crates/pocketd/src/tmux.rs && ! grep -q 'pub async fn list' pocketd/crates/pocketd/src/tmux.rs && tmux -V && echo ok
```

## Measured (tmux 3.5a, 2026-12-15)

| Fact | Consequence |
|---|---|
| A new pane's title is the machine's host name (`/proc/sys/kernel/hostname`) until a program sets one | A title equal to the host name is no title; the agent is then named after its folder, as on herdr-core |
| `link-window` makes `list-panes -a` print the linked pane once per session | `parse_rows` (plan 01) already keeps each pane once |
| `select-pane -T` with a newline or tab never puts one into list output | one title per line stays true |
| After `kill-server` and a new server, pane ids start again at `%0`; the server's pid changes | the `tmux-server` label tells the two apart |
| `new-session ... -- sleep 100001` (two or more words) runs the program without a shell | real tests start `sleep`, never a shell that reads the person's rc files |

## Rules

1. `terminal(row, title, proc)` builds an `hc::types::Terminal` for one pane, every value about
   the process from `/proc` (through `Proc`), never from tmux's text:
   - `address` `tmux-<n>`; `argv` = `proc.cmdline(pane_pid)`; `cwd` = `proc.cwd(pane_pid)`
     (lossy UTF-8; `""` when unreadable); `created_ms` = `proc.started_ms(pane_pid)` or `0`;
   - `name` `None`; `title` = the given title, `None` when it is missing or empty;
   - `labels` exactly `{"pocket-backend": "tmux", "tmux-server": "<pid>-<start>", "tmux-pane-pid": "<pane_pid>"}`;
   - `state` `"finished"` when the pane is dead, else `"live"`; `status`, `status_ms`,
     `exit_code`, `finished_ms` all `None`;
   - `foreground`: `proc.foreground(pane_pid)` (its `tpgid`) → `Foreground { pid, name: comm or "", argv: cmdline, cwd }`; `None` when unknown.
2. `Tmux::list(proc)`: FIRST `list-panes -a -F LIST_FORMAT`; `NoServer` → `Ok(vec![])`; any
   other error is returned. No rows → `Ok(vec![])` without a second call. THEN
   `list-panes -a -F TITLE_FORMAT` (`NoServer` here too → `Ok(vec![])`, the server just
   stopped). Each row (tmux's order, each pane once) becomes `terminal(row, title, proc)`, where
   a title equal to the host name is passed as `None`.
3. The host name is `/proc/sys/kernel/hostname`, trimmed; empty or unreadable → none.
4. Tests with a fake tmux run everywhere. Real tests run only with `POCKET_TEST_TMUX=1` (and
   fail if tmux is then missing). Each uses a server of its own: every command goes through a
   wrapper script that drops `TMUX` (it would name the person's own server) and sets
   `TMUX_TMPDIR` to the test's temporary folder; dropping the harness runs `kill-server` on
   that server only. No test waits a fixed time: `until` polls a condition, bounded at 20 s.

## Test table (from the code, fake `/proc`)

| Input | Expected |
|---|---|
| pane `%3`, pane pid 100 (`-zsh`, cwd `/w/a`, start tick 500, boot 1000 s), `tpgid` 200 (`claude --resume x`, cwd `/w/a/sub`) | `tmux-3`, argv `["-zsh"]`, cwd `/w/a`, created 1 005 000, foreground pid 200 named `claude`; kind Claude |
| dead pane `%0`, nothing in `/proc`, title `""` | `tmux-0`, argv `[]`, cwd `""`, created 0, title `None`, state `finished`, no agent |
| rows `%4`, `%5`, `%4`; titles `%4 <host name>`, `%5 build: x;y` | `[("tmux-4", None), ("tmux-5", "build: x;y")]`, exactly two calls |
| rows answer "no server running on …" | `Ok([])`, one call |
| rows `%1 …`, titles answer "no server" | `Ok([])` |
| rows answer "server exited unexpectedly" (exit 1) | `Err(Failed("server exited unexpectedly"))` |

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

TMUX = "pocketd/crates/pocketd/src/tmux.rs"

apply(TMUX, [
    (
        """        assert_eq!(Tmux::from_vars(Some("".into()), None).program, "tmux");
    }
}
""",
        r'''        assert_eq!(Tmux::from_vars(Some("".into()), None).program, "tmux");
    }

    /// A fake `/proc` entry for `pid`: its `stat` (process group `tpgid` in front of its
    /// terminal, started `ticks` after boot), `comm`, `cmdline` and `cwd` link.
    fn fake_proc(root: &std::path::Path, pid: i32, tpgid: i32, ticks: u64, argv: &[&str], cwd: &str) {
        let dir = root.join(pid.to_string());
        std::fs::create_dir_all(&dir).unwrap();
        let name = argv[0].rsplit('/').next().unwrap();
        std::fs::write(
            dir.join("stat"),
            format!("{pid} ({name}) S 1 {pid} {pid} 34816 {tpgid} 4194560 0 0 0 0 0 0 0 0 20 0 1 0 {ticks} 0 0\n"),
        )
        .unwrap();
        std::fs::write(dir.join("comm"), format!("{name}\n")).unwrap();
        let cmdline: String = argv.iter().map(|a| format!("{a}\0")).collect();
        std::fs::write(dir.join("cmdline"), cmdline).unwrap();
        std::os::unix::fs::symlink(cwd, dir.join("cwd")).unwrap();
    }

    fn row(pane: u32, pane_pid: i32, dead: bool) -> PaneRow {
        PaneRow {
            pane,
            pane_pid,
            dead,
            server: Server { pid: 9, start: 100 },
        }
    }

    #[test]
    fn a_pane_becomes_a_terminal_record_from_proc() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path();
        std::fs::write(root.join("stat"), "cpu 1 2 3\nbtime 1000\n").unwrap();
        // The pane runs a login zsh (pid 100); in front of it runs Claude (pid 200).
        fake_proc(root, 100, 200, 500, &["-zsh"], "/w/a");
        fake_proc(root, 200, 200, 700, &["claude", "--resume", "x"], "/w/a/sub");
        let t = terminal(&row(3, 100, false), Some("hé 漢"), &Proc::at(root));
        assert_eq!(t.address, "tmux-3");
        assert_eq!(t.argv, ["-zsh"]);
        assert_eq!(t.cwd, "/w/a");
        assert_eq!(t.created_ms, 1_005_000);
        assert_eq!(t.title.as_deref(), Some("hé 漢"));
        assert_eq!(t.name, None);
        assert_eq!(t.state, "live");
        assert_eq!(t.status, None);
        assert_eq!(
            t.labels,
            HashMap::from([
                ("pocket-backend".to_string(), "tmux".to_string()),
                ("tmux-server".to_string(), "9-100".to_string()),
                ("tmux-pane-pid".to_string(), "100".to_string()),
            ])
        );
        assert_eq!(
            t.foreground,
            Some(Foreground {
                pid: 200,
                name: "claude".into(),
                argv: vec!["claude".into(), "--resume".into(), "x".into()],
                cwd: "/w/a/sub".into(),
            })
        );
        // The same code as for herdr-core's records tells the agent.
        let agent = agents::agent_from_terminal(&t).unwrap();
        assert_eq!(agent.kind, AgentKind::Claude);
        assert_eq!(agent.title, "hé 漢");
    }

    #[test]
    fn a_pane_without_proc_or_title_is_still_a_record() {
        let dir = tempfile::tempdir().unwrap();
        let t = terminal(&row(0, 4242, true), Some(""), &Proc::at(dir.path()));
        assert_eq!(t.address, "tmux-0");
        assert!(t.argv.is_empty());
        assert_eq!((t.cwd.as_str(), t.created_ms), ("", 0));
        assert_eq!(t.title, None);
        assert_eq!(t.foreground, None);
        // A dead pane is finished: no agent is shown for it.
        assert_eq!(t.state, "finished");
        assert!(agents::agent_from_terminal(&t).is_none());
    }

    /// A fake tmux that logs its arguments to `dir/calls` and answers `list-panes` with
    /// `rows` for the list format and `titles` for the title format.
    fn lister(dir: &std::path::Path, rows: &str, titles: &str) -> Tmux {
        let log = dir.join("calls");
        tmux(
            dir,
            &format!(
                "printf '%s|' \"$@\" >> '{}'; echo >> '{}'
case \"$4\" in
  '{LIST_FORMAT}') {rows} ;;
  '{TITLE_FORMAT}') {titles} ;;
  *) echo \"unexpected: $*\" >&2; exit 1 ;;
esac",
                log.display(),
                log.display()
            ),
        )
    }

    fn calls(dir: &std::path::Path) -> Vec<String> {
        std::fs::read_to_string(dir.join("calls"))
            .unwrap_or_default()
            .lines()
            .map(str::to_string)
            .collect()
    }

    #[tokio::test]
    async fn list_asks_the_numbers_then_the_titles() {
        let dir = tempfile::tempdir().unwrap();
        let host = host_name().unwrap_or_default();
        let t = lister(
            dir.path(),
            "printf '%%4 10 0 9 100\\n%%5 11 0 9 100\\n%%4 10 0 9 100\\n'",
            &format!("printf '%%4 {host}\\n%%5 build: x;y\\n'"),
        );
        let list = t.list(&Proc::at(dir.path())).await.unwrap();
        let got: Vec<(&str, Option<&str>)> = list
            .iter()
            .map(|t| (t.address.as_str(), t.title.as_deref()))
            .collect();
        // tmux's default title, the host name, is no title.
        assert_eq!(got, [("tmux-4", None), ("tmux-5", Some("build: x;y"))]);
        assert_eq!(
            calls(dir.path()),
            [
                format!("list-panes|-a|-F|{LIST_FORMAT}|"),
                format!("list-panes|-a|-F|{TITLE_FORMAT}|"),
            ]
        );
    }

    #[tokio::test]
    async fn no_server_is_no_panes() {
        let dir = tempfile::tempdir().unwrap();
        let none = "echo 'no server running on /tmp/tmux-1000/default' >&2; exit 1";
        let t = lister(dir.path(), none, "exit 0");
        assert_eq!(t.list(&Proc::at(dir.path())).await, Ok(vec![]));
        assert_eq!(calls(dir.path()).len(), 1);
        // The server stopped between the two questions: its panes are gone too.
        let t = lister(dir.path(), "echo '%1 10 0 9 100'", none);
        assert_eq!(t.list(&Proc::at(dir.path())).await, Ok(vec![]));
        // No pane at all: the titles are not asked.
        let t = lister(dir.path(), "exit 0", "exit 1");
        assert_eq!(t.list(&Proc::at(dir.path())).await, Ok(vec![]));
    }

    #[tokio::test]
    async fn a_failing_tmux_is_an_error_not_an_empty_list() {
        let dir = tempfile::tempdir().unwrap();
        let t = lister(dir.path(), "echo 'server exited unexpectedly' >&2; exit 1", "exit 0");
        assert_eq!(
            t.list(&Proc::at(dir.path())).await,
            Err(TmuxError::Failed("server exited unexpectedly".into()))
        );
    }

    /// The real tmux on `PATH`, or `None` when real tmux tests are not asked for
    /// (`POCKET_TEST_TMUX=1`). Asked for and missing is a failure.
    fn real_tmux() -> Option<std::path::PathBuf> {
        if std::env::var("POCKET_TEST_TMUX").as_deref() != Ok("1") {
            return None;
        }
        let path = std::env::var_os("PATH").unwrap_or_default();
        let found = std::env::split_paths(&path)
            .map(|d| d.join("tmux"))
            .find(|p| p.is_file());
        assert!(found.is_some(), "POCKET_TEST_TMUX=1 but tmux is not on PATH");
        found
    }

    /// A tmux server of the test's own: every command goes through a wrapper that sets a
    /// private `TMUX_TMPDIR` (and drops `TMUX`, which would name the person's server).
    /// Dropping it kills that server only.
    struct Private {
        dir: tempfile::TempDir,
        tmux: Tmux,
    }

    impl Private {
        fn start() -> Option<Private> {
            let real = real_tmux()?;
            let dir = tempfile::tempdir().unwrap();
            let sockets = dir.path().join("sockets");
            std::fs::create_dir(&sockets).unwrap();
            let program = fake(
                dir.path(),
                &format!(
                    "unset TMUX\nTMUX_TMPDIR='{}' exec '{}' -f /dev/null \"$@\"",
                    sockets.display(),
                    real.display()
                ),
            );
            Some(Private {
                dir,
                tmux: Tmux::from_vars(Some(program), None),
            })
        }

        /// `tmux <args>` on the private server; its stdout. A failure fails the test.
        fn run(&self, args: &[&str]) -> String {
            let out = self.command(args);
            assert!(out.status.success(), "tmux {args:?}: {out:?}");
            String::from_utf8(out.stdout).unwrap()
        }

        fn command(&self, args: &[&str]) -> std::process::Output {
            std::process::Command::new(&self.tmux.program)
                .args(args)
                .output()
                .unwrap()
        }

        /// A folder of the test's own, its real path (as `/proc` gives it).
        fn folder(&self, name: &str) -> String {
            let path = self.dir.path().join(name);
            std::fs::create_dir_all(&path).unwrap();
            path.canonicalize().unwrap().to_string_lossy().into_owned()
        }

        /// Waits until the pane `pane` (`%n`) runs `program`: tmux starts the pane's
        /// process before it answers, but the process may not have exec'd yet.
        fn wait_for(&self, pane: &str, program: &str) -> i32 {
            let pid: i32 = self
                .run(&["display-message", "-p", "-t", pane, "#{pane_pid}"])
                .trim()
                .parse()
                .unwrap();
            until(|| Proc::system().cmdline(pid).first().map(String::as_str) == Some(program));
            pid
        }
    }

    impl Drop for Private {
        fn drop(&mut self) {
            let _ = self.command(&["kill-server"]);
        }
    }

    /// Polls `done` until it holds; fails after 20 s.
    fn until(done: impl Fn() -> bool) {
        let start = std::time::Instant::now();
        while !done() {
            assert!(start.elapsed() < Duration::from_secs(20), "condition not met in 20 s");
            std::thread::sleep(Duration::from_millis(10));
        }
    }

    #[tokio::test]
    async fn real_no_server_is_no_panes() {
        let Some(private) = Private::start() else {
            return;
        };
        assert_eq!(private.tmux.list(&Proc::system()).await, Ok(vec![]));
        // Listing never starts a server.
        assert!(!private.command(&["list-sessions"]).status.success());
    }

    #[tokio::test]
    async fn real_two_panes_in_one_folder_stay_distinct() {
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("same");
        private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "sleep", "100001"]);
        private.run(&["split-window", "-t", "=a:", "-c", &cwd, "--", "sleep", "100002"]);
        let first = private.wait_for("%0", "sleep");
        let second = private.wait_for("%1", "sleep");
        let list = private.tmux.list(&Proc::system()).await.unwrap();
        assert_eq!(list.len(), 2, "{list:?}");
        assert_eq!((list[0].address.as_str(), list[1].address.as_str()), ("tmux-0", "tmux-1"));
        assert_eq!((list[0].cwd.as_str(), list[1].cwd.as_str()), (cwd.as_str(), cwd.as_str()));
        assert_eq!(list[0].argv, ["sleep", "100001"]);
        assert_eq!(list[1].argv, ["sleep", "100002"]);
        assert_eq!(list[0].foreground.as_ref().unwrap().pid, first);
        assert_eq!(list[1].foreground.as_ref().unwrap().pid, second);
        assert_eq!(list[0].labels["tmux-pane-pid"], first.to_string());
        assert_eq!(list[1].labels["tmux-pane-pid"], second.to_string());
        assert_eq!(list[0].labels["tmux-server"], list[1].labels["tmux-server"]);
        // tmux's default title is the host name: no title.
        assert_eq!(list[0].title, None);
        assert!(list[0].created_ms > 0);
    }

    #[tokio::test]
    async fn real_a_linked_window_lists_its_pane_once() {
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("w");
        private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "sleep", "100003"]);
        private.run(&["new-session", "-d", "-s", "b", "-c", &cwd, "--", "sleep", "100004"]);
        private.run(&["link-window", "-s", "=a:0", "-t", "=b:5"]);
        // tmux itself lists the linked pane twice.
        let raw = private.run(&["list-panes", "-a", "-F", "#{pane_id}"]);
        assert_eq!(raw.lines().count(), 3, "{raw}");
        let list = private.tmux.list(&Proc::system()).await.unwrap();
        let addresses: Vec<&str> = list.iter().map(|t| t.address.as_str()).collect();
        assert_eq!(addresses, ["tmux-0", "tmux-1"]);
    }

    #[tokio::test]
    async fn real_titles_keep_unicode_and_never_split_a_record() {
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("w");
        private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "sleep", "100005"]);
        private.run(&["split-window", "-t", "=a:", "-c", &cwd, "--", "sleep", "100006"]);
        private.run(&["select-pane", "-t", "%0", "-T", "hé 漢 ✓ $(x);'q'"]);
        private.run(&["select-pane", "-t", "%1", "-T", "one\n%7 0 0 1 1\ttwo"]);
        let list = private.tmux.list(&Proc::system()).await.unwrap();
        assert_eq!(list.len(), 2, "{list:?}");
        assert_eq!(list[0].title.as_deref(), Some("hé 漢 ✓ $(x);'q'"));
        let second = list[1].title.clone().unwrap_or_default();
        assert!(!second.contains('\n') && !second.contains('\t'), "{second:?}");
        assert_eq!(list[1].address, "tmux-1");
    }

    #[tokio::test]
    async fn real_a_removed_pane_leaves_the_list() {
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("w");
        private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "sleep", "100007"]);
        private.run(&["split-window", "-t", "=a:", "-c", &cwd, "--", "sleep", "100008"]);
        assert_eq!(private.tmux.list(&Proc::system()).await.unwrap().len(), 2);
        private.run(&["kill-pane", "-t", "%1"]);
        let list = private.tmux.list(&Proc::system()).await.unwrap();
        let addresses: Vec<&str> = list.iter().map(|t| t.address.as_str()).collect();
        assert_eq!(addresses, ["tmux-0"]);
    }

    #[tokio::test]
    async fn real_a_restarted_server_has_a_new_identity() {
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("w");
        private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "sleep", "100009"]);
        let before = private.tmux.list(&Proc::system()).await.unwrap();
        private.run(&["kill-server"]);
        until(|| !private.command(&["list-sessions"]).status.success());
        private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "sleep", "100010"]);
        let after = private.tmux.list(&Proc::system()).await.unwrap();
        // Pane ids start again: the same address, another server and another process.
        assert_eq!((before[0].address.as_str(), after[0].address.as_str()), ("tmux-0", "tmux-0"));
        assert_ne!(before[0].labels["tmux-server"], after[0].labels["tmux-server"]);
        assert_ne!(before[0].labels["tmux-pane-pid"], after[0].labels["tmux-pane-pid"]);
    }
}
''',
        1,
    ),
])

write_all()
PY
```

  Check: the tests do not compile yet (`terminal`, `list`, `host_name` are missing):

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd tmux:: 2>&1 | grep -c 'error') ; echo "(expected: a number above 0)"
```

- [ ] 2. **Add `terminal`, `host_name` and `Tmux::list`.** Run this from the repo root
  exactly as written (same rule as step 1):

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
    # 1. Imports.
    (
        "use agents::AgentKind;\n",
        "use agents::proc::Proc;\nuse agents::AgentKind;\nuse hc::types::{Foreground, Terminal};\n",
        1,
    ),
    # 2. A pane's terminal record, after `parse_titles`.
    (
        "/// The byte that stops an agent's turn in a tmux pane",
        """/// The terminal record of a pane, so everything built on herdr-core's records works on
/// it. What runs in the pane, where and since when come from `/proc`, never from tmux's text.
pub fn terminal(row: &PaneRow, title: Option<&str>, proc: &Proc) -> Terminal {
    let pid = row.pane_pid;
    let cwd = |pid: i32| {
        proc.cwd(pid)
            .map(|p| p.to_string_lossy().into_owned())
            .unwrap_or_default()
    };
    let foreground = proc.foreground(pid).map(|fg| Foreground {
        pid: fg,
        name: proc.comm(fg).unwrap_or_default(),
        argv: proc.cmdline(fg),
        cwd: cwd(fg),
    });
    let labels = HashMap::from([
        ("pocket-backend".to_string(), "tmux".to_string()),
        ("tmux-server".to_string(), row.server.label()),
        ("tmux-pane-pid".to_string(), pid.to_string()),
    ]);
    Terminal {
        address: format!("tmux-{}", row.pane),
        argv: proc.cmdline(pid),
        cwd: cwd(pid),
        created_ms: proc.started_ms(pid).unwrap_or(0),
        name: None,
        title: title.filter(|t| !t.is_empty()).map(str::to_string),
        labels,
        state: if row.dead { "finished" } else { "live" }.to_string(),
        status: None,
        status_ms: None,
        foreground,
        exit_code: None,
        finished_ms: None,
    }
}

/// The machine's host name: tmux titles a pane with it until a program sets another.
fn host_name() -> Option<String> {
    let name = std::fs::read_to_string("/proc/sys/kernel/hostname").ok()?;
    let name = name.trim();
    (!name.is_empty()).then(|| name.to_string())
}

/// The byte that stops an agent's turn in a tmux pane""",
        1,
    ),
    # 3. `list`, after `run`.
    (
        """            .unwrap_or(Err(TmuxError::Timeout))
    }
}
""",
        """            .unwrap_or(Err(TmuxError::Timeout))
    }

    /// Every pane of the server as a terminal record, in tmux's order, each pane once. No
    /// server is no panes. A title equal to the host name (tmux's default) is no title.
    pub async fn list(&self, proc: &Proc) -> Result<Vec<Terminal>, TmuxError> {
        let rows = match self.run(&["list-panes", "-a", "-F", LIST_FORMAT]).await {
            Ok(text) => parse_rows(&text),
            Err(TmuxError::NoServer) => return Ok(Vec::new()),
            Err(e) => return Err(e),
        };
        if rows.is_empty() {
            return Ok(Vec::new());
        }
        let panes: Vec<u32> = rows.iter().map(|r| r.pane).collect();
        let titles = match self.run(&["list-panes", "-a", "-F", TITLE_FORMAT]).await {
            Ok(text) => parse_titles(&text, &panes),
            // The server stopped between the two questions: its panes are gone.
            Err(TmuxError::NoServer) => return Ok(Vec::new()),
            Err(e) => return Err(e),
        };
        let host = host_name();
        Ok(rows
            .iter()
            .map(|r| {
                let title = titles
                    .get(&r.pane)
                    .map(String::as_str)
                    .filter(|t| Some(*t) != host.as_deref());
                terminal(r, title, proc)
            })
            .collect())
    }
}
""",
        1,
    ),
])

write_all()
PY
```

  Check: the fake-tmux tests pass, then the real ones:

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd tmux::)
(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --bin pocketd tmux::)
```

  Both must end with `test result: ok`. If a `real_` test fails, read its message; never
  change a test, never add a sleep, never add `#[allow(...)]`.

- [ ] 3. **Format, lint, whole suite.** Run `(cd pocketd && cargo fmt)`, then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then `(cd pocketd && cargo test)`.
  All must pass. Leave the `#![allow(dead_code)]` line at the top of `tmux.rs` as it is.

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
out="$(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --bin pocketd tmux:: 2>&1)"
echo "$out" | tail -3
echo "$out" | grep -q '^test result: ok'
test "$(echo "$out" | grep -c '^test tmux::tests::real_.* ok$')" -eq 6
grep -q 'pub async fn list(&self, proc: &Proc) -> Result<Vec<Terminal>, TmuxError>' pocketd/crates/pocketd/src/tmux.rs
grep -q 'pub fn terminal(row: &PaneRow, title: Option<&str>, proc: &Proc) -> Terminal' pocketd/crates/pocketd/src/tmux.rs
grep -q '^#!\[allow(dead_code)\]' pocketd/crates/pocketd/src/tmux.rs
echo "plan 10 ok"
```
