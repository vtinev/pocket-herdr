# 05 · The client names the run (`run_id`) and knows `AgentChanged`

Release plan §2 "Phone sends it", client half. Names from `00-contracts.md`.

**Scope:** `app/lib/data/services/pocketd_client.dart`, `app/test/pocketd_client_test.dart`.
Do not touch anything else. Do not commit.

## Prerequisites

None in this folder. Plan 04 (pocketd answers `-32044`) is the server half; these tests use
`FakeLink` and do not need it. Check the starting point:

```sh
grep -q 'class NoPrompt' app/lib/data/services/pocketd_client.dart && ! grep -q 'AgentChanged' app/lib/data/services/pocketd_client.dart && echo ready
```

It must print `ready`. If `AgentChanged` is already there, stop and report.

## What changes

### A. The exception

In `app/lib/data/services/pocketd_client.dart`, right after this existing class:

```dart
/// The agent is not asking anything now. Nothing was pressed.
class NoPrompt implements Exception {
  const NoPrompt();
}
```

add:

```dart
/// Another agent runs at this address now (pocketd code -32044): nothing was done.
/// Shown as "A new agent started here"; never retried by itself.
class AgentChanged implements Exception {
  const AgentChanged();
}
```

### B. The error mapping

In `_call`, the `switch (e.code)` currently reads:

```dart
        -32024 => PromptShowing(e.message),
        -32030 => HcNotRunning(e.data?['socket'] as String?),
        _ => e,
```

Add one arm after `-32030`:

```dart
        -32044 => const AgentChanged(),
```

### C. The `runId` parameter on eight methods

Each method gets a named `String? runId`. The request map gets the entry `'run_id': ?runId`
(the `?` null-aware element, the same form this file already uses for `'screen_hash': ?screenHash`):
the key is present only when `runId` is not null. Change nothing else in these methods.

Exact new signatures and bodies:

```dart
  Future<SendResult> send(
    String terminal,
    String text, {
    String? screenHash,
    bool retry = false,
    int? since,
    String? sinceFile,
    String? runId,
  }) async {
    final r = await _call('agent.send', {
      'terminal': terminal,
      'text': text,
      'screen_hash': ?screenHash,
      if (retry) 'retry': true,
      'since': ?since,
      'since_file': ?sinceFile,
      'run_id': ?runId,
    });
    // ... the rest of send stays as it is
  }

  Future<void> interrupt(String terminal, {String? runId}) =>
      _call('agent.interrupt', {'terminal': terminal, 'run_id': ?runId});

  Future<void> end(String terminal, {String? runId}) =>
      _call('agent.end', {'terminal': terminal, 'run_id': ?runId});

  Future<void> answer(
    String terminal,
    String askId,
    String choiceId, {
    String? runId,
  }) => _answer({
    'terminal': terminal,
    'ask_id': askId,
    'choice_id': choiceId,
    'run_id': ?runId,
  });

  Future<void> answerMany(
    String terminal,
    String askId,
    List<String> choiceIds, {
    String? runId,
  }) => _answer({
    'terminal': terminal,
    'ask_id': askId,
    'choice_ids': choiceIds,
    'run_id': ?runId,
  });

  Future<String> setModel(String terminal, String id, {String? runId}) async {
    final r = await _call('agent.set_model', {
      'terminal': terminal,
      'id': id,
      'run_id': ?runId,
    });
    return r['model']! as String;
  }

  Future<void> keys(
    String terminal,
    List<String> keys, {
    String? screenHash,
    String? runId,
  }) => _call('agent.keys', {
    'terminal': terminal,
    'keys': keys,
    'screen_hash': ?screenHash,
    'run_id': ?runId,
  });

  Future<String> put(
    String terminal,
    String name,
    String base64, {
    String? runId,
  }) async =>
      (await _call('agent.put', {
            'terminal': terminal,
            'name': name,
            'data': base64,
            'run_id': ?runId,
          }))['path']!
          as String;
```

Keep the existing doc comments above each method.

## Rules

1. `-32044` from any call becomes `AgentChanged`, a plain exception, not an `RpcException`.
2. In `_answer`, the existing `if (e.code == -32040) throw const NoPrompt();` stays. It only sees
   `RpcException`s, so `-32044` reaches the caller as `AgentChanged`, never as `NoPrompt`.
   Why: a replaced agent is not "the prompt is gone"; the words differ.
3. Each of the eight methods sends `"run_id"` exactly when `runId` is not null.
4. No other method (`subscribeChat`, `models`, `commands`, `readShown`, ...) gets `runId`.

## Tests

Add to `app/test/pocketd_client_test.dart`, inside `main()`, after the test
`an_ended_agent_is_a_gone_prompt` (copy its style). `link.calls` holds `(method, params)`.

```dart
  test('a_replaced_agent_is_agent_changed_everywhere', () async {
    link.handlers['agent.send'] = (_) =>
        throw const RpcException(-32044, 'a new agent started here');
    await expectLater(client.send('t1', 'hi'), throwsA(isA<AgentChanged>()));
    // Not a gone prompt: the answer path maps -32040 only.
    link.handlers['ask.answer'] = (_) =>
        throw const RpcException(-32044, 'a new agent started here');
    await expectLater(
      client.answer('t1', 'a', '1'),
      throwsA(isA<AgentChanged>()),
    );
    await expectLater(
      client.answerMany('t1', 'a', ['1']),
      throwsA(isA<AgentChanged>()),
    );
  });

  test('every_write_names_its_run_only_when_given_one', () async {
    link.handlers['agent.send'] = (_) => {'sent': 'seen'};
    link.handlers['agent.interrupt'] = (_) => <String, Object?>{};
    link.handlers['agent.end'] = (_) => <String, Object?>{};
    link.handlers['ask.answer'] = (_) => <String, Object?>{};
    link.handlers['agent.set_model'] = (_) => {'model': 'Opus'};
    link.handlers['agent.keys'] = (_) => <String, Object?>{};
    link.handlers['agent.put'] = (_) => {'path': '/f/a.png'};

    Future<void> both(
      String method,
      Future<Object?> Function(String? run) call,
    ) async {
      await call('p7-70');
      expect(link.calls.last.$1, method);
      expect(link.calls.last.$2['run_id'], 'p7-70', reason: method);
      await call(null);
      expect(link.calls.last.$1, method);
      expect(
        link.calls.last.$2.containsKey('run_id'),
        isFalse,
        reason: '$method without a run sends no key',
      );
    }

    await both('agent.send', (r) => client.send('t1', 'hi', runId: r));
    await both('agent.interrupt', (r) => client.interrupt('t1', runId: r));
    await both('agent.end', (r) => client.end('t1', runId: r));
    await both('ask.answer', (r) => client.answer('t1', 'a', '1', runId: r));
    await both(
      'ask.answer',
      (r) => client.answerMany('t1', 'a', ['1', '2'], runId: r),
    );
    await both('agent.set_model', (r) => client.setModel('t1', 'x', runId: r));
    await both('agent.keys', (r) => client.keys('t1', ['esc'], runId: r));
    await both('agent.put', (r) => client.put('t1', 'a.png', 'AQID', runId: r));
  });

  test('a_retry_keeps_its_since_and_adds_the_run', () async {
    link.handlers['agent.send'] = (_) => {'sent': 'queued'};
    await client.send(
      't1',
      'hi',
      retry: true,
      since: 5,
      sinceFile: 'a.jsonl',
      runId: 't123',
    );
    expect(link.calls.last.$2, {
      'terminal': 't1',
      'text': 'hi',
      'retry': true,
      'since': 5,
      'since_file': 'a.jsonl',
      'run_id': 't123',
    });
  });
```

The existing test `subscribeChat parses the window and passes the cursor along` checks
`{'terminal': 't1', 'window': 300}` exactly: it must still pass (rule 4).

## Steps

- [x] 1. Add the three tests above to `app/test/pocketd_client_test.dart`. Run them; they must
  FAIL to compile (`AgentChanged` and `runId` do not exist yet). That is expected.
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/pocketd_client_test.dart) || echo "fails as expected"
  ```
- [x] 2. Add `AgentChanged` (section A) and the `-32044` arm (section B).
  ```sh
  grep -q 'class AgentChanged implements Exception' app/lib/data/services/pocketd_client.dart && grep -q -- '-32044 => const AgentChanged()' app/lib/data/services/pocketd_client.dart && echo ok
  ```
- [x] 3. Add `runId` to the eight methods (section C).
  ```sh
  test "$(grep -c "'run_id': ?runId" app/lib/data/services/pocketd_client.dart)" -eq 8 && echo ok
  ```
- [x] 4. Run the client tests; all must pass.
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/pocketd_client_test.dart)
  ```
- [x] 5. Format and analyze. If `dart format` changes a file, that is fine: run it again and
  it must report `0 changed`. If analyze reports an issue, fix the code; never add
  `// ignore:` comments.
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && dart format lib/data/services/pocketd_client.dart test/pocketd_client_test.dart)
  (cd app && flutter analyze lib/data/services/pocketd_client.dart test/pocketd_client_test.dart)
  ```
- [x] 6. Every existing caller still compiles (the new parameters are optional). Run the tests
  of the callers:
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/agents_repository_test.dart test/chat_repository_test.dart test/live_terminal_test.dart)
  ```

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
grep -q 'class AgentChanged implements Exception' app/lib/data/services/pocketd_client.dart
grep -q -- '-32044 => const AgentChanged()' app/lib/data/services/pocketd_client.dart
test "$(grep -c "'run_id': ?runId" app/lib/data/services/pocketd_client.dart)" -eq 8
! grep -n '// ignore' app/lib/data/services/pocketd_client.dart
(cd app && dart format --output=none --set-exit-if-changed lib/data/services/pocketd_client.dart test/pocketd_client_test.dart)
(cd app && flutter analyze lib/data/services/pocketd_client.dart test/pocketd_client_test.dart)
(cd app && flutter test test/pocketd_client_test.dart test/agents_repository_test.dart test/chat_repository_test.dart test/live_terminal_test.dart)
echo "plan 05 done"
```
