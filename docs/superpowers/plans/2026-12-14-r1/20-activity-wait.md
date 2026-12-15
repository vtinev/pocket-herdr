# 20 — The activity refresh comes on time

Release plan, "Connection, navigation and approvals", the activity refresh sentence.

**Scope:** `pocketd/crates/pocketd/src/serve.rs` only (the loop in `pub async fn run`, one new
function next to `fn activity_poll`, and a `#[cfg(test)] mod tests` at the end of the file).
Do not touch anything else. Do not commit.

**Prerequisites:** none.

## The bug (read from the code)

In `run` (serve.rs, around line 140), the loop refreshes when
`activity_seen.elapsed() >= activity_poll`, and otherwise waits for input with:

```rust
            let wait = if chats { CHAT_POLL } else { activity_poll };
            match tokio::time::timeout(wait, rx.recv()).await {
```

With no chat open the wait is always a full `activity_poll` (60 s), counted from the moment the
wait starts, not from `activity_seen`. Any message (a phone request, an hc event, a live read)
ends the wait early, and the next wait is again a full 60 s. So when the last message comes at
59 s after the last refresh, the next refresh comes at about 119 s: up to twice as late as
intended. With a chat open the wait is `CHAT_POLL` (250 ms) and the check at the top of the loop
runs often enough; that case is not changed.

## Rules

1. New pure function, no clock inside:

```rust
fn activity_wait(chats: bool, since_refresh: Duration, poll: Duration) -> Duration
```

2. `chats` true: return `CHAT_POLL`, whatever the other two values.
3. `chats` false: return `poll - since_refresh`, and `Duration::ZERO` when `since_refresh >= poll`
   (use `poll.saturating_sub(since_refresh)`; plain `-` panics when `since_refresh > poll`).
4. The loop uses `activity_wait(chats, activity_seen.elapsed(), activity_poll)` as its wait.
   Nothing else in the loop changes. A zero wait is fine: the timeout fires, the loop continues,
   and the check at the top refreshes and resets `activity_seen`.

| chats | since_refresh | poll | result |
|---|---|---|---|
| false | 0 s | 60 s | 60 s |
| false | 59 s | 60 s | 1 s |
| false | 60 s | 60 s | 0 s |
| false | 90 s | 60 s | 0 s (catches plain subtraction) |
| true | 0, 59 or 90 s | 60 s | `CHAT_POLL` (250 ms) |

## Steps

- [x] 1. Tests first. At the very end of `pocketd/crates/pocketd/src/serve.rs` add (style: the
  `#[cfg(test)] mod tests` at the end of `pocketd/crates/pocketd/src/screen.rs`). If `serve.rs`
  already ends with a `#[cfg(test)] mod tests`, put the two tests inside it instead:

```rust

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_loop_waits_only_for_what_is_left_of_the_activity_poll() {
        let poll = Duration::from_secs(60);
        let s = Duration::from_secs;
        assert_eq!(activity_wait(false, s(0), poll), s(60));
        assert_eq!(activity_wait(false, s(59), poll), s(1));
        assert_eq!(activity_wait(false, s(60), poll), s(0));
        assert_eq!(activity_wait(false, s(90), poll), s(0));
    }

    #[test]
    fn an_open_chat_waits_one_chat_tick() {
        let poll = Duration::from_secs(60);
        for since in [0, 59, 90] {
            assert_eq!(
                activity_wait(true, Duration::from_secs(since), poll),
                CHAT_POLL
            );
        }
    }
}
```

  Check: must fail to compile now (`activity_wait` not found):

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd serve::tests)
```

- [x] 2. Add the function right after `fn activity_poll() -> Duration { ... }` (before the comment
  `/// Still in the box this many ticks after Enter`):

```rust
/// How long the serve loop may wait for input: one chat tick while a chat is open (or a
/// prompt is still being looked for), else what is left of `poll` since the last refresh.
fn activity_wait(chats: bool, since_refresh: Duration, poll: Duration) -> Duration {
    if chats {
        CHAT_POLL
    } else {
        poll.saturating_sub(since_refresh)
    }
}
```

  Check: `(cd pocketd && cargo test -p pocketd --bin pocketd serve::tests)` passes. `cargo build`
  may warn that `activity_wait` is unused until step 3; that is expected, do not silence it.

- [x] 3. In `pub async fn run`, replace the line

```rust
            let wait = if chats { CHAT_POLL } else { activity_poll };
```

  with

```rust
            let wait = activity_wait(chats, activity_seen.elapsed(), activity_poll);
```

  Change nothing else in the loop.

  Check:

```sh
(cd pocketd && cargo test -p pocketd --bin pocketd serve::tests)
(cd pocketd && cargo test -p pocketd --test activity --test serve)
```

- [x] 4. Format and lint:

```sh
(cd pocketd && cargo fmt && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
```

  If clippy says `activity_wait` is never used, step 3 was not done. Never add `#[allow(...)]`.

## Final check

```sh
set -e
(cd pocketd && cargo test -p pocketd --bin pocketd serve::tests)
(cd pocketd && cargo test -p pocketd --test activity --test serve)
(cd pocketd && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
grep -q 'fn activity_wait(chats: bool, since_refresh: Duration, poll: Duration) -> Duration' pocketd/crates/pocketd/src/serve.rs
grep -q 'let wait = activity_wait(chats, activity_seen.elapsed(), activity_poll);' pocketd/crates/pocketd/src/serve.rs
grep -q 'poll.saturating_sub(since_refresh)' pocketd/crates/pocketd/src/serve.rs
if grep -q 'let wait = if chats { CHAT_POLL } else { activity_poll };' pocketd/crates/pocketd/src/serve.rs; then echo "old wait still there"; exit 1; fi
echo "20 OK"
```
