# 22 — A folder-trust path that wraps is read whole

Found while writing plan 14. Both trust parsers take only the first line after
`Accessing workspace:`, so a path longer than the terminal is wide reaches the phone cut, and
the person would trust a folder whose full name they never saw.

**Scope:** `pocketd/crates/agents/src/ask/mod.rs`, `pocketd/crates/agents/src/ask/claude.rs`,
`pocketd/crates/agents/src/ask/agy.rs`, and the fixture folders named in step 0 (written by the
owner, never by the model). Do not touch anything else. Do not commit.

**Prerequisites:** step 0 is done: both fixture files exist.

```sh
test -f fixtures/claude/trust-long-path/screens/01-blocked.txt && test -f fixtures/agy/prompts/trust-long-path/screens/01-first-option.txt
```

If that fails, stop: report "step 0 not done" and change nothing.

## The code today

In `pocketd/crates/agents/src/ask/claude.rs` (`fn parse_trust`) and in
`pocketd/crates/agents/src/ask/agy.rs` (the trust function around line 156) the same lines read
the folder:

```rust
    let folder = lines[head + 1..first]
        .iter()
        .map(|l| l.trim())
        .find(|l| !l.is_empty())?
        .to_string();
```

The captured screens (`fixtures/claude/bash-permission/screens/08-trust-lowercase-footer.txt`,
`fixtures/agy/prompts/trust-folder/screens/01-first-option.txt`) show the layout: the header, a
blank line, the path, a blank line, then the explanation. A wrapped path continues on the next
rows before that blank line.

## Rules

1. The folder is the first paragraph after the `Accessing workspace:` row: skip blank rows, then
   take every row up to the next blank row (or up to the first choice row), trim each, and join
   them with nothing between them.
2. A path that fits on one row reads exactly as today (all existing trust tests keep passing).
3. One helper in `ask/mod.rs`, used by both parsers. Child modules can use a private `fn` of
   `mod.rs`, so it needs no `pub`.

## Steps

- [x] 0. **Owner, not the model.** Capture both screens from the real agents (the repo's rule:
  agent fixtures are captured, never written by hand).
  1. `mkdir -p` a scratch folder whose full path is at least 230 characters, for example
     `/tmp/pocket-trust/` followed by four folders of 50 letters each. Note the exact path.
  2. In a labelled scratch terminal 200 columns wide, start `claude` in that folder and copy the
     screen with the trust prompt (hc `terminal.read`, as the other fixtures were taken) to
     `fixtures/claude/trust-long-path/screens/01-blocked.txt`. Answer "No, exit".
  3. Do the same with `agy` into `fixtures/agy/prompts/trust-long-path/screens/01-first-option.txt`.
  4. Add a short section to `fixtures/agy/prompts/NOTES.md` and a `fixtures/claude/trust-long-path/NOTES.md`
     with the exact path, the terminal width and the agent versions. Remove the scratch terminal and folder.
  5. If either agent shortens the path (an ellipsis `…` or `...` in the middle) instead of wrapping
     it, stop here: this plan does not apply, and the shortened path needs a decision.

- [x] 1. Tests first. In the `#[cfg(test)] mod tests` of `pocketd/crates/agents/src/ask/mod.rs`,
  after the test `the_trust_screen_with_a_lower_case_footer_is_still_trust`, add (replace
  `<THE PATH>` in both tests with the exact path from the NOTES files):

```rust
    #[test]
    fn a_long_trust_path_is_read_whole() {
        let p = parse_prompt(
            AgentKind::Claude,
            &screen("claude/trust-long-path/screens/01-blocked.txt"),
        )
        .expect("trust prompt");
        assert_eq!(p.ask.subject, "<THE PATH>");
        assert_eq!(p.ask.risk, Risk::High);
    }

    #[test]
    fn agy_long_trust_path_is_read_whole() {
        let p = agy_prompt("trust-long-path/screens/01-first-option");
        assert_eq!(p.ask.subject, "<THE PATH>");
        assert_eq!(p.ask.risk, Risk::High);
    }

    #[test]
    fn a_paragraph_joins_its_rows_and_stops_at_a_blank_row() {
        let lines = ["head:", "", "  /a/b", "  /c", "", "next"];
        assert_eq!(
            paragraph_after(&lines, 0, lines.len()).as_deref(),
            Some("/a/b/c")
        );
        let one = ["head:", "", " /work/demo", "", "text"];
        assert_eq!(
            paragraph_after(&one, 0, one.len()).as_deref(),
            Some("/work/demo")
        );
        let none = ["head:", "", ""];
        assert_eq!(paragraph_after(&none, 0, none.len()), None);
    }
```

  Check: the tests fail (the first two show a cut path; the third does not compile yet):

```sh
(cd pocketd && cargo test -p agents ask::tests::a_long_trust_path_is_read_whole) ; echo "expected: fails"
```

- [x] 2. Add the helper to `pocketd/crates/agents/src/ask/mod.rs`, directly above the line
  `#[cfg(test)]` that opens its test module:

```rust
/// The first paragraph after row `head` and before row `end`: its rows trimmed and joined with
/// nothing between them, because a path too long for the terminal wraps onto the next rows.
fn paragraph_after(lines: &[&str], head: usize, end: usize) -> Option<String> {
    let rest = &lines[head + 1..end];
    let start = rest.iter().position(|l| !l.trim().is_empty())?;
    Some(
        rest[start..]
            .iter()
            .take_while(|l| !l.trim().is_empty())
            .map(|l| l.trim())
            .collect(),
    )
}
```

  Check: `(cd pocketd && cargo test -p agents ask::tests::a_paragraph_joins_its_rows_and_stops_at_a_blank_row)` passes.

- [x] 3. In BOTH `pocketd/crates/agents/src/ask/claude.rs` and `pocketd/crates/agents/src/ask/agy.rs`
  replace the five lines quoted under "The code today" with:

```rust
    let folder = super::paragraph_after(lines, head, first)?;
```

  Check:

```sh
(cd pocketd && cargo test -p agents ask::)
```

  Every test passes, the old trust tests included. If an old trust test fails, the helper was
  changed: compare it with step 2 again; never change an old test.

- [x] 4. Format and lint:

```sh
(cd pocketd && cargo fmt && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
```

  Never add `#[allow(...)]`.

## Final check

```sh
set -e
test -f fixtures/claude/trust-long-path/screens/01-blocked.txt
test -f fixtures/agy/prompts/trust-long-path/screens/01-first-option.txt
(cd pocketd && cargo test -p agents ask::)
(cd pocketd && cargo test -p pocketd --test ask)
(cd pocketd && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
grep -q 'fn paragraph_after(lines: &\[&str\], head: usize, end: usize) -> Option<String>' pocketd/crates/agents/src/ask/mod.rs
test "$(grep -c 'super::paragraph_after(lines, head, first)' pocketd/crates/agents/src/ask/claude.rs pocketd/crates/agents/src/ask/agy.rs | awk -F: '{s+=$2} END {print s}')" = 2
if grep -q '<THE PATH>' pocketd/crates/agents/src/ask/mod.rs; then echo "path placeholder left"; exit 1; fi
echo "22 OK"
```
