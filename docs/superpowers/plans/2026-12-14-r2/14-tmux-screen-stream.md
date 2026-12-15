# 14. `screen.subscribe` on a tmux pane: polled full redraws while viewed

**Scope:** `pocketd/crates/pocketd/src/tmux.rs`, `pocketd/crates/pocketd/src/screen.rs`,
`pocketd/crates/pocketd/src/serve.rs`, `pocketd/crates/pocketd/tests/tmux.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §B ("screen ... subscriptions from those
snapshots. Poll only while watched, stop on cancellation and disconnect ... Never attach, resize
or change focus"). herdr-core panes stream as before (attach); a tmux pane cannot be attached
without changing the desk's tmux, so pocketd captures it on a timer while it is viewed and
sends a full redraw whenever it changed. The notifications are the ones the phone already
handles: `screen.data` (seq, base64), `screen.hash` (the seq it covers and the hash
`screen.read` gives), `screen.resize`, `screen.reset` (`slow`), `screen.closed`.

**Prerequisites:** plan 13 is done (must print `ok`):

```sh
grep -q 'async fn blocked(&mut self' pocketd/crates/pocketd/src/serve.rs && grep -q 'pub async fn read(&self, id: &PaneId' pocketd/crates/pocketd/src/tmux.rs && ! grep -q 'SHAPE_FORMAT' pocketd/crates/pocketd/src/tmux.rs && echo ok
```

## Rules

1. `SHAPE_FORMAT = "#{pid} #{start_time} #{pane_id} #{pane_pid} #{pane_width} #{pane_height} #{cursor_x} #{cursor_y}"`.
   `parse_shape(text, pane)`: the first four fields go through `parse_identity` (so a gone pane
   is `NoPane`); then exactly four numbers, width and height above 0, else
   `Failed("unreadable pane shape: <line>")`. `Tmux::shape(id)` asks
   `display-message -p -t %<n> SHAPE_FORMAT` and answers `NoPane` when the server or pane pid
   differs from the record's (as `check`).
2. `screen.subscribe` on a `tmux-` address: the pane's `PaneId` (not listed →
   `NO_SUCH_TERMINAL`), its shape now (errors through `tmux_error`), then
   `Stream::tmux(sub, tmux, pane, out, (cols, rows))`; the answer is `{sub, cols, rows}` as for
   herdr-core. `screen.unsubscribe` drops it, which aborts its task (as for herdr-core).
3. The stream's loop, every `POCKET_TMUX_SCREEN_MS` (default 250 ms, slept between rounds):
   FIRST `capture(pane, 0, true)` (with colours), THEN `shape(id)` (so text of a pane replaced
   meanwhile is never sent). `NoPane` → `screen.closed` `{"reason": "gone"}` and the task ends;
   any other error → `screen.closed` `"lost"`. A size different from the last one sent →
   `screen.resize` and a full redraw follows.
4. A redraw is sent only when it differs from the last one sent: `redraw(text, shape)` =
   `ESC[0m ESC[H ESC[2J`, then at most `rows` lines joined by `\r\n`, each followed by `ESC[0m`,
   then the cursor `ESC[<y+1>;<x+1>H`. It goes out in chunks of at most 64 KiB, each its own
   `screen.data` with the next seq, through the in-flight budget; then `screen.hash` with the
   last seq and `screen_hash` of `capture(pane, 0, false)`, which is what `screen.read` hashes.
   Over budget → `screen.reset` `slow`, wait until drained, then a full redraw.
5. Viewing never attaches, resizes, selects or types: the only tmux commands it runs are
   `capture-pane` and `display-message`.

## Test table

| Test | Expected |
|---|---|
| `parse_shape("9 100 %3 55 80 24 3 5\n", 3)` | `Ok((9-100, 55, 80×24 at 3,5))` |
| `parse_shape("9 100      \n", 3)`, `("9 100 %4 55 80 24 3 5\n", 3)` | `Err(NoPane)` |
| `parse_shape("9 100 %3 55 80 0 3 5\n", 3)` | `Err(Failed("unreadable pane shape: 9 100 %3 55 80 0 3 5"))` |
| `redraw("a\n\x1b[31mb\nnot shown\n", 10×2 at 1,1)` | `"\x1b[0m\x1b[H\x1b[2Ja\x1b[0m\r\n\x1b[31mb\x1b[0m\x1b[2;2H"` |
| real: subscribe a 100×30 pane | `cols 100, rows 30`; a redraw with `first-line`, then `screen.hash` of that seq equal to `screen.read`'s hash |
| real: the desk types `second-line` | a redraw with both lines |
| real: the desk resizes the window to 120×40 | `screen.resize` `{cols: 120, rows: 40}` |
| real: unsubscribe, then another pane changes twice | no capture of `%0` between the two changes |
| real: the viewed pane is killed | `screen.closed` `{"reason": "gone"}` |
| real: every tmux call pocketd made | only `list-panes`, `capture-pane`, `display-message` |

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
SCREEN = "pocketd/crates/pocketd/src/screen.rs"
TESTS = "pocketd/crates/pocketd/tests/tmux.rs"

apply(TMUX, [
    (
        """    /// A fake `/proc` entry for `pid`: its `stat` (process group `tpgid` in front of its""",
        r'''    #[test]
    fn the_shape_line_names_the_pane_then_its_size_and_cursor() {
        let server = Server { pid: 9, start: 100 };
        let shape = Shape {
            cols: 80,
            rows: 24,
            x: 3,
            y: 5,
        };
        assert_eq!(
            parse_shape("9 100 %3 55 80 24 3 5\n", 3),
            Ok((server, 55, shape))
        );
        // A pane that is gone: every pane field is empty.
        assert_eq!(parse_shape("9 100      \n", 3), Err(TmuxError::NoPane));
        assert_eq!(parse_shape("9 100 %4 55 80 24 3 5\n", 3), Err(TmuxError::NoPane));
        assert_eq!(
            parse_shape("9 100 %3 55 80 0 3 5\n", 3),
            Err(TmuxError::Failed(
                "unreadable pane shape: 9 100 %3 55 80 0 3 5".into()
            ))
        );
        assert_eq!(
            parse_shape("9 100 %3 55 80 24\n", 3),
            Err(TmuxError::Failed("unreadable pane shape: 9 100 %3 55 80 24".into()))
        );
    }

    /// A fake `/proc` entry for `pid`: its `stat` (process group `tpgid` in front of its''',
        1,
    ),
])

apply(SCREEN, [
    (
        """    #[test]
    fn data_is_batched_in_order() {""",
        """    #[test]
    fn a_redraw_clears_draws_each_line_and_puts_the_cursor_back() {
        let shape = crate::tmux::Shape {
            cols: 10,
            rows: 2,
            x: 1,
            y: 1,
        };
        assert_eq!(
            redraw("a\\n\\x1b[31mb\\nnot shown\\n", shape),
            "\\x1b[0m\\x1b[H\\x1b[2Ja\\x1b[0m\\r\\n\\x1b[31mb\\x1b[0m\\x1b[2;2H"
        );
        assert_eq!(redraw("", shape), "\\x1b[0m\\x1b[H\\x1b[2J\\x1b[2;2H");
    }

    #[test]
    fn data_is_batched_in_order() {""",
        1,
    ),
])

apply(TESTS, [
    (
        """#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {""",
        r'''fn unbase64(s: &str) -> Vec<u8> {
    let val = |c: u8| match c {
        b'A'..=b'Z' => c - b'A',
        b'a'..=b'z' => c - b'a' + 26,
        b'0'..=b'9' => c - b'0' + 52,
        b'+' => 62,
        _ => 63,
    };
    let mut out = Vec::new();
    for chunk in s.trim_end_matches('=').as_bytes().chunks(4) {
        let mut n = 0u32;
        for (i, c) in chunk.iter().enumerate() {
            n |= u32::from(val(*c)) << (18 - 6 * i);
        }
        out.extend_from_slice(&n.to_be_bytes()[1..=chunk.len() - 1]);
    }
    out
}

/// The next `screen.data` of `sub` that shows `text`: its seq and its bytes as text.
fn screen_with(phone: &mut Phone, sub: &Value, text: &str) -> (Value, String) {
    loop {
        let n = phone.notification("screen.data");
        if n["params"]["sub"] != *sub {
            continue;
        }
        let shown = String::from_utf8_lossy(&unbase64(n["params"]["b64"].as_str().unwrap()))
            .into_owned();
        if shown.contains(text) {
            return (n["params"]["seq"].clone(), shown);
        }
    }
}

#[test]
fn real_a_viewed_pane_streams_full_redraws_and_stops_with_its_viewer() {
    let dir = tempfile::tempdir().unwrap();
    let Some(private) = PrivateTmux::start(dir.path()) else {
        return;
    };
    let cwd = folder(dir.path(), "w");
    for (session, word) in [("a", "first-line"), ("b", "other-pane")] {
        let script = format!("echo {word}; exec cat");
        private.run(&["new-session", "-d", "-s", session, "-x", "100", "-y", "30", "-c", &cwd, "--", "sh", "-c", &script]);
    }
    private.wait_text("%0", "first-line");
    private.wait_text("%1", "other-pane");
    let mut phone = serve_real(dir.path(), &private, "tmux", "600000");
    phone.hello();
    let r = phone.call("screen.subscribe", json!({"terminal": "tmux-0"}));
    assert_eq!((r["result"]["cols"].clone(), r["result"]["rows"].clone()), (json!(100), json!(30)), "{r}");
    let sub = r["result"]["sub"].clone();

    // A full redraw, then the hash `screen.read` gives for that screen.
    let (seq, shown) = screen_with(&mut phone, &sub, "first-line");
    assert!(shown.starts_with("\x1b[0m\x1b[H\x1b[2J"), "{shown:?}");
    let h = phone.notification("screen.hash");
    assert_eq!((&h["params"]["sub"], &h["params"]["seq"]), (&sub, &seq), "{h}");
    let read = phone.call("screen.read", json!({"terminal": "tmux-0"}));
    assert_eq!(h["params"]["hash"], read["result"]["screen_hash"]);

    // The desk types: the next redraw has both lines.
    private.run(&["send-keys", "-t", "%0", "-l", "second-line"]);
    let (_, shown) = screen_with(&mut phone, &sub, "second-line");
    assert!(shown.contains("first-line"), "{shown:?}");

    // The desk resizes its window: the phone is told, then gets a redraw.
    private.run(&["resize-window", "-t", "=a:", "-x", "120", "-y", "40"]);
    let n = phone.notification("screen.resize");
    assert_eq!(n["params"], json!({"sub": sub, "cols": 120, "rows": 40}));

    // Closed: pane %0 is not captured any more. Proven by watching the other pane change
    // twice; between the two, not one more capture of %0.
    phone.call("screen.unsubscribe", json!({"sub": sub}));
    let r = phone.call("screen.subscribe", json!({"terminal": "tmux-1"}));
    let other = r["result"]["sub"].clone();
    screen_with(&mut phone, &other, "other-pane");
    let captures = || {
        private
            .calls()
            .iter()
            .filter(|c| c.starts_with("capture-pane") && c.contains("-t %0"))
            .count()
    };
    private.run(&["send-keys", "-t", "%1", "-l", "one"]);
    screen_with(&mut phone, &other, "one");
    let before = captures();
    private.run(&["send-keys", "-t", "%1", "-l", "two"]);
    screen_with(&mut phone, &other, "onetwo");
    assert_eq!(captures(), before);

    // A pane that goes away closes its stream.
    private.run(&["kill-pane", "-t", "%1"]);
    let n = phone.notification("screen.closed");
    assert_eq!(n["params"], json!({"sub": other, "reason": "gone"}));

    // Viewing only reads: nothing attached, resized or selected.
    for c in private.calls() {
        let ok = ["list-panes ", "capture-pane ", "display-message "]
            .iter()
            .any(|p| c.starts_with(p));
        assert!(ok, "{c}");
    }
}

#[test]
fn a_tmux_pane_cannot_be_stopped_or_ended_yet() {''',
        1,
    ),
])

write_all()
PY
```

  Check: it does not compile yet (`parse_shape`, `Shape`, `redraw` are missing):

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd 2>&1 | grep -c '^error') ; echo "(expected: a number above 0)"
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
SCREEN = "pocketd/crates/pocketd/src/screen.rs"
SERVE = "pocketd/crates/pocketd/src/serve.rs"

apply(TMUX, [
    # 1. The shape query, after IDENTITY_FORMAT.
    (
        """pub const IDENTITY_FORMAT: &str = "#{pid} #{start_time} #{pane_id} #{pane_pid}";
""",
        """pub const IDENTITY_FORMAT: &str = "#{pid} #{start_time} #{pane_id} #{pane_pid}";
/// The identity, then what a viewer needs besides the text: the pane's size and cursor.
pub const SHAPE_FORMAT: &str =
    "#{pid} #{start_time} #{pane_id} #{pane_pid} #{pane_width} #{pane_height} #{cursor_x} #{cursor_y}";

/// A pane's size and where its cursor is (0-based).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Shape {
    pub cols: u16,
    pub rows: u16,
    pub x: u16,
    pub y: u16,
}
""",
        1,
    ),
    # 2. Parsing it, after `parse_identity`.
    (
        """/// Who a listed pane is: its number, and the server and process its record names (the""",
        """/// One line of `display-message -p SHAPE_FORMAT` asked of pane `pane`: the identity
/// first (`NoPane` as in [`parse_identity`]), then four numbers, the size above 0.
fn parse_shape(text: &str, pane: u32) -> Result<(Server, i32, Shape), TmuxError> {
    let line = text.lines().next().unwrap_or("");
    let f: Vec<&str> = line.splitn(5, ' ').collect();
    let (server, pane_pid) = parse_identity(&f[..f.len().min(4)].join(" "), pane)?;
    let n: Vec<u16> = f
        .get(4)
        .map(|rest| rest.split(' ').filter_map(|x| x.parse().ok()).collect())
        .unwrap_or_default();
    match n[..] {
        [cols, rows, x, y] if cols > 0 && rows > 0 => Ok((server, pane_pid, Shape { cols, rows, x, y })),
        _ => {
            let shown: String = line.chars().take(STDERR_LINE).collect();
            Err(TmuxError::Failed(format!("unreadable pane shape: {shown}")))
        }
    }
}

/// Who a listed pane is: its number, and the server and process its record names (the""",
        1,
    ),
    # 3. Tmux::shape, after `read`.
    (
        """        let text = self.capture(id.pane, lines, escapes).await?;
        self.check(id).await?;
        Ok(text)
    }
""",
        """        let text = self.capture(id.pane, lines, escapes).await?;
        self.check(id).await?;
        Ok(text)
    }

    /// The size and cursor of the pane `id` names; `NoPane` when it is not that pane now.
    pub async fn shape(&self, id: &PaneId) -> Result<Shape, TmuxError> {
        let target = format!("%{}", id.pane);
        let text = self
            .run(&["display-message", "-p", "-t", &target, SHAPE_FORMAT])
            .await?;
        let (server, pane_pid, shape) = parse_shape(&text, id.pane)?;
        if server.label() == id.server && pane_pid.to_string() == id.pane_pid {
            Ok(shape)
        } else {
            Err(TmuxError::NoPane)
        }
    }
""",
        1,
    ),
])

apply(SCREEN, [
    # 4. Imports.
    (
        "use crate::serve::screen_hash;\n",
        "use crate::serve::screen_hash;\nuse crate::tmux::{PaneId, Shape, Tmux, TmuxError};\n",
        1,
    ),
    # 5. A tmux stream: the constructor, next to `start`.
    (
        """    pub fn finished(&self) -> bool {""",
        """    /// A viewed tmux pane: captured on a timer, a full redraw sent whenever it changed.
    /// tmux is only read: nothing is attached, resized or selected.
    pub fn tmux(sub: String, tmux: Tmux, pane: PaneId, out: Out, size: (u16, u16)) -> Stream {
        Stream {
            task: tokio::spawn(run_tmux(tmux, pane, sub, out, size)),
        }
    }

    pub fn finished(&self) -> bool {""",
        1,
    ),
    # 6. Its loop and the redraw, before `fn closed`.
    (
        """fn closed(out: &Out, sub: &str, reason: &str) {""",
        """/// How often a viewed tmux pane is captured: 250 ms, or `POCKET_TMUX_SCREEN_MS` (tests).
fn tmux_screen_poll() -> Duration {
    std::env::var("POCKET_TMUX_SCREEN_MS")
        .ok()
        .and_then(|v| v.parse().ok())
        .filter(|ms| *ms > 0)
        .map_or(Duration::from_millis(250), Duration::from_millis)
}

async fn run_tmux(tmux: Tmux, pane: PaneId, sub: String, out: Out, mut size: (u16, u16)) {
    let poll = tmux_screen_poll();
    let flight = Arc::new(Flight::default());
    let mut seq = 0u64;
    let mut shown: Option<String> = None;
    loop {
        // The screen, then who the pane is: text of a pane replaced meanwhile is never sent.
        let read = match tmux.capture(pane.pane, 0, true).await {
            Ok(text) => tmux.shape(&pane).await.map(|shape| (text, shape)),
            Err(e) => Err(e),
        };
        let (text, shape) = match read {
            Ok(r) => r,
            Err(TmuxError::NoPane) => return closed(&out, &sub, "gone"),
            Err(e) => {
                eprintln!("pocketd: viewing pane %{}: {e:?}", pane.pane);
                return closed(&out, &sub, "lost");
            }
        };
        if (shape.cols, shape.rows) != size {
            size = (shape.cols, shape.rows);
            out.notify(
                "screen.resize",
                json!({"sub": sub, "cols": size.0, "rows": size.1}),
            );
            shown = None;
        }
        let frame = redraw(&text, shape);
        if shown.as_deref() != Some(frame.as_str()) {
            let mut sent = true;
            for chunk in frame.as_bytes().chunks(MAX_CHUNK) {
                seq += 1;
                let params = json!({"sub": sub, "seq": seq, "b64": base64(chunk)});
                if !out.notify_within(&flight, IN_FLIGHT_BUDGET, "screen.data", params) {
                    sent = false;
                    break;
                }
            }
            if !sent {
                // The phone cannot keep up: once what was queued is written, a full redraw.
                out.notify("screen.reset", json!({"sub": sub, "reason": "slow"}));
                flight.drained().await;
                shown = None;
                continue;
            }
            // The hash `screen.read` gives for this screen (read without escapes).
            if let Ok(plain) = tmux.capture(pane.pane, 0, false).await {
                out.notify(
                    "screen.hash",
                    json!({"sub": sub, "seq": seq, "hash": screen_hash(&plain)}),
                );
            }
            shown = Some(frame);
        }
        tokio::time::sleep(poll).await;
    }
}

/// A full redraw of a pane for the phone's terminal: attributes off, home, clear, each line
/// in its colours (attributes off after each), then the cursor where the pane has it.
fn redraw(text: &str, shape: Shape) -> String {
    let mut out = String::from("\\x1b[0m\\x1b[H\\x1b[2J");
    for (i, line) in text.lines().take(usize::from(shape.rows)).enumerate() {
        if i > 0 {
            out.push_str("\\r\\n");
        }
        out.push_str(line);
        out.push_str("\\x1b[0m");
    }
    out.push_str(&format!("\\x1b[{};{}H", shape.y + 1, shape.x + 1));
    out
}

fn closed(out: &Out, sub: &str, reason: &str) {""",
        1,
    ),
])

apply(SERVE, [
    # 7. screen.subscribe on a pane: its size now, then the stream.
    (
        """        let terminal = param_str(params, "terminal")?;
        self.screens.retain(|_, s| !s.finished());
        let view = hc::view::View::open(&self.socket, terminal)
""",
        """        let terminal = param_str(params, "terminal")?;
        self.screens.retain(|_, s| !s.finished());
        if terminal.starts_with("tmux-") {
            let pane = self.pane_id(terminal)?;
            let shape = self.tmux.shape(&pane).await.map_err(tmux_error)?;
            let size = (shape.cols, shape.rows);
            let sub = format!("s{}", self.next_sub);
            self.next_sub += 1;
            let stream = crate::screen::Stream::tmux(
                sub.clone(),
                self.tmux.clone(),
                pane,
                self.out.clone(),
                size,
            );
            self.screens.insert(sub.clone(), stream);
            return Ok(json!({"sub": sub, "cols": size.0, "rows": size.1}));
        }
        let view = hc::view::View::open(&self.socket, terminal)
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
(cd pocketd && cargo test -p pocketd --bin pocketd)
(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux)
```

  The first command must print nothing. Never change a test, never add a sleep.

- [ ] 3. **Format, lint, whole suite.** Run `(cd pocketd && cargo fmt)`, then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then `(cd pocketd && cargo test)`.
  Every existing test (`tests/screen_stream.rs` included) must pass unchanged.

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
out="$(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --test tmux 2>&1)"
echo "$out" | tail -3
echo "$out" | grep -q '^test result: ok'
echo "$out" | grep -q '^test real_a_viewed_pane_streams_full_redraws_and_stops_with_its_viewer ... ok$'
(cd pocketd && cargo test -p pocketd --bin pocketd -- a_redraw_clears the_shape_line 2>&1 | grep -q 'test result: ok. 2 passed')
grep -q 'pub fn tmux(sub: String, tmux: Tmux, pane: PaneId, out: Out, size: (u16, u16)) -> Stream' pocketd/crates/pocketd/src/screen.rs
grep -q 'pub async fn shape(&self, id: &PaneId) -> Result<Shape, TmuxError>' pocketd/crates/pocketd/src/tmux.rs
echo "plan 14 ok"
```
