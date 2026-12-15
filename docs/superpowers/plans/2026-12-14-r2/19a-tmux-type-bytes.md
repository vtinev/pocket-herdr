# 19a. Typing into a tmux pane: the byte-exact transport

**Scope:** `pocketd/crates/pocketd/src/tmux.rs`.
Do not touch anything else. Do not commit.

Executes the transport half of release plan `../2026-12-14-backends.md` §C ("Add literal input
and fixed key mapping in R/backend/tmux.rs ... Test control bytes, bracketed paste, leading dash,
quotes, semicolons"). Plan 19b routes `serve`'s typing through it. `00-contracts.md` row
"Operations": `type_bytes` (`send-keys -t %n -H`, 1024 bytes per call); its error also says
whether bytes may have landed, as `term_type` needs.

**Prerequisites:** plan 14 is done (must print `ok`):

```sh
grep -q 'pub async fn shape(&self, id: &PaneId)' pocketd/crates/pocketd/src/tmux.rs && ! grep -q 'pub async fn type_bytes' pocketd/crates/pocketd/src/tmux.rs && python3 -c 'import tty' && echo ok
```

## Measured (tmux 3.5a, 2026-12-15)

| Fact | Consequence |
|---|---|
| `send-keys -t %0 -H <hex>...` in four calls of 1024 bytes each delivered every byte value 0x00–0xff, four times over, byte for byte into a raw-mode reader | typing is `send-keys -H`, one hex argument per byte; nothing is a key name, nothing is `-l` |
| `send-keys -t %9 ...` for a missing pane: exit 1, `can't find pane: %9` | `NoPane` (plan 04 classifies it) |

## Rules

1. `TYPE_CHUNK = 1024`. `type_bytes(pane, bytes)`: for each chunk of at most 1024 bytes, one
   `send-keys -t %<pane> -H` with one two-digit lower-case hex argument per byte. No bytes →
   no call, `Ok(())`.
2. A failing call stops at once: `Err((error, landed))`, where `landed` is `true` when any
   earlier call succeeded or this one timed out (`Timeout`: tmux may have taken them), else
   `false` (surely nothing typed).
3. `key_bytes(key)`: `hc::key_bytes`'s names (`up` `down` `left` `right` `enter` `esc` `tab`
   `space`) as herdr-core presses them; `shift+left` → `ESC [ 1 ; 2 D` (Codex's parked
   question); exactly one non-control character (a digit hotkey, `é`) → its UTF-8 bytes;
   anything else → `None`.
4. The real test runs only with `POCKET_TEST_TMUX=1`, on the private server of plan 10's
   harness. Its pane runs a Python recorder that sets its terminal raw (`tty.setraw`) and then
   creates its output file: the test waits for that file (raw mode on) before typing, and waits
   for the bytes by polling the file, never by sleeping.

## Test table

| Call | Expected |
|---|---|
| `type_bytes(3, b"\x1b-n;")` | one call `send-keys -t %3 -H 1b 2d 6e 3b` |
| `type_bytes(3, b"")` | no call |
| `type_bytes(3, 2500 bytes)` | three calls of 1024, 1024, 452 hex arguments |
| first call fails `can't find pane: %3` | `Err((NoPane, false))` |
| second call fails `lost server` | `Err((Failed("lost server"), true))` |
| tmux hangs (200 ms timeout) | `Err((Timeout, true))` |
| `key_bytes`: `down`, `enter`, `shift+left`, `1`, `é`, `""`, `12`, `"\x03"` | `ESC[B`, `\r`, `ESC[1;2D`, `1`, `c3 a9`, None, None, None |
| real: paste-bracketed `-n 'q' "d";$(x) é漢\n2`, Ctrl-U, DEL, Ctrl-C, Enter, then 0x00–0xff ×4 | the recorder's file holds exactly those bytes |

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
        """    /// A fake `/proc` entry for `pid`: its `stat` (process group `tpgid` in front of its""",
        r'''    #[test]
    fn named_keys_are_the_bytes_herdr_core_would_press() {
        let cases: [(&str, Option<&[u8]>); 12] = [
            ("down", Some(b"\x1b[B")),
            ("up", Some(b"\x1b[A")),
            ("enter", Some(b"\r")),
            ("space", Some(b" ")),
            ("esc", Some(b"\x1b")),
            ("tab", Some(b"\t")),
            ("shift+left", Some(b"\x1b[1;2D")),
            ("1", Some(b"1")),
            ("é", Some("é".as_bytes())),
            ("", None),
            ("12", None),
            ("\x03", None),
        ];
        for (key, want) in cases {
            assert_eq!(key_bytes(key).as_deref(), want, "{key:?}");
        }
    }

    /// A fake tmux that logs each call's arguments (one line each) to `dir/calls` and runs
    /// `then` after logging; `$n` is the number of this call, from 1.
    fn typist(dir: &std::path::Path, then: &str) -> Tmux {
        let log = dir.join("calls");
        tmux(
            dir,
            &format!(
                "printf '%s ' \"$@\" >> '{l}'; echo >> '{l}'\nn=$(wc -l < '{l}')\n{then}",
                l = log.display()
            ),
        )
    }

    #[tokio::test]
    async fn bytes_are_typed_as_hex_in_chunks_of_1024() {
        let dir = tempfile::tempdir().unwrap();
        let t = typist(dir.path(), "exit 0");
        assert_eq!(t.type_bytes(3, b"\x1b-n;").await, Ok(()));
        assert_eq!(calls(dir.path()), ["send-keys -t %3 -H 1b 2d 6e 3b "]);
        // Nothing to type: tmux is not asked.
        assert_eq!(t.type_bytes(3, b"").await, Ok(()));
        assert_eq!(calls(dir.path()).len(), 1);

        let bytes: Vec<u8> = (0..2500u32).map(|i| (i % 256) as u8).collect();
        assert_eq!(t.type_bytes(3, &bytes).await, Ok(()));
        let all = calls(dir.path());
        let sizes: Vec<usize> = all[1..]
            .iter()
            .map(|c| c.split_whitespace().count() - 4)
            .collect();
        assert_eq!(sizes, [1024, 1024, 452]);
        assert!(all[1].starts_with("send-keys -t %3 -H 00 01 02 "), "{}", all[1]);
    }

    #[tokio::test]
    async fn a_failure_says_whether_bytes_may_have_landed() {
        let dir = tempfile::tempdir().unwrap();
        let bytes = vec![b'x'; 1500];
        // The first call fails: nothing was typed.
        let t = typist(dir.path(), "echo \"can't find pane: %3\" >&2; exit 1");
        assert_eq!(t.type_bytes(3, &bytes).await, Err((TmuxError::NoPane, false)));
        // The second call fails: the first 1024 bytes went in.
        let dir = tempfile::tempdir().unwrap();
        let t = typist(dir.path(), "[ \"$n\" -lt 2 ] || { echo 'lost server' >&2; exit 1; }");
        assert_eq!(
            t.type_bytes(3, &bytes).await,
            Err((TmuxError::Failed("lost server".into()), true))
        );
        // No answer in time: the bytes may have gone in.
        let dir = tempfile::tempdir().unwrap();
        let t = Tmux::from_vars(Some(fake(dir.path(), "exec sleep 600")), Some("200".into()));
        assert_eq!(t.type_bytes(3, b"x").await, Err((TmuxError::Timeout, true)));
    }

    /// A program for a pane that puts its terminal in raw mode, then writes every byte it
    /// reads to the file named by its argument (created once raw mode is on).
    const RECORDER: &str = "import os, sys, tty\ntty.setraw(0)\nout = open(sys.argv[1], 'wb', buffering=0)\nwhile True:\n    b = os.read(0, 4096)\n    if not b:\n        break\n    out.write(b)\n";

    #[tokio::test]
    async fn real_typed_bytes_arrive_exactly() {
        let Some(private) = Private::start() else {
            return;
        };
        let cwd = private.folder("w");
        let file = private.dir.path().join("typed");
        let file_arg = file.to_string_lossy().into_owned();
        private.run(&["new-session", "-d", "-s", "a", "-c", &cwd, "--", "python3", "-c", RECORDER, &file_arg]);
        until(|| file.exists());
        // Bracketed paste around a leading dash, quotes, a semicolon, `$( )` and UTF-8,
        // then Ctrl-U, DEL, Ctrl-C and Enter; then every byte value four times over.
        let mut want: Vec<u8> = b"\x1b[200~-n 'q' \"d\";$(x) \xc3\xa9\xe6\xbc\xa2\n2\x1b[201~\x15\x7f\x03\r".to_vec();
        want.extend((0..1024u32).map(|i| (i % 256) as u8));
        private.tmux.type_bytes(0, &want).await.unwrap();
        until(|| std::fs::read(&file).is_ok_and(|got| got.len() >= want.len()));
        assert_eq!(std::fs::read(&file).unwrap(), want);
    }

    /// A fake `/proc` entry for `pid`: its `stat` (process group `tpgid` in front of its''',
        1,
    ),
])

write_all()
PY
```

  Check: it does not compile yet (`key_bytes`, `type_bytes` are missing):

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd tmux:: 2>&1 | grep -c '^error') ; echo "(expected: a number above 0)"
```

- [ ] 2. **Add `TYPE_CHUNK`, `key_bytes` and `type_bytes`.** Run this from the repo root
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
    # 1. The chunk size, after MAX_OUTPUT.
    (
        """pub const MAX_OUTPUT: usize = 4 * 1024 * 1024;
""",
        """pub const MAX_OUTPUT: usize = 4 * 1024 * 1024;
/// The most bytes typed by one `send-keys` call.
const TYPE_CHUNK: usize = 1024;
""",
        1,
    ),
    # 2. Named keys as bytes, after `stop_key`.
    (
        """/// How long one tmux command may take""",
        """/// The bytes a named key types, as herdr-core presses it: its names (`down`, `enter`,
/// `space` ...), `shift+left` (Codex opens a parked question with it), or one printable
/// character (a digit hotkey) as itself. Anything else is no key.
pub fn key_bytes(key: &str) -> Option<Vec<u8>> {
    if let Some(bytes) = hc::key_bytes(key) {
        return Some(bytes.to_vec());
    }
    if key == "shift+left" {
        return Some(b"\\x1b[1;2D".to_vec());
    }
    let mut chars = key.chars();
    match (chars.next(), chars.next()) {
        (Some(c), None) if !c.is_control() => Some(c.to_string().into_bytes()),
        _ => None,
    }
}

/// How long one tmux command may take""",
        1,
    ),
    # 3. type_bytes, after `shape`.
    (
        """        let (server, pane_pid, shape) = parse_shape(&text, id.pane)?;
        if server.label() == id.server && pane_pid.to_string() == id.pane_pid {
            Ok(shape)
        } else {
            Err(TmuxError::NoPane)
        }
    }
""",
        """        let (server, pane_pid, shape) = parse_shape(&text, id.pane)?;
        if server.label() == id.server && pane_pid.to_string() == id.pane_pid {
            Ok(shape)
        } else {
            Err(TmuxError::NoPane)
        }
    }

    /// Types `bytes` into pane `pane` exactly as they are: `send-keys -H` with one hex
    /// argument per byte, at most [`TYPE_CHUNK`] bytes per call, so no key name and nothing
    /// else is interpreted. A failure says whether some bytes may have landed: any call
    /// after the first, or one that timed out.
    pub async fn type_bytes(&self, pane: u32, bytes: &[u8]) -> Result<(), (TmuxError, bool)> {
        let target = format!("%{pane}");
        for (n, chunk) in bytes.chunks(TYPE_CHUNK).enumerate() {
            let hex: Vec<String> = chunk.iter().map(|b| format!("{b:02x}")).collect();
            let mut args = vec!["send-keys", "-t", target.as_str(), "-H"];
            args.extend(hex.iter().map(String::as_str));
            if let Err(e) = self.run(&args).await {
                let landed = n > 0 || e == TmuxError::Timeout;
                return Err((e, landed));
            }
        }
        Ok(())
    }
""",
        1,
    ),
])

write_all()
PY
```

  Check:

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd tmux::)
(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --bin pocketd tmux::)
```

  Both must end with `test result: ok`. Never change a test, never add a sleep.

- [ ] 3. **Format, lint, whole suite.** Run `(cd pocketd && cargo fmt)`, then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then `(cd pocketd && cargo test)`.
  Leave the `#![allow(dead_code)]` line at the top of `tmux.rs` as it is (`type_bytes` is used
  from plan 19b on).

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
out="$(cd pocketd && POCKET_TEST_TMUX=1 cargo test -p pocketd --bin pocketd tmux:: 2>&1)"
echo "$out" | tail -3
echo "$out" | grep -q '^test result: ok'
for t in real_typed_bytes_arrive_exactly bytes_are_typed_as_hex_in_chunks_of_1024 a_failure_says_whether_bytes_may_have_landed named_keys_are_the_bytes_herdr_core_would_press; do echo "$out" | grep -q "^test tmux::tests::$t ... ok$"; done
grep -q 'pub async fn type_bytes(&self, pane: u32, bytes: &\[u8\]) -> Result<(), (TmuxError, bool)>' pocketd/crates/pocketd/src/tmux.rs
grep -q 'pub fn key_bytes(key: &str) -> Option<Vec<u8>>' pocketd/crates/pocketd/src/tmux.rs
echo "plan 19a ok"
```
