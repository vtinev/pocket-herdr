# 06b · The chat names the run in every write

Release plan §2 "Phone sends it", threading half, part two: the chat view model and the
screens that type into a terminal. Part one is `06a-thread-run-id-answers.md`. Names from
`00-contracts.md`.

**Scope:**
- `app/lib/ui/chat/chat_view_model.dart`
- `app/lib/ui/chat/chat_screen.dart`
- `app/lib/ui/chat/agent_screen_page.dart`
- `app/test/chat_view_model_test.dart`

Do not touch anything else. Do not commit.

## Prerequisites

Plans 02, 05 and 06a must be done:

```sh
grep -q "json\['run_id'\]" app/lib/data/wire/agent.dart && grep -q 'class AgentChanged' app/lib/data/services/pocketd_client.dart && grep -q 'final runs = <(String, String?)>\[\];' app/test/support/chat_fakes.dart && test "$(grep -c 'runId: runId' app/lib/data/repositories/chat_repository.dart)" -eq 6 && echo ready
```

It must print `ready`; otherwise stop and report which plan is missing.

## Rules

1. An action the person taps passes the run on screen at the tap: `agent.runId` (that is
   `_item.agent.runId`, which the agent feed keeps current), read when the action runs. This
   covers `stop` (interrupt), `end`, `setModel`, `press` (keys), `attach` (put), and the
   terminal views' send, keys and stop in `chat_screen.dart` and `agent_screen_page.dart`.
2. A message gets its run once, when `send()` makes its `Outgoing`: `runId: agent.runId`.
   The first try and every "Send again" (`resend`) pass `out.runId`, never the current run.
   Why: a retry must reach only the agent it was typed for; pocketd refuses it otherwise.
3. `ChatViewModel.reasonOf(AgentChanged())` is `A new agent started here`. So a refused send
   shows the toast `Not sent: A new agent started here` and gives the text back (the existing
   refused path); stop says `Couldn't stop it: A new agent started here`; keys say
   `Not pressed: A new agent started here`.
4. Nothing retries after `AgentChanged` by itself. (Today nothing retries automatically; keep it
   so. `send()` already clears `_sendWhenReady` first.)
5. The waiting first message (`_sendWhenReady`) is not handled here: plan 07 stops it from going
   to a replacement agent.

## Code (chat_view_model.dart)

### `Outgoing`

Add a constructor parameter and a field:

```dart
class Outgoing {
  Outgoing({
    required this.id,
    required this.text,
    this.typed = '',
    this.photos = const [],
    this.runId,
  });
  ...
  /// The run it was typed for: its first try and every retry go to that run only.
  final String? runId;
```

### `reasonOf`

```dart
  static String reasonOf(Object e) => switch (e) {
    RpcException(:final message) => message,
    HcNotRunning() => 'herdr-core is not running there',
    PromptShowing(:final message) => message,
    ScreenChanged() => 'the screen changed, look again',
    AgentChanged() => 'A new agent started here',
    StateError(:final message) => message,
    _ => 'the connection failed',
  };
```

### The calls (each line shown as it is today, then as it becomes)

| Method | Today | Becomes |
|---|---|---|
| `attach` | `a.path = await backend.put(machineId, terminal, name, bytes);` | `a.path = await backend.put(machineId, terminal, name, bytes, runId: agent.runId);` |
| `press` | `await backend.pressKeys(machineId, terminal, keys);` | `await backend.pressKeys(machineId, terminal, keys, runId: agent.runId);` |
| `setModel` | `final label = await backend.setModel(machineId, terminal, choice.id);` | `final label = await backend.setModel(machineId, terminal, choice.id, runId: agent.runId);` |
| `send` | `Outgoing(id: ..., text: text, typed: typed, photos: List.of(attachments),)` | add `runId: agent.runId,` |
| `send` | `final r = await backend.send(machineId, terminal, text);` | `final r = await backend.send(machineId, terminal, text, runId: out.runId);` |
| `resend` | `backend.send(machineId, terminal, out.text, retry: true, since: out.logOffset, sinceFile: out.logFile,)` | add `runId: out.runId,` |
| `stop` | `await backend.interrupt(machineId, terminal);` | `await backend.interrupt(machineId, terminal, runId: agent.runId);` |
| `end` | `await backend.end(machineId, terminal);` | `await backend.end(machineId, terminal, runId: agent.runId);` |

### chat_screen.dart

Two `TerminalPane`s build their callbacks from `vm.backend`. Add `runId: vm.agent.runId` to
each `send` and `pressKeys` call there (4 calls). In the agent's terminal view (around line
186):

```dart
                                send: (text, hash) => vm.backend.send(
                                  vm.machineId,
                                  vm.terminal,
                                  text,
                                  screenHash: hash,
                                  runId: vm.agent.runId,
                                ),
                                press: (key, hash) => vm.backend.pressKeys(
                                  vm.machineId,
                                  vm.terminal,
                                  [key],
                                  screenHash: hash,
                                  runId: vm.agent.runId,
                                ),
```

and in `class _Shell`:

```dart
      send: (text, _) => vm.backend.send(
        vm.machineId,
        vm.terminal,
        text,
        runId: vm.agent.runId,
      ),
      press: (key, _) => vm.backend.pressKeys(
        vm.machineId,
        vm.terminal,
        [key],
        runId: vm.agent.runId,
      ),
```

The `stop:` callbacks there are `vm.stop`, already covered. `vm.agent` is read inside the
closure, so it is the run at the tap. Do not hoist it into a variable outside the closure.

### agent_screen_page.dart

In `build`, today:

```dart
        send: (text, hash) => backend.send(id, t, text, screenHash: hash),
        press: (key, hash) => backend.pressKeys(id, t, [key], screenHash: hash),
        stop: () => backend.interrupt(id, t),
```

becomes (read `_item` inside each closure: it follows the live agent):

```dart
        send: (text, hash) => backend.send(
          id,
          t,
          text,
          screenHash: hash,
          runId: _item.agent.runId,
        ),
        press: (key, hash) => backend.pressKeys(
          id,
          t,
          [key],
          screenHash: hash,
          runId: _item.agent.runId,
        ),
        stop: () => backend.interrupt(id, t, runId: _item.agent.runId),
```

## Tests (app/test/chat_view_model_test.dart)

Add imports if missing: `dart:typed_data` and
`package:pocket_herdr/data/models/model_choice.dart`.

Add these top-level helpers after `make(...)` (plan 07 reuses `_Feed` and `_withRun` and extends
`_live`; keep the names). Give `_live` no optional parameters: an optional parameter of a
private function that no call passes is an analyzer warning (`unused_element_parameter`).

```dart
/// A source whose list the test pushes: the first list, then every push.
class _Feed extends FakeSource {
  _Feed(super.list);
  final ctrl = StreamController<List<MachineAgent>>.broadcast();

  @override
  Stream<List<MachineAgent>> get agents async* {
    yield list;
    yield* ctrl.stream;
  }
}

Agent _withRun(Agent a, String? run) =>
    Agent.fromJson({...a.toJson(), 'run_id': ?run});

Future<(ChatViewModel, FakeBackend, _Feed)> _live(Agent a) async {
  final backend = FakeBackend();
  final item = onMachine('m1', a);
  final feed = _Feed([item]);
  final vm = ChatViewModel(
    backend: backend,
    source: feed,
    initial: item,
    toasts: Toasts(),
  )..start();
  await settle();
  return (vm, backend, feed);
}
```

`MachineAgent` comes from `package:pocket_herdr/data/repositories/agents_repository.dart`; add
that import if the file lacks it.

Add these tests at the end of `main()`:

```dart
  test('each_tapped_action_names_the_run_on_screen_at_the_tap', () async {
    final (vm, backend, feed) = await _live(
      _withRun(agent('t1', phase: Phase.working), 'p1-1'),
    );
    backend.modelList = const [ModelChoice(id: 'x', label: 'X')];
    await vm.stop();
    await vm.press(['esc']);
    await vm.setModel(const ModelChoice(id: 'x', label: 'X'));
    await vm.attach(Uint8List.fromList([1]), 'a.png');
    expect(await vm.end(), isTrue);
    expect(backend.runs, [
      ('interrupt', 'p1-1'),
      ('pressKeys', 'p1-1'),
      ('setModel', 'p1-1'),
      ('put', 'p1-1'),
      ('end', 'p1-1'),
    ]);
    feed.ctrl.add([
      onMachine('m1', _withRun(agent('t1', phase: Phase.working), 'p2-2')),
    ]);
    await settle();
    backend.runs.clear();
    await vm.stop();
    expect(backend.runs, [('interrupt', 'p2-2')]);
  });

  test('a_retry_goes_to_the_run_it_was_typed_for', () async {
    final (vm, backend, feed) = await _live(_withRun(agent('t1'), 'p1-1'));
    backend.sendError = const Unconfirmed();
    vm.draft = 'hi';
    await vm.send();
    expect(vm.outbox.single.runId, 'p1-1');
    feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
    await settle();
    backend.sendError = null;
    await vm.resend(vm.outbox.single.id);
    expect(backend.runs, [('send', 'p1-1'), ('send', 'p1-1')]);
  });

  test('a_message_to_an_agent_without_a_run_names_none', () async {
    final (vm, backend, _, _) = await make();
    vm.draft = 'hi';
    await vm.send();
    expect(backend.runs, [('send', null)]);
  });

  test('a_replaced_agent_refuses_a_send_and_gives_the_text_back', () async {
    final (vm, backend, _, toasts) = await make();
    backend.sendError = const AgentChanged();
    vm.draft = 'do the thing';
    await vm.send();
    expect(toasts.message, 'Not sent: A new agent started here');
    expect(vm.draft, 'do the thing');
    expect(vm.outbox, isEmpty);
    expect(backend.runs, hasLength(1), reason: 'never retried by itself');
  });

  test('a_replaced_agent_says_so_on_keys', () async {
    final (vm, backend, _, toasts) = await make();
    backend.pressError = const AgentChanged();
    await vm.press(['esc']);
    expect(toasts.message, 'Not pressed: A new agent started here');
  });
```

Expected before the code change: the file does not compile (`vm.outbox.single.runId` and
`runId:` on the backend calls do not exist in the view model yet). After the change all pass.
The last two tests fail if `reasonOf` lacks the `AgentChanged` arm (it would say
`the connection failed`).

## Steps

- [x] 1. Add the helpers and the five tests. Run; it must fail to compile (no `Outgoing.runId`).
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/chat_view_model_test.dart) || echo "fails as expected"
  ```
- [x] 2. Change `chat_view_model.dart` (`Outgoing`, `reasonOf`, the eight calls of the table).
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/chat_view_model_test.dart)
  ```
- [x] 3. Change `chat_screen.dart` (4 calls) and `agent_screen_page.dart` (3 calls).
  ```sh
  test "$(grep -c 'runId: vm.agent.runId' app/lib/ui/chat/chat_screen.dart)" -eq 4 && test "$(grep -c 'runId: _item.agent.runId' app/lib/ui/chat/agent_screen_page.dart)" -eq 3 && echo ok
  ```
- [x] 4. Run every chat test; all must pass.
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/chat_view_model_test.dart test/chat_screen_test.dart test/chat_view_models_test.dart test/agent_screen_test.dart test/model_sheet_test.dart test/subagent_test.dart test/keys_test.dart)
  ```
- [x] 5. Format, then analyze. Fix analyzer issues in the code; never add `// ignore:`.
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && dart format lib/ui/chat/chat_view_model.dart lib/ui/chat/chat_screen.dart lib/ui/chat/agent_screen_page.dart test/chat_view_model_test.dart)
  (cd app && flutter analyze lib/ui/chat/chat_view_model.dart lib/ui/chat/chat_screen.dart lib/ui/chat/agent_screen_page.dart test/chat_view_model_test.dart)
  ```

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
grep -q 'final String? runId;' app/lib/ui/chat/chat_view_model.dart
grep -q "AgentChanged() => 'A new agent started here'" app/lib/ui/chat/chat_view_model.dart
test "$(grep -c 'runId: out.runId' app/lib/ui/chat/chat_view_model.dart)" -eq 2
test "$(grep -c 'runId: agent.runId' app/lib/ui/chat/chat_view_model.dart)" -eq 6
test "$(grep -c 'runId: vm.agent.runId' app/lib/ui/chat/chat_screen.dart)" -eq 4
test "$(grep -c 'runId: _item.agent.runId' app/lib/ui/chat/agent_screen_page.dart)" -eq 3
! grep -n '// ignore' app/lib/ui/chat/chat_view_model.dart app/lib/ui/chat/chat_screen.dart app/lib/ui/chat/agent_screen_page.dart
FILES="lib/ui/chat/chat_view_model.dart lib/ui/chat/chat_screen.dart lib/ui/chat/agent_screen_page.dart test/chat_view_model_test.dart"
(cd app && dart format --output=none --set-exit-if-changed $FILES)
(cd app && flutter analyze $FILES)
(cd app && flutter test test/chat_view_model_test.dart test/chat_screen_test.dart test/chat_view_models_test.dart test/agent_screen_test.dart test/model_sheet_test.dart test/subagent_test.dart test/keys_test.dart)
echo "plan 06b done"
```
