# 07b. `term_type`: every byte typed by `serve.rs` through one method

**Scope:** `pocketd/crates/pocketd/src/serve.rs`.
Do not touch anything else. Do not commit.

Executes the second part of the "Session facade" row of `00-contracts.md`:
`term_type(&self, t: &str, bytes: &[u8]) -> Result<(), (RpcError, bool)>` on `Session` (`bool`:
the bytes may have landed). A `tmux-` address goes to tmux (plan 19 fills it in; until then
`UNSUPPORTED`), anything else to herdr-core exactly as before. Read `docs/answering.md` once
before this plan: this is the path every answer, key and line takes.

**Prerequisites:** plan 07a is done (must print `ok`):

```sh
grep -q 'async fn term_read(&self, t: &str, lines: u64) -> Result<String, RpcError>' pocketd/crates/pocketd/src/serve.rs && test "$(grep -c 'hc::type_bytes(&self.socket, ' pocketd/crates/pocketd/src/serve.rs)" -eq 14 && echo ok
```

`serve.rs` is about 2,800 lines: never read it whole. Every change is made by the script in
step 2, which checks each piece of old text first and writes nothing unless all match.

## Rules

1. `term_type(t, bytes)`: when `t` starts with `tmux-`, `Err((unsupported("send"), false))`
   (nothing typed). Else `hc::type_bytes_or_untyped(&self.socket, t, bytes)` with its error
   mapped by `hc_error`, keeping the "may have landed" flag. (`hc::type_bytes` is that same
   function with the flag dropped, so every call site behaves exactly as before.)
2. All 14 `hc::type_bytes(&self.socket, ` and all 3 `hc::type_bytes_or_untyped(&self.socket, `
   calls in `serve.rs` become `self.term_type(`. Their callers only use `is_err`/`is_ok`,
   `let _ =`, `.map_err(|_| ..)`, `Err((_, maybe_typed))` or `paste_error`, so they stay as
   they are.
3. `paste_error` now takes `(RpcError, bool)`: unsure when the bytes may have landed, else the
   error as it is (it was `hc_error(&e)`; `term_type` already applied that).
4. herdr-core behaviour is byte-identical: every existing test passes unchanged.
5. No new test: the tmux branch cannot be reached from the phone yet (every typing path first
   runs `guard`, which asks herdr-core's `terminal.list` and finds no `tmux-` terminal); plan 19
   tests tmux typing against a real tmux. Step 1 records the suites that cover typing as green
   before the change.

## Steps

- [ ] 1. **Baseline.** Run the suites that type into terminals; they must pass now:

```sh
(cd pocketd && cargo test -p pocketd --test send_confirm --test ask --test models --test commands --test serve)
```

- [ ] 2. **Apply the changes.** Run this from the repo root exactly as written. If it stops
  with "expected N match(es), found M; nothing written", the file is not in the state this
  plan expects: stop and report; do not edit around it.

```sh
python3 -I - <<'PY'
import pathlib, sys

SERVE = pathlib.Path("pocketd/crates/pocketd/src/serve.rs")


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
    # 1. every typing call goes through the facade.
    ("hc::type_bytes(&self.socket, ", "self.term_type(", 14),
    ("hc::type_bytes_or_untyped(&self.socket, ", "self.term_type(", 3),
    # 2. the facade, right after term_read.
    (
        """            .map_err(|e| hc_error(&e))?;
        Ok(read.text)
    }
""",
        """            .map_err(|e| hc_error(&e))?;
        Ok(read.text)
    }

    /// Types `bytes` into `t`. A failure says whether they may have landed (`true` once
    /// written): only bytes that surely did not may be typed again another way. A `tmux-`
    /// address is a tmux pane; anything else is typed into herdr-core as before.
    async fn term_type(&self, t: &str, bytes: &[u8]) -> Result<(), (RpcError, bool)> {
        if t.starts_with("tmux-") {
            return Err((unsupported("send"), false));
        }
        hc::type_bytes_or_untyped(&self.socket, t, bytes)
            .await
            .map_err(|(e, landed)| (hc_error(&e), landed))
    }
""",
        1,
    ),
    # 3. a failed paste arrives as an RpcError already.
    (
        """fn paste_error((e, maybe_typed): (HcError, bool)) -> RpcError {
    if maybe_typed {
        unsure(UNSURE_SENT)
    } else {
        hc_error(&e)
    }
}
""",
        """fn paste_error((e, maybe_typed): (RpcError, bool)) -> RpcError {
    if maybe_typed {
        unsure(UNSURE_SENT)
    } else {
        e
    }
}
""",
        1,
    ),
])

for path, text in DONE.items():
    path.write_text(text)
    print(f"{path}: written")
PY
```

  Check: it builds with no warning (the command prints nothing):

```sh
(cd pocketd && cargo build -p pocketd 2>&1 | grep -E '^(warning|error)' ; true)
```

- [ ] 3. **Format, lint, and prove herdr-core did not move.** Run `(cd pocketd && cargo fmt)`,
  then `(cd pocketd && cargo clippy --all-targets -- -D warnings)`, then the whole suite
  `(cd pocketd && cargo test)`. Every existing test must pass unchanged. If one fails, compare
  `serve.rs` with the edits of step 2; never change a test and never add `#[allow(...)]`.

## Final check

```sh
set -e
(cd pocketd && cargo test)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
grep -q 'async fn term_type(&self, t: &str, bytes: &\[u8\]) -> Result<(), (RpcError, bool)>' pocketd/crates/pocketd/src/serve.rs
grep -q 'fn paste_error((e, maybe_typed): (RpcError, bool)) -> RpcError' pocketd/crates/pocketd/src/serve.rs
test "$(grep -c 'hc::type_bytes' pocketd/crates/pocketd/src/serve.rs)" -eq 1
test "$(grep -c 'self.term_type(' pocketd/crates/pocketd/src/serve.rs)" -eq 17
echo "plan 07b ok"
```
