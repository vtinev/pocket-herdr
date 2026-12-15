# 06a · Answers, bulk and the chat backend carry the run

Release plan §2 "Phone sends it", threading half, part one: the home answer path, the bulk
sheet, and the `ChatBackend` layer under the chat. Part two (the chat view model and the
screens) is `06b-thread-run-id-chat.md`. Names from `00-contracts.md`.

**Scope:**
- `app/lib/data/repositories/agents_repository.dart`
- `app/lib/ui/home/answerer.dart`
- `app/lib/ui/home/bulk_sheet.dart`
- `app/lib/data/repositories/chat_repository.dart`
- `app/test/support/chat_fakes.dart`
- `app/test/agents_repository_test.dart`
- `app/test/home_view_model_test.dart`
- `app/test/bulk_test.dart`
- `app/test/chat_repository_test.dart`

Do not touch anything else. Do not commit.

## Prerequisites

Plan 02 (Dart `Agent.runId`) and plan 05 (`AgentChanged`, client `runId`) must be done:

```sh
grep -q "json\['run_id'\]" app/lib/data/wire/agent.dart && grep -q 'class AgentChanged' app/lib/data/services/pocketd_client.dart && test "$(grep -c "'run_id': ?runId" app/lib/data/services/pocketd_client.dart)" -eq 8 && echo ready
```

It must print `ready`; otherwise stop and report which plan is missing.

In tests, an agent with a run is made with `Agent.fromJson({...a.toJson(), 'run_id': 'p1-1'})`.
Do not rely on a `runId` parameter of the test helper `agent(...)` or on `Agent.toJson`
writing `run_id`: plan 02 may not add either.

## Rules

1. `AgentsRepository.answer` and `answerMany` pass `runId: agent.agent.runId` to the client:
   the run of the `MachineAgent` the person tapped (the card's or the frozen bulk row's), never
   a lookup of the current list. No run on that agent: no `run_id` key.
2. `Answerer._send` catches `AgentChanged`: marks the key resolved (the card goes, as for
   `NoPrompt`), shows the toast `A new agent started here` unless `quiet`, returns
   `AnswerOutcome.changed`. It never answers again by itself.
3. The bulk sheet counts an `AgentChanged` row as "had changed" (follows from rule 2; the
   sheet calls the answerer with `quiet: true`).
4. The bulk sheet's settle wait re-arms when a listed agent's run changes, the same as when the
   set of rows changes. Why: Confirm answers with the run of each row as listed at the tap; a
   row whose agent was just replaced must not be confirmed by a thumb already moving.
5. `ChatBackend.send`, `interrupt`, `end`, `setModel`, `pressKeys` and `put` take a named
   `String? runId`; `ChatRepository` passes it to the client unchanged. Other methods unchanged.
6. `FakeBackend` (test support) records `(method, runId)` of each of those six calls in a new
   list `runs`.

## Code

### agents_repository.dart

Current lines at the end of the file:

```dart
    await client.answer(agent.agent.terminal, ask.id, choiceId);
...
    await client.answerMany(agent.agent.terminal, ask.id, choiceIds);
```

become:

```dart
    await client.answer(
      agent.agent.terminal,
      ask.id,
      choiceId,
      runId: agent.agent.runId,
    );
...
    await client.answerMany(
      agent.agent.terminal,
      ask.id,
      choiceIds,
      runId: agent.agent.runId,
    );
```

### answerer.dart

In `_send`, right after this existing block:

```dart
    } on NoPrompt {
      _resolved.add(key);
      if (!quiet) toasts.show('That prompt is gone');
      return AnswerOutcome.changed;
```

add (it must come before `on LinkError` and `on Object`):

```dart
    } on AgentChanged {
      // Refused before any key: the prompt was the agent's that is gone.
      _resolved.add(key);
      if (!quiet) toasts.show('A new agent started here');
      return AnswerOutcome.changed;
```

`AgentChanged` comes from `../../data/services/pocketd_client.dart`, already imported.

### bulk_sheet.dart

`_allowableKeys` currently is:

```dart
  Set<String> _allowableKeys() => {
    for (final a in widget.viewModel.bulkAllowable)
      '${a.machineId}/${a.agent.terminal}/${a.agent.ask?.id}',
  };
```

Add the run as a fourth part:

```dart
  Set<String> _allowableKeys() => {
    for (final a in widget.viewModel.bulkAllowable)
      '${a.machineId}/${a.agent.terminal}/${a.agent.ask?.id}/${a.agent.runId}',
  };
```

Nothing else in the sheet changes: `_confirm(allowable)` already hands the listed
`MachineAgent`s, with their runs, to `vm.allowAll`.

### chat_repository.dart

In `abstract interface class ChatBackend`, the six signatures become:

```dart
  Future<SendResult> send(
    String machineId,
    String terminal,
    String text, {
    String? screenHash,
    bool retry = false,
    int? since,
    String? sinceFile,
    String? runId,
  });
  Future<void> interrupt(String machineId, String terminal, {String? runId});
  Future<void> end(String machineId, String terminal, {String? runId});
  Future<String> setModel(
    String machineId,
    String terminal,
    String id, {
    String? runId,
  });
  Future<void> pressKeys(
    String machineId,
    String terminal,
    List<String> keys, {
    String? screenHash,
    String? runId,
  });
  Future<String> put(
    String machineId,
    String terminal,
    String name,
    Uint8List bytes, {
    String? runId,
  });
```

In `class ChatRepository`, each override gets the same parameter and passes it on:

```dart
  @override
  Future<SendResult> send(
    String machineId,
    String terminal,
    String text, {
    String? screenHash,
    bool retry = false,
    int? since,
    String? sinceFile,
    String? runId,
  }) => _client(machineId).send(
    terminal,
    text,
    screenHash: screenHash,
    retry: retry,
    since: since,
    sinceFile: sinceFile,
    runId: runId,
  );

  @override
  Future<void> interrupt(String machineId, String terminal, {String? runId}) =>
      _client(machineId).interrupt(terminal, runId: runId);

  @override
  Future<void> end(String machineId, String terminal, {String? runId}) =>
      _client(machineId).end(terminal, runId: runId);

  @override
  Future<String> setModel(
    String machineId,
    String terminal,
    String id, {
    String? runId,
  }) => _client(machineId).setModel(terminal, id, runId: runId);

  @override
  Future<String> put(
    String machineId,
    String terminal,
    String name,
    Uint8List bytes, {
    String? runId,
  }) async {
    final client = _client(machineId);
    // Up to 8 MB: encoded off the UI isolate.
    final b64 = await Isolate.run(() => base64Encode(bytes));
    return client.put(terminal, name, b64, runId: runId);
  }

  @override
  Future<void> pressKeys(
    String machineId,
    String terminal,
    List<String> keys, {
    String? screenHash,
    String? runId,
  }) => _client(machineId).keys(
    terminal,
    keys,
    screenHash: screenHash,
    runId: runId,
  );
```

### test/support/chat_fakes.dart (`FakeBackend`)

Add a field near `final sent = <String>[];`:

```dart
  /// `(method, runId)` of every send, interrupt, end, setModel, pressKeys and put, in order.
  final runs = <(String, String?)>[];
```

Give each of the six overrides the same new parameter as `ChatBackend`, and make the record
the FIRST statement of each body (before any gate or error), with these method names:
`'send'`, `'interrupt'`, `'end'`, `'setModel'`, `'pressKeys'`, `'put'`. Example:

```dart
  @override
  Future<void> interrupt(
    String machineId,
    String terminal, {
    String? runId,
  }) async {
    runs.add(('interrupt', runId));
    interrupts++;
  }
```

Keep everything else each fake method does today.

## Tests

### app/test/agents_repository_test.dart

Add after the test `a saved copy never answers anything` (which must keep passing: its agent has
no run, so its exact map has no `run_id`):

```dart
  test('an_answer_names_the_run_it_was_shown_with', () async {
    final feed = FakeFeed();
    final link = feed.add('m1');
    link.handlers['agents.subscribe'] = (_) => {
      'agents': [
        {
          ...agent('t1', phase: Phase.needsYou, ask: ask()).toJson(),
          'run_id': 'p1-1',
        },
      ],
    };
    link.handlers['ask.answer'] = (_) => <String, Object?>{};
    final repo = AgentsRepository(feed: feed, cache: MemoryCache());
    await repo.start();
    await settle();
    final live = (await repo.agents.first).single;
    expect(live.agent.runId, 'p1-1');
    await repo.answer(live, '1');
    expect(link.calls.last.$2, {
      'terminal': 't1',
      'ask_id': 'a1',
      'choice_id': '1',
      'run_id': 'p1-1',
    });
    await repo.answerMany(live, ['1']);
    expect(link.calls.last.$2['run_id'], 'p1-1');
  });
```

### app/test/home_view_model_test.dart

Add after `a prompt that is gone says so` (copy its style):

```dart
  test('a_replaced_agent_says_so_and_clears_the_card', () async {
    final a = onMachine('a', agent('t', phase: Phase.needsYou, ask: ask()));
    final toasts = Toasts();
    final source = FakeSource([a])..answerError = const AgentChanged();
    final model = await vm([a], source: source, toasts: toasts);
    await model.answer(a, '1');
    expect(toasts.message, 'A new agent started here');
    expect(model.askFor(a), isNull);
    expect(model.isAnswering(a), isFalse);
    expect(source.answers, hasLength(1), reason: 'never retried by itself');
  });
```

Today this fails: `AgentChanged` falls into `on Object` ("Couldn't send the answer. Try again.").

### app/test/bulk_test.dart

1. In `class LiveSource`, add `final runs = <String?>[];` beside `answers`, and in `answer(...)`
   add `runs.add(a.agent.runId);` right after `answers.add(...)`.
2. Add a top-level helper after `waiting(...)`:

```dart
MachineAgent ran(String t, String run) =>
    onMachine('a', Agent.fromJson({...waiting(t).agent.toJson(), 'run_id': run}));
```

3. Add these tests after `an_agent_ended_meanwhile_is_counted_as_changed`:

```dart
  testWidgets('a_new_agent_meanwhile_is_counted_as_changed', (tester) async {
    final (m, source, toasts) = await setUp([waiting('t1'), waiting('t2')]);
    source.refuse['t2'] = const AgentChanged();
    await tester.pumpWidget(app(m));
    await tester.pump();
    await tester.tap(find.text('Allow all (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pumpAndSettle();
    expect(source.answers, [('t1', '1'), ('t2', '1')]);
    expect(toasts.message, 'Allowed 1 · 1 had changed');
  });

  testWidgets('a_replaced_agent_rearms_the_wait_and_is_answered_with_its_run', (
    tester,
  ) async {
    final (m, source, _) = await setUp([ran('t1', 'p1-1'), ran('t2', 'p2-2')]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    await tester.tap(find.text('Allow all (2)'));
    await tester.pumpAndSettle();
    source.push([ran('t1', 'p1-1'), ran('t2', 'p9-9')]);
    await tester.pump();
    await tester.pump();
    await tester.tap(
      find.widgetWithText(FilledButton, 'Allow 2'),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(source.answers, isEmpty, reason: 'a thumb still moving');
    await tester.pump(BulkSheet.settle);
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pumpAndSettle();
    expect(source.runs, ['p1-1', 'p9-9']);
  });
```

Today the second test fails at `expect(source.answers, isEmpty)`: the run is not part of the
sheet's key, so the sheet stays armed and the first tap answers.

### app/test/chat_repository_test.dart

Add after `a_photo_goes_to_the_agent_as_base64`:

```dart
  test('every_chat_write_names_the_run_it_was_given', () async {
    final feed = FakeFeed()..add('m1');
    final link = feed.fakeLinks['m1']!;
    link.handlers['agent.send'] = (_) => {'sent': 'seen'};
    link.handlers['agent.interrupt'] = (_) => <String, Object?>{};
    link.handlers['agent.end'] = (_) => <String, Object?>{};
    link.handlers['agent.keys'] = (_) => <String, Object?>{};
    link.handlers['agent.set_model'] = (_) => {'model': 'Opus'};
    link.handlers['agent.put'] = (p) => {'path': '/files/t1/${p['name']}'};
    final repo = ChatRepository(feed: feed, cache: MemoryChatCache());
    await repo.send('m1', 't1', 'hi', runId: 'p1-1');
    await repo.interrupt('m1', 't1', runId: 'p1-1');
    await repo.end('m1', 't1', runId: 'p1-1');
    await repo.setModel('m1', 't1', 'x', runId: 'p1-1');
    await repo.pressKeys('m1', 't1', ['esc'], runId: 'p1-1');
    await repo.put('m1', 't1', 'a.png', Uint8List.fromList([1]), runId: 'p1-1');
    expect([for (final c in link.calls) (c.$1, c.$2['run_id'])], [
      ('agent.send', 'p1-1'),
      ('agent.interrupt', 'p1-1'),
      ('agent.end', 'p1-1'),
      ('agent.set_model', 'p1-1'),
      ('agent.keys', 'p1-1'),
      ('agent.put', 'p1-1'),
    ]);
    await repo.send('m1', 't1', 'hi');
    expect(link.calls.last.$2.containsKey('run_id'), isFalse);
  });
```

## Steps

- [x] 1. Add the tests of `agents_repository_test.dart`, `home_view_model_test.dart` and
  `bulk_test.dart` (including the `LiveSource.runs` field and `ran` helper). Run them; the new
  ones must fail (the bulk "rearms" test at `isEmpty`, the home test on the toast words;
  the repository test may fail to compile if the client lacks `runId` — then plan 05 is not
  done, stop).
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/agents_repository_test.dart test/home_view_model_test.dart test/bulk_test.dart) || echo "fails as expected"
  ```
- [x] 2. Change `agents_repository.dart`, `answerer.dart` and `bulk_sheet.dart` as above. Run
  the same three files; all must pass.
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/agents_repository_test.dart test/home_view_model_test.dart test/bulk_test.dart)
  ```
- [x] 3. Add the `chat_repository_test.dart` test. It fails to compile (no `runId` on
  `ChatRepository`). Expected.
- [x] 4. Change `ChatBackend`, `ChatRepository` and `FakeBackend` together (one step: a
  mismatch between the interface and the fake breaks compilation of every chat test).
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/chat_repository_test.dart test/chat_view_model_test.dart test/chat_screen_test.dart test/chat_view_models_test.dart test/model_sheet_test.dart test/subagent_test.dart test/agent_screen_test.dart)
  ```
  All must pass. If another file under `app/lib` or `app/test` (not a `zz_scratch_` file) now
  fails to compile because it implements `ChatBackend`, stop and report it; do not edit it.
- [x] 5. Format and analyze the changed files. Run `dart format` on them (changes are fine),
  then the check below must pass. Fix any analyzer issue in the code; never add `// ignore:`.
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && dart format lib/data/repositories/agents_repository.dart lib/ui/home/answerer.dart lib/ui/home/bulk_sheet.dart lib/data/repositories/chat_repository.dart test/support/chat_fakes.dart test/agents_repository_test.dart test/home_view_model_test.dart test/bulk_test.dart test/chat_repository_test.dart)
  (cd app && flutter analyze lib/data/repositories/agents_repository.dart lib/ui/home/answerer.dart lib/ui/home/bulk_sheet.dart lib/data/repositories/chat_repository.dart test/support/chat_fakes.dart test/agents_repository_test.dart test/home_view_model_test.dart test/bulk_test.dart test/chat_repository_test.dart)
  ```

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
grep -q 'runId: agent.agent.runId' app/lib/data/repositories/agents_repository.dart
test "$(grep -c 'runId: agent.agent.runId' app/lib/data/repositories/agents_repository.dart)" -eq 2
grep -q 'on AgentChanged' app/lib/ui/home/answerer.dart
grep -q "'A new agent started here'" app/lib/ui/home/answerer.dart
grep -q 'a.agent.runId}' app/lib/ui/home/bulk_sheet.dart
test "$(grep -c 'runId: runId' app/lib/data/repositories/chat_repository.dart)" -eq 6
grep -q 'final runs = <(String, String?)>\[\];' app/test/support/chat_fakes.dart
! grep -n '// ignore' app/lib/ui/home/answerer.dart app/lib/ui/home/bulk_sheet.dart app/lib/data/repositories/chat_repository.dart app/lib/data/repositories/agents_repository.dart
FILES="lib/data/repositories/agents_repository.dart lib/ui/home/answerer.dart lib/ui/home/bulk_sheet.dart lib/data/repositories/chat_repository.dart test/support/chat_fakes.dart test/agents_repository_test.dart test/home_view_model_test.dart test/bulk_test.dart test/chat_repository_test.dart"
(cd app && dart format --output=none --set-exit-if-changed $FILES)
(cd app && flutter analyze $FILES)
(cd app && flutter test test/agents_repository_test.dart test/home_view_model_test.dart test/bulk_test.dart test/chat_repository_test.dart test/chat_view_model_test.dart test/chat_screen_test.dart test/chat_view_models_test.dart test/model_sheet_test.dart test/subagent_test.dart test/agent_screen_test.dart)
echo "plan 06a done"
```
