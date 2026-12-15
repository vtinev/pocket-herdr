# 11. `serve` lists tmux panes: merged with herdr-core, polled only while watched

**Scope:** `pocketd/crates/pocketd/src/serve.rs`, `pocketd/crates/pocketd/src/state.rs`,
`pocketd/crates/pocketd/src/tmux.rs`, `pocketd/crates/pocketd/tests/tmux.rs`,
`pocketd/crates/pocketd/tests/common/mod.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §A ("In mixed mode keep healthy results when
one source fails, mark that source stale and refuse its actions. Deduplicate only verified
identical processes, preferring hc") and §B ("Feed R/serve.rs list ... Poll only while watched,
stop on cancellation and disconnect"), with the `00-contracts.md` rows "Tmux poll", "Grants" and
"Capabilities on agents". Reading, typing and the rest stay as they are (plans 12–22).

**Prerequisites:** plan 10 is done (must print `ok`):

```sh
grep -q 'pub async fn list(&self, proc: &Proc)' pocketd/crates/pocketd/src/tmux.rs && ! grep -q 'pub const GRANTS' pocketd/crates/pocketd/src/tmux.rs && ! grep -q 'async fn publish' pocketd/crates/pocketd/src/serve.rs && echo ok
```

`serve.rs` is about 2,900 lines: never read it whole. Every change to the three source files is
made by the script in step 2, which checks each piece of old text first and writes nothing
unless all match.

## Rules

1. `tmux::GRANTS = ["screen", "history"]`; `tmux::why_not(c)`: `"Model control isn't available
   for tmux yet"` for `model`, else `"Not available for tmux yet"`; `tmux::mark(agent)` sets
   `backend = "tmux"`, `capabilities = GRANTS`, and a reason (`why_not`) for every name of
   `CAPABILITIES` that is not granted, except `launch` (a machine-level capability).
2. `AgentTable::replace` (state.rs) marks the agent of a record labelled
   `pocket-backend: tmux` with `tmux::mark`. A record labelled `pocket-stale` (`state::STALE`)
   gets `capabilities = []` and that label's text as the reason of every capability except
   `launch`. herdr-core's own records carry neither label: their JSON does not change.
3. The session keeps each source's last records (`hc_terms`, `tmux_terms`) and a `Tmux`
   (`Tmux::from_env()`). `refresh()` re-reads herdr-core (when connected), `refresh_tmux()`
   re-reads tmux (`Tmux::list(&Proc::system())`); both end in `publish()`.
4. `publish()` merges: herdr-core's records first, then every tmux record whose foreground pid is
   not the foreground pid of a herdr-core record (the same process: herdr-core's wins). Then
   prompts, the table, `agents.changed` and the chats, exactly as `refresh` did before.
5. A herdr-core record whose address starts with `tmux-` is left out, with a log line
   (`hc_only`): `tmux-` addresses are tmux's.
6. A source that fails keeps its last records, labelled stale (rule 2), and the other source's
   records go on (principle: stale shows as stale; unavailable things stay, dimmed, with their
   reason). Reasons: tmux list fails → `"tmux isn't answering: this is the last state seen"`;
   herdr-core's list fails in `both` → `"herdr-core isn't answering: this is the last state seen"`;
   herdr-core hangs up in `both` → `"herdr-core stopped: reconnect to see its agents"`, `down`
   gets `"hc"`, and the link goes on. With `--backend hc` both failures behave exactly as before
   (a list failure changes nothing; a hang-up ends pocketd with exit 1). No server is no panes,
   not a failure (plan 10).
7. `hello` lists tmux once (when the backend includes tmux), so `agents.subscribe` has its panes
   at once. After that tmux is asked again every `TMUX_POLL` (2 s; `POCKET_TMUX_POLL_MS` in
   tests) only while `tmux_watched()`: the backend includes tmux AND (the list is subscribed OR a
   chat is open). Closing the last chat stops it; end of input ends pocketd.
8. `read_asks` no longer needs herdr-core (it reads through `term_read`), and skips stale records.

## Test table (fake tmux and fake `/proc`, `tests/tmux.rs`)

| Test | Expected |
|---|---|
| `tmux_panes_are_listed_with_what_they_can_do` | `tmux-1` claude "fix the build" `/w/a`, backend tmux, capabilities `["screen","history"]`, six reasons; `tmux-2` shell "b" |
| `both_lists_herdr_core_first_and_each_agent_once` | `["t1", "tmux-2"]`: `tmux-1` runs t1's pid, `tmux-9` from herdr-core is left out; t1 has no `backend`/`capabilities` keys |
| `a_change_in_tmux_reaches_the_watching_phone` | `agents.changed` with `removed: ["tmux-2"]` |
| `tmux_is_asked_only_while_its_panes_are_watched` | 1 list after hello, still 1 after 20 calls; grows with a chat open; frozen after `chat.unsubscribe`; grows after `agents.subscribe` |
| `a_failing_tmux_keeps_its_panes_dimmed_with_the_reason` | both panes upserted with `capabilities: []`, `removed: []`; back to the grants when tmux answers |
| `herdr_core_stopping_keeps_tmux_going_in_both` | t1 upserted stale ("herdr-core stopped: …"); tmux changes still arrive |
| `herdr_core_stopping_still_ends_a_herdr_core_link` | pocketd exits with 1 (as before) |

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

TESTS = "pocketd/crates/pocketd/tests/tmux.rs"
COMMON = "pocketd/crates/pocketd/tests/common/mod.rs"

apply(COMMON, [
    (
        """    /// Replace what `terminal.list` reports, without telling subscribers.
""",
        """    /// Hang up every event subscription, as a herdr-core that stops does.
    pub fn close_subscribers(&self) {
        for s in self.shared.subscribers.lock().unwrap().drain(..) {
            let _ = s.shutdown(std::net::Shutdown::Both);
        }
    }

    /// Replace what `terminal.list` reports, without telling subscribers.
""",
        1,
    ),
])

apply(TESTS, [
    (
        """#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {""",
        r'''/// A fake tmux in `dir/bin` that logs each call to `dir/bin/tmux.log` and answers
/// `list-panes` from the files `dir/bin/rows` (the list format) and `dir/bin/titles` (the
/// title format). While a file `dir/bin/fail` exists it fails, as a broken tmux would.
fn fake_panes(dir: &Path, rows: &str, titles: &str) -> String {
    let bin = dir.join("bin");
    set_panes(dir, rows, titles);
    fake_bin(
        &bin,
        "tmux",
        &format!(
            "b='{}'
printf '%s\\n' \"$*\" >> \"$b/tmux.log\"
[ -e \"$b/fail\" ] && {{ echo 'server exited unexpectedly' >&2; exit 1; }}
case \"$1 $4\" in
  'list-panes #{{pane_id}} #{{pane_pid}} #{{pane_dead}} #{{pid}} #{{start_time}}') cat \"$b/rows\" ;;
  'list-panes #{{pane_id}} #{{pane_title}}') cat \"$b/titles\" ;;
  *) echo \"unexpected: $*\" >&2; exit 1 ;;
esac",
            bin.display()
        ),
    );
    bin.join("tmux").to_string_lossy().into_owned()
}

/// What the fake tmux of [`fake_panes`] lists from now on (each file replaced whole).
fn set_panes(dir: &Path, rows: &str, titles: &str) {
    let bin = dir.join("bin");
    fs::create_dir_all(&bin).unwrap();
    for (name, text) in [("rows", rows), ("titles", titles)] {
        fs::write(bin.join("next"), text).unwrap();
        fs::rename(bin.join("next"), bin.join(name)).unwrap();
    }
}

/// How many times tmux was asked for its panes' numbers.
fn pane_lists(dir: &Path) -> usize {
    tmux_calls(&dir.join("bin"))
        .iter()
        .filter(|c| c.starts_with("list-panes -a -F #{pane_id} #{pane_pid}"))
        .count()
}

/// A process in the fake `/proc` the served pocketd reads (`<dir>/no-proc`): `argv`,
/// running in `cwd`, with the process group `tpgid` in front of its terminal.
fn fake_proc(dir: &Path, pid: i32, tpgid: i32, argv: &[&str], cwd: &str) {
    let p = dir.join("no-proc").join(pid.to_string());
    fs::create_dir_all(&p).unwrap();
    let name = argv[0].trim_start_matches('-');
    fs::write(
        p.join("stat"),
        format!("{pid} ({name}) S 1 {pid} {pid} 34816 {tpgid} 4194560 0 0 0 0 0 0 0 0 20 0 1 0 500 0 0\n"),
    )
    .unwrap();
    fs::write(p.join("comm"), format!("{name}\n")).unwrap();
    let cmdline: String = argv.iter().map(|a| format!("{a}\0")).collect();
    fs::write(p.join("cmdline"), cmdline).unwrap();
    std::os::unix::fs::symlink(cwd, p.join("cwd")).unwrap();
}

/// Pane `%1`: a login zsh (pid 101) running Claude (pid 201) in `/w/a`. Pane `%2`: a zsh
/// at its prompt (pid 102) in `/w/b`.
fn two_panes(dir: &Path) {
    fake_proc(dir, 101, 201, &["-zsh"], "/w/a");
    fake_proc(dir, 201, 201, &["claude"], "/w/a");
    fake_proc(dir, 102, 102, &["-zsh"], "/w/b");
}

const ROWS: &str = "%1 101 0 9 100\n%2 102 0 9 100\n";
const TITLES: &str = "%1 fix the build\n%2 \n";

/// `pocketd serve --backend <backend>` with the fake tmux of [`fake_panes`], asked every
/// 20 ms while watched.
fn serve_panes(dir: &Path, socket: &Path, backend: &str, tmux: &str) -> Phone {
    Phone::start_serve(
        dir,
        socket,
        &["--backend", backend],
        &[("POCKET_TMUX", tmux), ("POCKET_TMUX_POLL_MS", "20")],
    )
}

fn terminals(agents: &Value) -> Vec<String> {
    agents
        .as_array()
        .unwrap()
        .iter()
        .map(|a| a["terminal"].as_str().unwrap().to_string())
        .collect()
}

fn tmux_reasons() -> Value {
    let no = "Not available for tmux yet";
    json!({"keys": no, "send": no, "answer": no, "interrupt": no, "end": no,
           "model": "Model control isn't available for tmux yet"})
}

#[test]
fn tmux_panes_are_listed_with_what_they_can_do() {
    let dir = tempfile::tempdir().unwrap();
    two_panes(dir.path());
    let tmux = fake_panes(dir.path(), ROWS, TITLES);
    let mut phone = serve_panes(dir.path(), &dir.path().join("none.sock"), "tmux", &tmux);
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let agents = &r["result"]["agents"];
    assert_eq!(terminals(agents), ["tmux-1", "tmux-2"], "{r}");
    let claude = &agents[0];
    assert_eq!(claude["kind"], "claude");
    assert_eq!(claude["title"], "fix the build");
    assert_eq!(claude["cwd"], "/w/a");
    assert_eq!(claude["backend"], "tmux");
    assert_eq!(claude["capabilities"], json!(["screen", "history"]));
    assert_eq!(claude["unavailable_reasons"], tmux_reasons());
    let shell = &agents[1];
    assert_eq!(shell["kind"], "shell");
    assert_eq!(shell["title"], "b");
    assert_eq!(shell["backend"], "tmux");
}

#[test]
fn both_lists_herdr_core_first_and_each_agent_once() {
    let dir = tempfile::tempdir().unwrap();
    // Pane %1 runs the very process herdr-core shows as t1 (pid 1): herdr-core's wins.
    fake_proc(dir.path(), 101, 1, &["-zsh"], "/w/a");
    fake_proc(dir.path(), 1, 1, &["claude"], "/w/a");
    fake_proc(dir.path(), 102, 102, &["-zsh"], "/w/b");
    // A herdr-core terminal named like a pane is left out.
    let mut odd = claude_terminal("tmux-9", "/w/c", "idle");
    odd["foreground"]["pid"] = json!(7);
    let hc = FakeHc::start(
        dir.path(),
        vec![claude_terminal("t1", "/w/a", "working"), odd],
    );
    let tmux = fake_panes(dir.path(), ROWS, TITLES);
    let mut phone = serve_panes(dir.path(), &hc.path, "both", &tmux);
    phone.hello();
    let r = phone.call("agents.subscribe", json!({}));
    let agents = &r["result"]["agents"];
    assert_eq!(terminals(agents), ["t1", "tmux-2"], "{r}");
    // herdr-core's agent is sent as in release 1: no backend, no capabilities.
    assert!(agents[0].get("backend").is_none(), "{r}");
    assert!(agents[0].get("capabilities").is_none(), "{r}");
    assert_eq!(agents[1]["backend"], "tmux");
}

#[test]
fn a_change_in_tmux_reaches_the_watching_phone() {
    let dir = tempfile::tempdir().unwrap();
    two_panes(dir.path());
    let tmux = fake_panes(dir.path(), ROWS, TITLES);
    let mut phone = serve_panes(dir.path(), &dir.path().join("none.sock"), "tmux", &tmux);
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    set_panes(dir.path(), "%1 101 0 9 100\n", "%1 fix the build\n");
    let n = phone.notification("agents.changed");
    assert_eq!(n["params"]["removed"], json!(["tmux-2"]), "{n}");
}

#[test]
fn tmux_is_asked_only_while_its_panes_are_watched() {
    let dir = tempfile::tempdir().unwrap();
    two_panes(dir.path());
    let tmux = fake_panes(dir.path(), ROWS, TITLES);
    let mut phone = Phone::start_serve(
        dir.path(),
        &dir.path().join("none.sock"),
        &["--backend", "tmux"],
        &[("POCKET_TMUX", tmux.as_str()), ("POCKET_TMUX_POLL_MS", "1")],
    );
    let round_trips = |phone: &mut Phone| {
        for _ in 0..20 {
            assert!(phone.call("mods.list", json!({}))["result"].is_object());
        }
    };
    phone.hello();
    // hello lists once; nothing is watched, so nothing more is asked.
    assert_eq!(pane_lists(dir.path()), 1);
    round_trips(&mut phone);
    assert_eq!(pane_lists(dir.path()), 1);

    // An open chat is watched (its agent has no log yet: the chat waits).
    let r = phone.call("chat.subscribe", json!({"terminal": "tmux-1"}));
    let sub = r["result"]["sub"].clone();
    assert_eq!(r["result"]["waiting"], true, "{r}");
    let start = std::time::Instant::now();
    while pane_lists(dir.path()) < 3 {
        assert!(start.elapsed() < WAIT, "tmux was not asked again");
        std::thread::yield_now();
    }
    // Closed: no more questions.
    phone.call("chat.unsubscribe", json!({"sub": sub}));
    let asked = pane_lists(dir.path());
    round_trips(&mut phone);
    assert_eq!(pane_lists(dir.path()), asked);

    // The list is watched.
    phone.call("agents.subscribe", json!({}));
    let start = std::time::Instant::now();
    while pane_lists(dir.path()) < asked + 2 {
        assert!(start.elapsed() < WAIT, "tmux was not asked again");
        std::thread::yield_now();
    }
}

#[test]
fn a_failing_tmux_keeps_its_panes_dimmed_with_the_reason() {
    let dir = tempfile::tempdir().unwrap();
    two_panes(dir.path());
    let tmux = fake_panes(dir.path(), ROWS, TITLES);
    let mut phone = serve_panes(dir.path(), &dir.path().join("none.sock"), "tmux", &tmux);
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    fs::write(dir.path().join("bin/fail"), "").unwrap();
    let n = phone.notification("agents.changed");
    let upsert = &n["params"]["upsert"];
    assert_eq!(terminals(upsert), ["tmux-1", "tmux-2"], "{n}");
    assert_eq!(n["params"]["removed"], json!([]));
    let why = "tmux isn't answering: this is the last state seen";
    assert_eq!(upsert[0]["capabilities"], json!([]));
    assert_eq!(upsert[0]["unavailable_reasons"]["screen"], why);
    assert_eq!(upsert[0]["unavailable_reasons"]["end"], why);
    assert!(upsert[0]["unavailable_reasons"].get("launch").is_none());
    // tmux answers again: the panes can do what they could.
    fs::remove_file(dir.path().join("bin/fail")).unwrap();
    let n = phone.notification("agents.changed");
    assert_eq!(n["params"]["upsert"][0]["capabilities"], json!(["screen", "history"]), "{n}");
}

#[test]
fn herdr_core_stopping_keeps_tmux_going_in_both() {
    let dir = tempfile::tempdir().unwrap();
    two_panes(dir.path());
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/x", "working")]);
    let tmux = fake_panes(dir.path(), ROWS, TITLES);
    let mut phone = serve_panes(dir.path(), &hc.path, "both", &tmux);
    phone.hello();
    phone.call("agents.subscribe", json!({}));
    hc.close_subscribers();
    let n = phone.notification("agents.changed");
    let upsert = &n["params"]["upsert"];
    assert_eq!(terminals(upsert), ["t1"], "{n}");
    assert_eq!(upsert[0]["capabilities"], json!([]));
    assert_eq!(
        upsert[0]["unavailable_reasons"]["send"],
        "herdr-core stopped: reconnect to see its agents"
    );
    // The link is still up and tmux's panes are still served.
    set_panes(dir.path(), "%1 101 0 9 100\n", "%1 fix the build\n");
    let n = phone.notification("agents.changed");
    assert_eq!(n["params"]["removed"], json!(["tmux-2"]), "{n}");
    let r = phone.call("agents.subscribe", json!({}));
    assert_eq!(terminals(&r["result"]["agents"]), ["t1", "tmux-1"], "{r}");
}

#[test]
fn herdr_core_stopping_still_ends_a_herdr_core_link() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/x", "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    hc.close_subscribers();
    let status = phone.child.wait().unwrap();
    assert_eq!(status.code(), Some(1));
}

#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {''',
        1,
    ),
])

write_all()
PY
```

  Check: six of the new tests fail (`herdr_core_stopping_still_ends_a_herdr_core_link` already
  passes: it guards what must not change). Each failing one waits up to 20 s:

```sh
(cd pocketd && cargo test -p pocketd --test tmux 2>&1 | grep -c '^test .* FAILED$') ; echo "(expected: 6)"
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
STATE = "pocketd/crates/pocketd/src/state.rs"
TMUX = "pocketd/crates/pocketd/src/tmux.rs"

apply(TMUX, [
    # 1. What a pane can do, and the marks on its agent: after `stop_key`.
    (
        "use agents::AgentKind;\n",
        "use agents::{Agent, AgentKind, CAPABILITIES};\n",
        1,
    ),
    (
        """/// How long one tmux command may take""",
        """/// What an agent in a tmux pane can do in this release. `model` is never granted.
pub const GRANTS: &[&str] = &["screen", "history"];

/// Why a tmux pane cannot do `capability`, as the phone shows it.
pub fn why_not(capability: &str) -> &'static str {
    if capability == "model" {
        "Model control isn't available for tmux yet"
    } else {
        "Not available for tmux yet"
    }
}

/// Marks the agent of a tmux pane: its backend, what it can do ([`GRANTS`]) and why not
/// the rest. `launch` belongs to the machine, not to an agent: it gets no reason.
pub fn mark(agent: &mut Agent) {
    agent.backend = Some("tmux".into());
    agent.capabilities = Some(GRANTS.iter().map(|g| g.to_string()).collect());
    agent.unavailable_reasons = CAPABILITIES
        .iter()
        .filter(|c| **c != "launch" && !GRANTS.contains(c))
        .map(|c| (c.to_string(), why_not(c).to_string()))
        .collect();
}

/// How long one tmux command may take""",
        1,
    ),
])

apply(STATE, [
    # 2. The table marks tmux agents, and agents of a source that stopped answering.
    (
        "use agents::{agent_from_terminal, run_id, Agent, Ask};\n",
        "use agents::{agent_from_terminal, run_id, Agent, Ask, CAPABILITIES};\n",
        1,
    ),
    (
        """#[derive(Debug, Default, PartialEq)]
pub struct Changes {""",
        """/// The label on a record kept from a source that did not answer the last time it was
/// asked: the agent stays listed as last seen, and nothing can be done with it, for the
/// label's reason.
pub const STALE: &str = "pocket-stale";

#[derive(Debug, Default, PartialEq)]
pub struct Changes {""",
        1,
    ),
    (
        """            agent.run_id = run_id(&t, agent.kind, &proc);
""",
        """            agent.run_id = run_id(&t, agent.kind, &proc);
            if t.labels.get("pocket-backend").is_some_and(|b| b == "tmux") {
                crate::tmux::mark(&mut agent);
            }
            if let Some(why) = t.labels.get(STALE) {
                agent.capabilities = Some(Vec::new());
                agent.unavailable_reasons = CAPABILITIES
                    .iter()
                    .filter(|c| **c != "launch")
                    .map(|c| (c.to_string(), why.clone()))
                    .collect();
            }
""",
        1,
    ),
])

apply(SERVE, [
    # 3. The session keeps tmux and each source's last records.
    (
        "use crate::state::AgentTable;\n",
        "use crate::state::AgentTable;\nuse crate::tmux::Tmux;\n",
        1,
    ),
    (
        """    down: Vec<&'static str>,
    table: AgentTable,
""",
        """    down: Vec<&'static str>,
    /// tmux, run by argv (`POCKET_TMUX` names another binary in tests).
    tmux: Tmux,
    /// The records herdr-core gave last; kept, marked stale, when it stops answering.
    hc_terms: Vec<Terminal>,
    /// The records tmux gave last; kept, marked stale, when it stops answering.
    tmux_terms: Vec<Terminal>,
    table: AgentTable,
""",
        1,
    ),
    (
        """        down: Vec::new(),
        table: AgentTable::default(),
""",
        """        down: Vec::new(),
        tmux: Tmux::from_env(),
        hc_terms: Vec::new(),
        tmux_terms: Vec::new(),
        table: AgentTable::default(),
""",
        1,
    ),
    # 4. The serve loop asks tmux on its own timer, only while something is watched.
    (
        """    let mut activity_seen = tokio::time::Instant::now();
    loop {
        // While the phone watches the list, a log that moved updates its agent's time.
        if session.agents_subscribed && activity_seen.elapsed() >= activity_poll {
            activity_seen = tokio::time::Instant::now();
            session.refresh().await;
        }
        // Watch the logs on a timer only while some chat is open.
        let chats = !session.subs.is_empty() || session.ask_pending();
        let next = if !chats && !session.agents_subscribed {
            rx.recv().await
        } else {
            let wait = activity_wait(chats, activity_seen.elapsed(), activity_poll);
""",
        """    let mut activity_seen = tokio::time::Instant::now();
    let tmux_poll = tmux_poll();
    let mut tmux_seen = tokio::time::Instant::now();
    loop {
        // While the phone watches the list, a log that moved updates its agent's time.
        if session.agents_subscribed && activity_seen.elapsed() >= activity_poll {
            activity_seen = tokio::time::Instant::now();
            session.refresh().await;
        }
        // tmux says nothing when a pane changes: it is asked again on a timer, only while
        // the list or a chat is watched.
        let tmux = session.tmux_watched();
        if tmux && tmux_seen.elapsed() >= tmux_poll {
            tmux_seen = tokio::time::Instant::now();
            session.refresh_tmux().await;
        }
        // Watch the logs on a timer only while some chat is open.
        let chats = !session.subs.is_empty() || session.ask_pending();
        let next = if !chats && !session.agents_subscribed {
            rx.recv().await
        } else {
            let mut wait = activity_wait(chats, activity_seen.elapsed(), activity_poll);
            if tmux {
                wait = wait.min(tmux_poll.saturating_sub(tmux_seen.elapsed()));
            }
""",
        1,
    ),
    (
        """            Some(Input::HcClosed) => {
                eprintln!("pocketd: herdr-core closed the connection");
                return 1;
            }
""",
        """            Some(Input::HcClosed) => {
                eprintln!("pocketd: herdr-core closed the connection");
                // With tmux too the link goes on; herdr-core's agents stay, stale.
                if !session.backend.tmux() {
                    return 1;
                }
                session.hc_closed().await;
            }
""",
        1,
    ),
    (
        """/// How long the serve loop may wait for input: one chat tick""",
        """/// How often tmux is asked for its panes while they are watched.
const TMUX_POLL: Duration = Duration::from_secs(2);

/// [`TMUX_POLL`], or `POCKET_TMUX_POLL_MS` (tests).
fn tmux_poll() -> Duration {
    std::env::var("POCKET_TMUX_POLL_MS")
        .ok()
        .and_then(|v| v.parse().ok())
        .filter(|ms| *ms > 0)
        .map_or(TMUX_POLL, Duration::from_millis)
}

/// How long the serve loop may wait for input: one chat tick""",
        1,
    ),
    # 5. hello lists tmux's panes, so agents.subscribe has them at once.
    (
        """        self.ready = true;
""",
        """        self.ready = true;
        if self.backend.tmux() {
            self.refresh_tmux().await;
        }
""",
        1,
    ),
    # 6. herdr-core's first list goes through the same merge.
    (
        """        self.hc = Some(hc);
        let asks = self.read_asks(&terminals).await;
        self.table.replace(terminals, &asks);
        let active = self.log_times();
        self.table.set_active(&active);
        forward_events(events, self.input.clone());
""",
        """        self.hc = Some(hc);
        self.hc_terms = hc_only(terminals);
        self.publish().await;
        forward_events(events, self.input.clone());
""",
        1,
    ),
    # 7. refresh: each source on its own, then one merge (`publish`).
    (
        """        let Some(hc) = self.hc.as_ref() else {
            return;
        };
        match hc
            .call::<hc::types::ListResult>("terminal.list", json!({}))
            .await
        {
            Ok(list) => {
                let asks = self.read_asks(&list.terminals).await;
                let mut changes = self.table.replace(list.terminals, &asks);
                let active = self.log_times();
                for a in self.table.set_active(&active) {
                    changes.upsert.retain(|u| u.terminal != a.terminal);
                    changes.upsert.push(a);
                }
                let table = &self.table;
                self.answered.retain(|(t, since), _| {
                    table
                        .terminal(t)
                        .is_some_and(|x| x.status_ms.unwrap_or(x.created_ms) == *since)
                });
                // Arrows pending for a prompt that is gone are forgotten with it.
                self.unsettled
                    .retain(|(t, id)| asks.get(t).is_some_and(|a| a.id == *id));

                if self.agents_subscribed && !changes.is_empty() {
                    self.out.notify(
                        "agents.changed",
                        json!({"upsert": changes.upsert, "removed": changes.removed}),
                    );
                }
            }
            Err(e) => eprintln!("pocketd: terminal.list failed: {e}"),
        }
        self.poll_chats().await;
    }
""",
        """        if let Some(hc) = self.hc.as_ref() {
            match hc
                .call::<hc::types::ListResult>("terminal.list", json!({}))
                .await
            {
                Ok(list) => self.hc_terms = hc_only(list.terminals),
                Err(e) => {
                    eprintln!("pocketd: terminal.list failed: {e}");
                    // herdr-core alone: nothing changes, as before.
                    if !self.backend.tmux() {
                        self.poll_chats().await;
                        return;
                    }
                    stale(
                        &mut self.hc_terms,
                        "herdr-core isn't answering: this is the last state seen",
                    );
                }
            }
        }
        self.publish().await;
    }

    /// Re-read tmux's panes. A tmux that fails keeps its last panes, stale; no server is
    /// no panes.
    async fn refresh_tmux(&mut self) {
        match self.tmux.list(&Proc::system()).await {
            Ok(list) => self.tmux_terms = list,
            Err(e) => {
                eprintln!("pocketd: tmux list-panes failed: {e:?}");
                stale(
                    &mut self.tmux_terms,
                    "tmux isn't answering: this is the last state seen",
                );
            }
        }
        self.publish().await;
    }

    /// herdr-core hung up (`both` only): its agents stay, stale, and tmux's go on.
    async fn hc_closed(&mut self) {
        self.hc = None;
        if !self.down.contains(&"hc") {
            self.down.push("hc");
        }
        stale(
            &mut self.hc_terms,
            "herdr-core stopped: reconnect to see its agents",
        );
        self.publish().await;
    }

    /// tmux is asked on a timer only while its panes are on the phone's screen.
    fn tmux_watched(&self) -> bool {
        self.backend.tmux() && (self.agents_subscribed || !self.subs.is_empty())
    }

    /// Both sources' last records as one list: herdr-core's first, then each tmux pane
    /// whose agent herdr-core does not already show (the same foreground process). Tells
    /// the phone what differs and looks at the open chats.
    async fn publish(&mut self) {
        let hc_pids: HashSet<i32> = self
            .hc_terms
            .iter()
            .filter_map(|t| Some(t.foreground.as_ref()?.pid))
            .collect();
        let mut terminals = self.hc_terms.clone();
        terminals.extend(
            self.tmux_terms
                .iter()
                .filter(|t| !t.foreground.as_ref().is_some_and(|f| hc_pids.contains(&f.pid)))
                .cloned(),
        );
        let asks = self.read_asks(&terminals).await;
        let mut changes = self.table.replace(terminals, &asks);
        let active = self.log_times();
        for a in self.table.set_active(&active) {
            changes.upsert.retain(|u| u.terminal != a.terminal);
            changes.upsert.push(a);
        }
        let table = &self.table;
        self.answered.retain(|(t, since), _| {
            table
                .terminal(t)
                .is_some_and(|x| x.status_ms.unwrap_or(x.created_ms) == *since)
        });
        // Arrows pending for a prompt that is gone are forgotten with it.
        self.unsettled
            .retain(|(t, id)| asks.get(t).is_some_and(|a| a.id == *id));

        if self.agents_subscribed && !changes.is_empty() {
            self.out.notify(
                "agents.changed",
                json!({"upsert": changes.upsert, "removed": changes.removed}),
            );
        }
        self.poll_chats().await;
    }
""",
        1,
    ),
    # 8. read_asks: any backend; a stale record is never read.
    (
        """    async fn read_asks(&mut self, terminals: &[Terminal]) -> HashMap<String, Ask> {
        if self.hc.is_none() {
            return HashMap::new();
        }
        let mut cache = HashMap::new();
        let mut asks = HashMap::new();
        for t in terminals {
""",
        """    async fn read_asks(&mut self, terminals: &[Terminal]) -> HashMap<String, Ask> {
        let mut cache = HashMap::new();
        let mut asks = HashMap::new();
        for t in terminals {
            if t.labels.contains_key(crate::state::STALE) {
                continue;
            }
""",
        1,
    ),
    # 9. The two helpers, next to `connected`.
    (
        """fn connected(hc: &Option<Hc>) -> Result<&Hc, RpcError> {""",
        """/// herdr-core's records without any whose address looks like a tmux pane's: `tmux-`
/// addresses are tmux's, so a herdr-core terminal named so could be typed into as a pane.
fn hc_only(terminals: Vec<Terminal>) -> Vec<Terminal> {
    terminals
        .into_iter()
        .filter(|t| {
            let pane = t.address.starts_with("tmux-");
            if pane {
                eprintln!("pocketd: herdr-core terminal {} left out", t.address);
            }
            !pane
        })
        .collect()
}

/// Marks a source's last records stale, for `why`.
fn stale(terminals: &mut [Terminal], why: &str) {
    for t in terminals {
        t.labels
            .insert(crate::state::STALE.to_string(), why.to_string());
    }
}

fn connected(hc: &Option<Hc>) -> Result<&Hc, RpcError> {""",
        1,
    ),
])

write_all()
PY
```

  Check: it builds with no warning and the tmux tests pass:

```sh
(cd pocketd && cargo build -p pocketd 2>&1 | grep -E '^(warning|error)' ; true)
(cd pocketd && cargo test -p pocketd --test tmux)
```

  The first command must print nothing.

- [ ] 3. **Format, lint, and prove herdr-core did not move.** Run `(cd pocketd && cargo fmt)`,
  then `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then the whole suite
  `(cd pocketd && cargo test)`. Every existing test must pass unchanged. If one fails, compare
  the files with the edits of step 2; never change an existing test and never add
  `#[allow(...)]`.

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
grep -q 'pub const GRANTS: &\[&str\] = &\["screen", "history"\];' pocketd/crates/pocketd/src/tmux.rs
grep -q 'pub const STALE: &str = "pocket-stale";' pocketd/crates/pocketd/src/state.rs
grep -q 'async fn publish(&mut self)' pocketd/crates/pocketd/src/serve.rs
grep -q 'async fn refresh_tmux(&mut self)' pocketd/crates/pocketd/src/serve.rs
grep -q 'fn tmux_watched(&self) -> bool' pocketd/crates/pocketd/src/serve.rs
! grep -q 'if self.hc.is_none() {' pocketd/crates/pocketd/src/serve.rs
for t in tmux_panes_are_listed_with_what_they_can_do both_lists_herdr_core_first_and_each_agent_once tmux_is_asked_only_while_its_panes_are_watched a_failing_tmux_keeps_its_panes_dimmed_with_the_reason herdr_core_stopping_keeps_tmux_going_in_both; do grep -q "fn $t" pocketd/crates/pocketd/tests/tmux.rs; done
echo "plan 11 ok"
```
