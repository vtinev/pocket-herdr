# 03. Wire: `backend`, `capabilities`, `unavailable_reasons` on an agent

**Scope:** `pocketd/crates/agents/src/wire.rs`, `pocketd/crates/agents/src/agent.rs`,
`pocketd/crates/agents/tests/wire_fixtures.rs`, `pocketd/crates/pocketd/tests/serve.rs`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §A, first checkbox (Rust side). Names come from
`00-contracts.md` ("Wire" table): fields `backend`, `capabilities`, `unavailable_reasons`, and
`pub const CAPABILITIES: [&str; 9]`.

**Prerequisites:** none. Proof the starting point is as expected (must print `ok`):

```sh
grep -q 'pub run_id: Option<String>,' pocketd/crates/agents/src/wire.rs && ! grep -q 'CAPABILITIES' pocketd/crates/agents/src/wire.rs && test "$(grep -c '        run_id: None,' pocketd/crates/agents/src/agent.rs)" -eq 2 && echo ok
```

## Rules

1. Three new fields on `struct Agent`, after `run_id`, each left out of the JSON when empty:
   `backend: Option<String>` (left out when `None`), `capabilities: Option<Vec<String>>` (left
   out when `None`; an empty list `[]` is KEPT, it means "nothing granted"),
   `unavailable_reasons: BTreeMap<String, String>` (left out when empty). All three have
   `#[serde(default)]`, so old JSON without them still reads.
2. A herdr-core agent sets none of them: its JSON is byte-for-byte what it was (no new keys).
3. `pub const CAPABILITIES: [&str; 9]` lists, in this order: `screen`, `history`, `keys`,
   `send`, `answer`, `launch`, `interrupt`, `end`, `model`.
4. The only two `Agent { .. }` literals in the code are in `agent.rs` (`agent_from_terminal`
   and `fn shell`); both get `backend: None, capabilities: None, unavailable_reasons: Default::default()`.

## Steps

- [ ] 1. **Add the failing tests.**

  a. In `pocketd/crates/agents/tests/wire_fixtures.rs` change the first line
  `use agents::{Agent, Ask, ChatEvent, Cursor};` to:

```rust
use agents::{Agent, Ask, ChatEvent, Cursor, CAPABILITIES};
```

  and append at the end of the file:

```rust

fn agent_fixture() -> Value {
    let path = format!(
        "{}/../../../fixtures/wire/agent.json",
        env!("CARGO_MANIFEST_DIR")
    );
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

#[test]
fn a_herdr_core_agent_carries_no_backend_fields() {
    let agent: Agent = serde_json::from_value(agent_fixture()).unwrap();
    assert_eq!(agent.backend, None);
    assert_eq!(agent.capabilities, None);
    assert!(agent.unavailable_reasons.is_empty());
    let out = serde_json::to_value(&agent).unwrap();
    for key in ["backend", "capabilities", "unavailable_reasons"] {
        assert!(out.get(key).is_none(), "{key} must be left out: {out}");
    }
    assert_eq!(out, agent_fixture());
}

#[test]
fn a_tmux_agent_roundtrips_with_its_capabilities_and_reasons() {
    let mut json = agent_fixture();
    json["terminal"] = Value::from("tmux-3");
    json["backend"] = Value::from("tmux");
    json["capabilities"] = serde_json::json!(["screen", "history"]);
    json["unavailable_reasons"] = serde_json::json!({
        "model": "Model control isn't available for tmux yet",
        "send": "Not available for tmux yet",
    });
    let agent: Agent = serde_json::from_value(json.clone()).unwrap();
    assert_eq!(agent.backend.as_deref(), Some("tmux"));
    assert_eq!(
        agent.capabilities,
        Some(vec!["screen".to_string(), "history".to_string()])
    );
    assert_eq!(
        agent.unavailable_reasons["model"],
        "Model control isn't available for tmux yet"
    );
    assert_eq!(serde_json::to_value(&agent).unwrap(), json);
    // An empty list grants nothing and is kept, unlike an absent one.
    json["capabilities"] = serde_json::json!([]);
    let none: Agent = serde_json::from_value(json.clone()).unwrap();
    assert_eq!(none.capabilities, Some(vec![]));
    assert_eq!(serde_json::to_value(&none).unwrap(), json);
}

#[test]
fn the_capability_names_are_the_nine_of_the_contract() {
    assert_eq!(
        CAPABILITIES,
        [
            "screen",
            "history",
            "keys",
            "send",
            "answer",
            "launch",
            "interrupt",
            "end",
            "model"
        ]
    );
}
```

  b. Append at the end of `pocketd/crates/pocketd/tests/serve.rs` (this one guards rule 2 end
  to end; it already passes today and must still pass at the end):

```rust

#[test]
fn a_herdr_core_agent_has_no_backend_fields_on_the_wire() {
    let dir = tempfile::tempdir().unwrap();
    let hc = FakeHc::start(dir.path(), vec![claude_terminal("t1", "/w/a", "working")]);
    let mut phone = Phone::start(dir.path(), &hc.path);
    phone.hello();
    let snap = phone.call("agents.subscribe", json!({}));
    let agent = &snap["result"]["agents"][0];
    assert_eq!(agent["terminal"], "t1", "{snap}");
    for key in ["backend", "capabilities", "unavailable_reasons"] {
        assert!(agent.get(key).is_none(), "{key} must be left out: {agent}");
    }
}
```

  Check: the wire tests do not compile yet (`no field backend`, `no CAPABILITIES`):

```sh
(cd pocketd && cargo test -p agents --test wire_fixtures) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **Add the fields.** In `pocketd/crates/agents/src/wire.rs`:

  a. Replace the line `use serde::{Deserialize, Serialize};` with:

```rust
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// What the phone may do with an agent, by name. An agent without `capabilities` (every
/// herdr-core agent) may do all of them; a name the app does not know grants nothing.
pub const CAPABILITIES: [&str; 9] = [
    "screen",
    "history",
    "keys",
    "send",
    "answer",
    "launch",
    "interrupt",
    "end",
    "model",
];
```

  b. In `pub struct Agent`, find the end of the struct:

```rust
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub run_id: Option<String>,
}
```

  and replace those three lines with:

```rust
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub run_id: Option<String>,
    /// Where the terminal lives: `"tmux"`; absent for herdr-core.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub backend: Option<String>,
    /// The names of [`CAPABILITIES`] this agent grants; absent means all of them.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub capabilities: Option<Vec<String>>,
    /// Why a capability is not granted, by name, for the phone to show.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub unavailable_reasons: BTreeMap<String, String>,
}
```

- [ ] 3. **Fill the two literals.** In `pocketd/crates/agents/src/agent.rs` the line
  `        run_id: None,` occurs exactly twice (in `agent_from_terminal` and in `fn shell`). Right
  after EACH of them add these three lines (same indentation):

```rust
        backend: None,
        capabilities: None,
        unavailable_reasons: Default::default(),
```

  Check: the new tests pass and nothing else moved:

```sh
(cd pocketd && cargo test -p agents)
(cd pocketd && cargo test -p pocketd --test serve)
```

- [ ] 4. **Format and lint.** Run `(cd pocketd && cargo fmt)` then
  `(cd pocketd && cargo clippy --all-targets -- -D warnings)`. If clippy complains about code
  this plan added, fix the code; never add `#[allow(...)]`. If the compiler names another
  `Agent { .. }` literal missing the fields, give it the same three lines (there should be none).

## Final check

```sh
set -e
(cd pocketd && cargo test -p agents)
(cd pocketd && cargo test -p pocketd --test serve)
(cd pocketd && cargo fmt --check)
(cd pocketd && cargo clippy --all-targets -- -D warnings)
grep -q 'pub const CAPABILITIES: \[&str; 9\]' pocketd/crates/agents/src/wire.rs
grep -q 'pub unavailable_reasons: BTreeMap<String, String>,' pocketd/crates/agents/src/wire.rs
grep -q '#\[serde(default, skip_serializing_if = "BTreeMap::is_empty")\]' pocketd/crates/agents/src/wire.rs
test "$(grep -c 'capabilities: None,' pocketd/crates/agents/src/agent.rs)" -eq 2
grep -q 'fn a_tmux_agent_roundtrips_with_its_capabilities_and_reasons' pocketd/crates/agents/tests/wire_fixtures.rs
grep -q 'fn a_herdr_core_agent_has_no_backend_fields_on_the_wire' pocketd/crates/pocketd/tests/serve.rs
git diff --quiet -- fixtures/wire/agent.json
echo "plan 03 ok"
```
