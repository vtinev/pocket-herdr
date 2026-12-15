# 08a. Capabilities on the app's Agent

**Scope:** `app/lib/data/wire/agent.dart`, `app/test/wire_fixtures_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §A, first checkbox, app side: an agent
carries `backend`, `capabilities` and `unavailable_reasons` (names in `00-contracts.md`,
"Wire"). herdr-core leaves all three out, so its JSON must round-trip byte for byte as today.

**Prerequisites:** none. Proof (must print `ok`):

```sh
grep -q "runId: json\['run_id'\] as String?," app/lib/data/wire/agent.dart && ! grep -q 'capabilityNames' app/lib/data/wire/agent.dart && echo ok
```

## Behaviour (rules)

1. `backend` is a `String`, `'hc'` when the JSON has no `backend`. `toJson` writes it only when
   it is not `'hc'`.
2. `capabilities` is a `Set<String>?`; `null` (absent, or not a list) means everything is
   granted. Non-string items in the list are dropped. `toJson` writes it (as a list, same
   order) only when it is not null.
3. `unavailableReasons` is a `Map<String, String>`, empty when absent or not a map; entries whose
   value is not a string are dropped. `toJson` writes `unavailable_reasons` only when not empty.
4. `Agent.capabilityNames` is the 9 names of the contract. `can(name)` is true only for a known
   name that is granted: an unknown name (e.g. `teleport`) grants nothing, even with
   `capabilities == null`.
5. `whyNot(name)` is `null` when `can(name)`; otherwise pocketd's reason for that name, or
   `'Not available for this agent'` when pocketd gave none.
6. Malformed fields never throw.

There is no `==`, `hashCode` or `copyWith` on `Agent`, so nothing else needs the new fields.
These tests were run against exactly this code on 2026-12-15 and pass.

## Steps

- [ ] 1. **Add the failing tests.** In `app/test/wire_fixtures_test.dart`, find the end of the
  test `'an agent carries its run id when pocketd sends one'`, i.e. these two lines (unique):

```dart
    expect(present.toJson(), json);
  });
```

  and insert right after them (keep one empty line before `group`):

```dart

  group('capabilities', () {
    Map<String, Object?> agentJson() =>
        jsonDecode(File('../fixtures/wire/agent.json').readAsStringSync())
            as Map<String, Object?>;

    test('absent_fields_mean_herdr_core_with_everything_granted', () {
      final agent = Agent.fromJson(agentJson());
      expect(agent.backend, 'hc');
      expect(agent.capabilities, isNull);
      expect(agent.unavailableReasons, isEmpty);
      for (final name in Agent.capabilityNames) {
        expect(agent.can(name), isTrue, reason: name);
        expect(agent.whyNot(name), isNull, reason: name);
      }
      final out = agent.toJson();
      expect(out.containsKey('backend'), isFalse);
      expect(out.containsKey('capabilities'), isFalse);
      expect(out.containsKey('unavailable_reasons'), isFalse);
    });

    test('an_unknown_capability_name_grants_nothing', () {
      final all = Agent.fromJson(agentJson());
      expect(all.can('teleport'), isFalse);
      expect(all.whyNot('teleport'), 'Not available for this agent');

      final json = agentJson()..['capabilities'] = ['teleport', 'screen'];
      final some = Agent.fromJson(json);
      expect(some.can('teleport'), isFalse);
      expect(some.can('screen'), isTrue);
      expect(some.can('send'), isFalse);
    });

    test('a_tmux_agent_decodes_its_grants_and_reasons_and_round_trips', () {
      final json = agentJson()
        ..['terminal'] = 'tmux-7'
        ..['backend'] = 'tmux'
        ..['capabilities'] = ['screen', 'history']
        ..['unavailable_reasons'] = {
          'answer': 'Not available for tmux yet',
          'end': 'Not available for tmux yet',
          'interrupt': 'Not available for tmux yet',
          'keys': 'Not available for tmux yet',
          'model': "Model control isn't available for tmux yet",
          'send': 'Not available for tmux yet',
        };
      final agent = Agent.fromJson(json);
      expect(agent.terminal, 'tmux-7');
      expect(agent.backend, 'tmux');
      expect(agent.capabilities, {'screen', 'history'});
      expect(agent.can('screen'), isTrue);
      expect(agent.can('history'), isTrue);
      expect(agent.whyNot('screen'), isNull);
      expect(agent.can('send'), isFalse);
      expect(agent.whyNot('send'), 'Not available for tmux yet');
      expect(
        agent.whyNot('model'),
        "Model control isn't available for tmux yet",
      );
      expect(agent.can('launch'), isFalse);
      expect(agent.whyNot('launch'), 'Not available for this agent');
      expect(agent.toJson(), json);
    });

    test('malformed_capability_fields_never_crash', () {
      final json = agentJson()
        ..['capabilities'] = ['send', 3, null]
        ..['unavailable_reasons'] = {'end': 'gone', 'keys': 4};
      final agent = Agent.fromJson(json);
      expect(agent.capabilities, {'send'});
      expect(agent.unavailableReasons, {'end': 'gone'});
      expect(agent.whyNot('keys'), 'Not available for this agent');

      final odd = Agent.fromJson(
        agentJson()
          ..['capabilities'] = 'screen'
          ..['unavailable_reasons'] = ['x'],
      );
      expect(odd.capabilities, isNull);
      expect(odd.unavailableReasons, isEmpty);
    });
  });
```

  Check: it fails to compile (`backend` is not defined on `Agent`):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/wire_fixtures_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **The constructor.** In `app/lib/data/wire/agent.dart` replace

```dart
    this.runId,
  });
```

  with

```dart
    this.runId,
    this.backend = 'hc',
    this.capabilities,
    this.unavailableReasons = const {},
  });
```

  Check: `grep -c "this.backend = 'hc'," app/lib/data/wire/agent.dart` prints `1`.

- [ ] 3. **Decoding.** In the same file, in `Agent.fromJson`, replace

```dart
      runId: json['run_id'] as String?,
    );
```

  with

```dart
      runId: json['run_id'] as String?,
      backend: json['backend'] as String? ?? 'hc',
      capabilities: switch (json['capabilities']) {
        final List<Object?> names => names.whereType<String>().toSet(),
        _ => null,
      },
      unavailableReasons: switch (json['unavailable_reasons']) {
        final Map<String, Object?> m => {
          for (final e in m.entries)
            if (e.value case final String reason) e.key: reason,
        },
        _ => const {},
      },
    );
```

  Check: `grep -c "json\['unavailable_reasons'\]" app/lib/data/wire/agent.dart` prints `1`.

- [ ] 4. **Fields, `can`, `whyNot`.** In the same file replace

```dart
  final String? runId;

  Map<String, Object?> toJson() => {
```

  with

```dart
  final String? runId;

  /// Where this agent runs: `hc` (herdr-core, also when pocketd leaves it out) or `tmux`.
  final String backend;

  /// What the phone may do with this agent; `null` means everything (herdr-core).
  final Set<String>? capabilities;

  /// Why a capability is missing, by name, as pocketd words it.
  final Map<String, String> unavailableReasons;

  /// Every capability name this app knows; any other name grants nothing.
  static const capabilityNames = {
    'screen',
    'history',
    'keys',
    'send',
    'answer',
    'launch',
    'interrupt',
    'end',
    'model',
  };

  /// Whether the phone may [capability] this agent.
  bool can(String capability) =>
      capabilityNames.contains(capability) &&
      (capabilities == null || capabilities!.contains(capability));

  /// Why [capability] is not available, or `null` when it is.
  String? whyNot(String capability) => can(capability)
      ? null
      : unavailableReasons[capability] ?? 'Not available for this agent';

  Map<String, Object?> toJson() => {
```

  Check: `grep -c 'bool can(String capability)' app/lib/data/wire/agent.dart` prints `1`.

- [ ] 5. **Encoding.** In the same file replace

```dart
    if (runId != null) 'run_id': runId,
  };
```

  with

```dart
    if (runId != null) 'run_id': runId,
    if (backend != 'hc') 'backend': backend,
    if (capabilities != null) 'capabilities': capabilities!.toList(),
    if (unavailableReasons.isNotEmpty)
      'unavailable_reasons': unavailableReasons,
  };
```

  Check: all tests in the file pass (4 new ones included):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/wire_fixtures_test.dart)
```

- [ ] 6. **Format and analyze.** Run
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/data/wire/agent.dart test/wire_fixtures_test.dart)`
  then `(cd app && flutter analyze)`: `No issues found!`. Fix issues in the code; never add
  `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/wire_fixtures_test.dart)
(cd app && flutter test)
(cd app && dart format --output=none --set-exit-if-changed lib/data/wire/agent.dart test/wire_fixtures_test.dart)
(cd app && flutter analyze)
grep -q 'static const capabilityNames' app/lib/data/wire/agent.dart
grep -q "'Not available for this agent'" app/lib/data/wire/agent.dart
grep -q 'a_tmux_agent_decodes_its_grants_and_reasons_and_round_trips' app/test/wire_fixtures_test.dart
! grep -rn 'ignore:' app/lib/data/wire/agent.dart
echo "plan 08a ok"
```
