# 02. `Proc::foreground` and `Proc::cmdline`: who is in front of a pane

**Scope:** `pocketd/crates/agents/src/proc.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §B ("The agent in a pane is its terminal's
foreground process"). Names come from `00-contracts.md` ("Proc" row):
`pub fn foreground(&self, pid: i32) -> Option<i32>`, `pub fn cmdline(&self, pid: i32) -> Vec<String>`.

**Prerequisites:** none. Proof the starting point is as expected (must print `ok`):

```sh
grep -q 'pub fn net(&self, name: &str) -> Option<String>' pocketd/crates/agents/src/proc.rs && ! grep -q 'pub fn foreground' pocketd/crates/agents/src/proc.rs && ! grep -q 'cfg(test)' pocketd/crates/agents/src/proc.rs && echo ok
```

## What the kernel gives (measured on this machine, 2026-12-15)

A real `/proc/<pid>/stat` of a zsh:

```
1303018 (zsh) S 2194 1303018 1303018 0 -1 4194304 239 724 0 0 0 0 0 0 20 0 1 0 7754194 ...
```

Fields after the name: state, ppid, pgrp, session, tty_nr, **tpgid** (field 8 of the line,
index 5 after the last `)`). `-1` means no terminal. A tmux pane's shell has `tpgid` equal to
the pid of the job in front of it (measured with `sleep` in a pane).

`/proc/<pid>/cmdline` is the arguments, each followed by a NUL byte: `claude\0--resume\0x y\0`.

## Rules

1. `foreground(pid)`: read `<root>/<pid>/stat`, take the text after the LAST `)` (the name may
   hold spaces and `)`), split on whitespace, item 5 (0-based) is `tpgid`. Parsed as `i32`;
   `Some(tpgid)` only when it is > 0. A missing file, a short line or a non-number → `None`.
2. `cmdline(pid)`: read `<root>/<pid>/cmdline` as bytes, split on NUL, each item to a `String`
   with lossy UTF-8 (`String::from_utf8_lossy`). If the LAST item is empty, drop it (only that
   one). A missing file → empty `Vec`.

| Input | Expected |
|---|---|
| stat of pid 100 `zsh`, tpgid `4242` | `Some(4242)` |
| stat of pid 101 named `my ) shell 7`, tpgid `77` | `Some(77)` |
| tpgid `-1` / `0` | `None` / `None` |
| no stat file / stat cut off after `pgrp` | `None` / `None` |
| cmdline `claude\0--resume\0x y\0` | `["claude", "--resume", "x y"]` |
| cmdline `node\0/usr/bin/codex` (no last NUL) | `["node", "/usr/bin/codex"]` |
| cmdline empty | `[]` |
| cmdline `a\0\0b\0` | `["a", "", "b"]` |
| cmdline `caf\xe9\0` (not UTF-8) | `["caf\u{fffd}"]` |

## Steps

- [ ] 1. **Add the failing tests.** `proc.rs` has no tests module yet. Append this at the very
  end of `pocketd/crates/agents/src/proc.rs` (after the final `}` of `impl Proc`), exactly:

```rust

#[cfg(test)]
mod tests {
    use super::*;

    /// `/proc/<pid>/stat` in `root` for a process named `name` whose `tpgid` is `tpgid`.
    /// The other fields are copied from a real zsh's line.
    fn stat(root: &Path, pid: i32, name: &str, tpgid: i32) {
        let dir = root.join(pid.to_string());
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(
            dir.join("stat"),
            format!("{pid} ({name}) S 2194 {pid} {pid} 34816 {tpgid} 4194304 239 724 0 0 0 0 0 0 20 0 1 0 7754194 7954432 997\n"),
        )
        .unwrap();
    }

    #[test]
    fn the_foreground_is_the_terminals_process_group() {
        let dir = tempfile::tempdir().unwrap();
        stat(dir.path(), 100, "zsh", 4242);
        // A name with spaces and a `)` is still read after its last `)`.
        stat(dir.path(), 101, "my ) shell 7", 77);
        stat(dir.path(), 102, "sshd", -1);
        stat(dir.path(), 103, "init", 0);
        let proc = Proc::at(dir.path());
        assert_eq!(proc.foreground(100), Some(4242));
        assert_eq!(proc.foreground(101), Some(77));
        assert_eq!(proc.foreground(102), None);
        assert_eq!(proc.foreground(103), None);
        assert_eq!(proc.foreground(999), None);
    }

    #[test]
    fn a_cut_off_stat_has_no_foreground() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::create_dir_all(dir.path().join("5")).unwrap();
        std::fs::write(dir.path().join("5/stat"), "5 (zsh) S 1 5 5").unwrap();
        assert_eq!(Proc::at(dir.path()).foreground(5), None);
    }

    #[test]
    fn the_command_line_is_split_on_nul() {
        let dir = tempfile::tempdir().unwrap();
        let cases: [(i32, &[u8], &[&str]); 5] = [
            (
                1,
                b"claude\0--resume\0x y\0",
                &["claude", "--resume", "x y"],
            ),
            // A process that rewrote its arguments may leave out the last NUL.
            (2, b"node\0/usr/bin/codex", &["node", "/usr/bin/codex"]),
            (3, b"", &[]),
            (4, b"a\0\0b\0", &["a", "", "b"]),
            (5, b"caf\xe9\0", &["caf\u{fffd}"]),
        ];
        for (pid, bytes, _) in &cases {
            let p = dir.path().join(pid.to_string());
            std::fs::create_dir_all(&p).unwrap();
            std::fs::write(p.join("cmdline"), bytes).unwrap();
        }
        let proc = Proc::at(dir.path());
        for (pid, _, want) in cases {
            assert_eq!(proc.cmdline(pid), want, "pid {pid}");
        }
        assert!(proc.cmdline(999).is_empty());
    }
}
```

  (`tempfile` is already a dev-dependency of the `agents` crate; `Path` is already imported at
  the top of the file.)

  Check: the tests do not compile yet (`no method named foreground`):

```sh
(cd pocketd && cargo test -p agents proc::) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **Add the two methods.** In `pocketd/crates/agents/src/proc.rs`, inside `impl Proc`,
  right after the method that ends the impl today:

```rust
    pub fn net(&self, name: &str) -> Option<String> {
        std::fs::read_to_string(self.root.join("net").join(name)).ok()
    }
```

  add (before the `}` that closes `impl Proc`):

```rust
    /// The process group in front of `pid`'s terminal: field 8 (`tpgid`) of
    /// `/proc/<pid>/stat`. For a tmux pane's shell this is the job it runs now, the agent.
    /// `None` without a terminal (`-1`), or when the file cannot be read.
    pub fn foreground(&self, pid: i32) -> Option<i32> {
        let stat = std::fs::read_to_string(self.root.join(pid.to_string()).join("stat")).ok()?;
        // The name (field 2) is in parentheses and may hold spaces: count after the last `)`.
        let rest = &stat[stat.rfind(')')? + 1..];
        let tpgid: i32 = rest.split_whitespace().nth(5)?.parse().ok()?;
        (tpgid > 0).then_some(tpgid)
    }

    /// The arguments `pid` was started with, from `/proc/<pid>/cmdline` (NUL-separated,
    /// with a NUL after the last). Empty when the file cannot be read.
    pub fn cmdline(&self, pid: i32) -> Vec<String> {
        let Ok(bytes) = std::fs::read(self.root.join(pid.to_string()).join("cmdline")) else {
            return Vec::new();
        };
        let mut out: Vec<String> = bytes
            .split(|b| *b == 0)
            .map(|a| String::from_utf8_lossy(a).into_owned())
            .collect();
        if out.last().is_some_and(String::is_empty) {
            out.pop();
        }
        out
    }
```

  Check: the three new tests pass:

```sh
(cd pocketd && cargo test -p agents proc::)
```

  Expected: `3 passed` in `agents` (the other test binaries print `0 passed`).

- [ ] 3. **Format and lint.** Run `(cd pocketd && cargo fmt)` then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`. If clippy complains about code
  this plan added, fix the code; never add `#[allow(...)]`. Then run the whole `agents` suite:
  `(cd pocketd && cargo test -p agents)`.

## Final check

```sh
set -e
(cd pocketd && cargo test -p agents)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
test "$(cd pocketd && cargo test -p agents proc:: 2>&1 | grep -c '^test proc::tests::.* ok$')" -eq 3
grep -q 'pub fn foreground(&self, pid: i32) -> Option<i32>' pocketd/crates/agents/src/proc.rs
grep -q 'pub fn cmdline(&self, pid: i32) -> Vec<String>' pocketd/crates/agents/src/proc.rs
! grep -n 'allow(' pocketd/crates/agents/src/proc.rs
echo "plan 02 ok"
```
