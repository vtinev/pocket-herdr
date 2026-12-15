# 02 — `run_id` on the wire

Release plan §2 "Wire". Adds the field on both sides; nothing sets it yet (plan 03 does).

**Scope:** `pocketd/crates/agents/src/wire.rs`, `pocketd/crates/agents/src/agent.rs` (only the two
`Agent { ... }` literals), `pocketd/crates/agents/tests/wire_fixtures.rs`,
`app/lib/data/wire/agent.dart`, `app/test/wire_fixtures_test.dart`.
Do not touch anything else (not `fixtures/wire/agent.json`). Do not commit.

**Prerequisites:** none.

## Rules

1. Rust `Agent` has `run_id: Option<String>`, the last field, after `has_chat`, with
   `#[serde(default, skip_serializing_if = "Option::is_none")]`. JSON without `run_id` decodes to
   `None`; `None` is left out when encoding.
2. Every place that builds an `Agent` sets `run_id: None`. There are exactly two, both in
   `pocketd/crates/agents/src/agent.rs`: in `agent_from_terminal` and in `fn shell`.
3. Dart `Agent` has `final String? runId;`, an optional named constructor parameter, read from
   `json['run_id'] as String?`, and written by `toJson` as `'run_id'` only when not null.
4. `fixtures/wire/agent.json` stays unchanged (it has no `run_id`): the existing round-trip tests
   then cover "absent", the new tests cover "present".

## Steps

- [x] 1. Add the Rust test. Append to `pocketd/crates/agents/tests/wire_fixtures.rs` (copy of the
  style of `every_wire_fixture_roundtrips` in the same file; `Agent` and `Value` are already
  imported there):

```rust

#[test]
fn an_agents_run_id_roundtrips_and_is_left_out_when_absent() {
    let path = format!(
        "{}/../../../fixtures/wire/agent.json",
        env!("CARGO_MANIFEST_DIR")
    );
    let mut json: Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
    let absent: Agent = serde_json::from_value(json.clone()).unwrap();
    assert_eq!(absent.run_id, None);
    assert!(serde_json::to_value(&absent)
        .unwrap()
        .get("run_id")
        .is_none());

    json["run_id"] = Value::from("p4242-1796114800000");
    let present: Agent = serde_json::from_value(json.clone()).unwrap();
    assert_eq!(present.run_id.as_deref(), Some("p4242-1796114800000"));
    assert_eq!(serde_json::to_value(&present).unwrap(), json);
}
```

  Check: it must fail to compile now with "no field `run_id`":

```sh
(cd pocketd && cargo test -p agents --test wire_fixtures)
```

- [x] 2. In `pocketd/crates/agents/src/wire.rs`, struct `Agent`, find:

```rust
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ask: Option<Ask>,
    pub has_chat: bool,
}
```

  Replace with:

```rust
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ask: Option<Ask>,
    pub has_chat: bool,
    /// The agent process this is: `p<pid>-<started_ms>`, or `t<created_ms>` for a shell.
    /// Absent when pocketd cannot tell (no foreground, or no start time).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub run_id: Option<String>,
}
```

- [x] 3. In `pocketd/crates/agents/src/agent.rs`, in `agent_from_terminal`, find:

```rust
            AgentKind::Claude | AgentKind::Codex | AgentKind::Agy | AgentKind::Opencode
        ),
    })
```

  Replace with:

```rust
            AgentKind::Claude | AgentKind::Codex | AgentKind::Agy | AgentKind::Opencode
        ),
        run_id: None,
    })
```

  And in `fn shell`, find:

```rust
        has_chat: false,
    }
}
```

  Replace with:

```rust
        has_chat: false,
        run_id: None,
    }
}
```

  Check:

```sh
(cd pocketd && cargo test -p agents --test wire_fixtures && cargo test -p agents --lib && cargo build -p pocketd)
```

  If the build reports another `missing field run_id`, add `run_id: None` there too and say so in
  your report.

- [x] 4. Add the Dart test. In `app/test/wire_fixtures_test.dart`, insert this test right before
  the line `  test('chat events replace by type and id', () {`:

```dart
  test('an agent carries its run id when pocketd sends one', () {
    final json = jsonDecode(
      File('../fixtures/wire/agent.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final absent = Agent.fromJson(json);
    expect(absent.runId, isNull);
    expect(absent.toJson().containsKey('run_id'), isFalse);

    json['run_id'] = 'p4242-1796114800000';
    final present = Agent.fromJson(json);
    expect(present.runId, 'p4242-1796114800000');
    expect(present.toJson(), json);
  });

```

  Check: it must fail now (no getter `runId`):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/wire_fixtures_test.dart)
```

- [x] 5. In `app/lib/data/wire/agent.dart`, class `Agent`, make four edits:

  a. Constructor: after `    this.ask,` add `    this.runId,` (before `  });`).

  b. `factory Agent.fromJson`: after `      hasChat: json['has_chat']! as bool,` add
     `      runId: json['run_id'] as String?,`

  c. After the field `  final bool hasChat;` add:

```dart

  /// The agent process this is (pocketd's `run_id`); null when pocketd cannot tell.
  final String? runId;
```

  d. In `toJson`, after `    'has_chat': hasChat,` add `    if (runId != null) 'run_id': runId,`

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && dart format lib/data/wire/agent.dart test/wire_fixtures_test.dart && flutter test test/wire_fixtures_test.dart && flutter analyze lib/data/wire/agent.dart test/wire_fixtures_test.dart)
```

  If `flutter analyze` reports anything in these two files, fix the code. Never add
  `// ignore:` comments.

- [x] 6. Format and lint pocketd:

```sh
(cd pocketd && cargo fmt && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
```

  Never add `#[allow(...)]`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd pocketd && cargo test -p agents --test wire_fixtures && cargo test -p agents --lib)
(cd pocketd && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
(cd app && flutter test test/wire_fixtures_test.dart && flutter analyze lib/data/wire/agent.dart test/wire_fixtures_test.dart)
(cd app && dart format --output=none --set-exit-if-changed lib/data/wire/agent.dart test/wire_fixtures_test.dart)
grep -q 'pub run_id: Option<String>,' pocketd/crates/agents/src/wire.rs
test "$(grep -c 'run_id: None,' pocketd/crates/agents/src/agent.rs)" -ge 2
grep -q "final String? runId;" app/lib/data/wire/agent.dart
grep -q "runId: json\['run_id'\] as String?" app/lib/data/wire/agent.dart
grep -q "if (runId != null) 'run_id': runId" app/lib/data/wire/agent.dart
git diff --quiet -- fixtures/wire/agent.json
echo "02 OK"
```
