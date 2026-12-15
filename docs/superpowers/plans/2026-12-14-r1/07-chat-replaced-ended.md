# 07 · An open chat notices a replaced or ended agent

Release plan §2 "Replacement in an open chat" and "An agent that ended in an open chat".
Names from `00-contracts.md`. Drafts keep working exactly as today (the typed text stays in the
composer and is saved through the existing `Drafts` calls); stamping and restoring drafts is
plan 09, not this one.

**Scope:**
- `app/lib/ui/chat/chat_view_model.dart`
- `app/lib/ui/chat/chat_screen.dart`
- `app/test/chat_view_model_test.dart`
- `app/test/chat_screen_test.dart`
- `docs/TODO.md` (remove one line)

Do not touch anything else. Do not commit.

## Prerequisites

Plan 06b must be done (and with it 02, 05, 06a):

```sh
grep -q 'runId: out.runId' app/lib/ui/chat/chat_view_model.dart && grep -q 'class _Feed extends FakeSource' app/test/chat_view_model_test.dart && grep -q 'Agent _withRun' app/test/chat_view_model_test.dart && echo ready
```

It must print `ready`; otherwise stop.

Verified on the current code (before this plan): a list showing another run at the address
lets the waiting first message go to the new agent, and a list without the terminal changes
nothing (the composer stays live). The tests below fail for exactly these reasons today.

## Words

- Ended: `This agent has ended`
- Replaced: `A new agent started here`

## Rules

The agent feed listener in `start()` handles each list in this order.

1. Find `now`, this address's entry (`machineId` and `terminal` equal) in the list.
2. **No entry.** If the list is fresh for this machine, the agent has ended (rule 6). Fresh
   means: some entry of this machine in the list is not stale, OR the list has no entry of this
   machine at all and the last entry this chat saw (`_item`) was not stale. Otherwise change
   nothing.
3. **A stale entry.** Update `_item` and notify, as today. Never decide ended or replaced from a
   stale entry, whatever its run.
4. **A live entry.** FIRST compare runs (`_run` is the run the chat is bound to, set from
   `initial.agent.runId` in the constructor):
   - `_run` is null or the entry's `runId` is null: adopt it (`_run ??= runId`), not ended.
   - same run: not ended (an agent seen gone and back with its run is alive again).
   - another run and the entry's kind is `AgentKind.shell`: ended (rule 6); `_run` becomes the
     new run.
   - another run and any other kind: replaced (rule 5); `_run` becomes the new run.
   THEN update `_item`, notify, and run the existing "send the waiting first message when idle"
   check. Why this order: a replacement clears the waiting first message, so it can never go
   to the new agent.
5. **Replaced.** `_replaced = true`, `_ended = false`, refuse waiting messages with
   `A new agent started here` (rule 7). The composer stays usable (it now types to the new
   agent). The notice clears on the person's next `send()`.
6. **Ended.** `_ended = true`, `_replaced = false`, refuse waiting messages with
   `This agent has ended` (rule 7), `_drafts?.save()` (the typed text stays in the composer and
   is saved as today), notify. `canSend` is false while ended; the composer is disabled and
   shows the line `This agent has ended`.
7. **Refusing waiting messages.** `_sendWhenReady = null`; every outbox message whose state is
   `sending` or `queued` becomes `refused` with that reason. `unsure` and already `refused`
   messages are left as they are. Their text comes back through the existing `takeBack`
   (unchanged).
8. A send or retry whose reply arrives after its message was refused by rule 7 leaves it
   `refused`: `_arrived`, `_failed` and the `catch` in `resend` return early / do nothing when
   `out.state == OutgoingState.refused`.
9. After handling a list, as today: `if (_paused && _sendWhenReady == null)` cancel the feed
   subscription. This now also runs after rule 2.

Known limit (write nothing for it): a machine that reconnects with no agents at all, while the
chat last saw its agent stale, is not detected as ended (rule 2 cannot tell that list is fresh).
pocketd still refuses any write with `AGENT_CHANGED`.

## Code (chat_view_model.dart)

### Constructor

Today:

```dart
  }) : _item = initial,
       _sendWhenReady = sendWhenReady,
       _drafts = drafts {
```

becomes:

```dart
  }) : _item = initial,
       _run = initial.agent.runId,
       _sendWhenReady = sendWhenReady,
       _drafts = drafts {
```

### New members, right after `String? _sendWhenReady;`

```dart
  /// The run this chat is bound to: the agent's at open, then each agent that replaced it.
  String? _run;

  bool _ended = false;
  bool _replaced = false;

  static const endedText = 'This agent has ended';
  static const replacedText = 'A new agent started here';

  /// The agent at this address is gone, or only a shell is left: nothing can be sent.
  bool get ended => _ended;

  /// The line about the agent itself, above the composer; null when there is nothing to say.
  String? get agentNotice =>
      _ended ? endedText : (_replaced ? replacedText : null);

  /// A live list without this terminal: another agent of this machine is live in it, or it
  /// has none of this machine's and the chat last saw its agent live.
  bool _freshWithout(List<MachineAgent> all) {
    final mine = all.where((a) => a.machineId == machineId);
    return mine.any((a) => !a.stale) || (mine.isEmpty && !_item.stale);
  }

  /// A live entry for this address: the same run, a first run, another agent, or a shell
  /// left behind.
  void _follow(Agent now) {
    final run = now.runId;
    if (run == null || _run == null || run == _run) {
      _run ??= run;
      _ended = false;
      return;
    }
    _run = run;
    if (now.kind == AgentKind.shell) {
      _agentEnded();
      return;
    }
    _ended = false;
    _replaced = true;
    _refuseWaiting(replacedText);
  }

  void _agentEnded() {
    _ended = true;
    _replaced = false;
    _refuseWaiting(endedText);
    _drafts?.save();
    notifyListeners();
  }

  /// Nothing waiting goes to an agent that is not the one it was meant for.
  void _refuseWaiting(String reason) {
    _sendWhenReady = null;
    for (final o in outbox) {
      if (o.state == OutgoingState.sending || o.state == OutgoingState.queued) {
        o.state = OutgoingState.refused;
        o.reason = reason;
      }
    }
  }
```

### The listener in `start()`

Today:

```dart
    _agents = source.agents.listen((all) {
      final now = all.where(
        (a) => a.machineId == machineId && a.agent.terminal == terminal,
      );
      if (now.isNotEmpty) {
        _item = now.first;
        notifyListeners();
        if (_sendWhenReady != null &&
            agent.phase == Phase.idle &&
            !_item.stale &&
            !sending) {
          unawaited(send());
        }
        // Left while a first message waited: nothing more to watch once it went.
        if (_paused && _sendWhenReady == null) unawaited(_agents?.cancel());
      }
    });
```

becomes:

```dart
    _agents = source.agents.listen((all) {
      final now = all
          .where((a) => a.machineId == machineId && a.agent.terminal == terminal)
          .firstOrNull;
      if (now == null) {
        if (_freshWithout(all)) _agentEnded();
      } else {
        // First: a replaced or ended agent drops the waiting first message.
        if (!now.stale) _follow(now.agent);
        _item = now;
        notifyListeners();
        if (_sendWhenReady != null &&
            agent.phase == Phase.idle &&
            !_item.stale &&
            !sending) {
          unawaited(send());
        }
      }
      // Left while a first message waited: nothing more to watch once it went.
      if (_paused && _sendWhenReady == null) unawaited(_agents?.cancel());
    });
```

### `canSend`

```dart
  bool get canSend =>
      !_ended &&
      !sending &&
      !attachments.any((a) => a.uploading) &&
      (draft.trim().isNotEmpty || attachments.isNotEmpty);
```

### `send()`

Right after its first statement `_sendWhenReady = null;` add `_replaced = false;`.

### Rule 8 guards

- First line of `_arrived(Outgoing out, SendResult r)`:
  `if (out.state == OutgoingState.refused) return;`
- First line of `_failed(Outgoing out, Object e)`: the same line.
- In `resend`, the `on Object catch (e)` block becomes:

```dart
    } on Object catch (e) {
      // Refused meanwhile (its agent was replaced or ended): it stays refused.
      if (out.state != OutgoingState.refused) {
        // The first try may have landed: a retry is never given back to the box.
        out.state = OutgoingState.unsure;
        // Said under the message itself, with its actions: no toast on top.
        out.reason = e is Unconfirmed ? e.message : reasonOf(e);
      }
    }
```

## Code (chat_screen.dart)

In `class _Chat`, `build`, right before `Composer(`, add:

```dart
        if (vm.agentNotice case final notice?)
          Padding(
            key: const Key('agent-notice'),
            padding: const EdgeInsets.fromLTRB(
              Tk.s16 + Tk.s4,
              Tk.s4,
              Tk.s16,
              0,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                notice,
                style: TextStyle(color: Tk.muted, fontSize: 13),
              ),
            ),
          ),
```

In that `Composer(...)` add `enabled: !vm.ended,` and make both attach paths off while ended:

```dart
          onPaste: vm.item.stale || vm.ended
              ? null
              : (p) => vm.attach(p.$1, p.$2),
          onAttach: vm.item.stale || vm.ended
              ? null
              : () async { ... unchanged ... },
```

## Tests

### app/test/chat_view_model_test.dart

1. Extend the `_live` helper from plan 06b to take the first message and other agents (replace
   the whole function):

```dart
Future<(ChatViewModel, FakeBackend, _Feed)> _live(
  Agent a, {
  String? sendWhenReady,
  List<MachineAgent> others = const [],
}) async {
  final backend = FakeBackend();
  final item = onMachine('m1', a);
  final feed = _Feed([item, ...others]);
  final vm = ChatViewModel(
    backend: backend,
    source: feed,
    initial: item,
    toasts: Toasts(),
    sendWhenReady: sendWhenReady,
  )..start();
  await settle();
  return (vm, backend, feed);
}
```

2. Add these tests at the end of `main()`:

```dart
  group('another agent at the address', () {
    test('replacement_with_a_queued_first_message_sends_nothing_and_keeps_the_text', () async {
      final (vm, backend, feed) = await _live(
        _withRun(agent('t1', phase: Phase.needsYou), 'p1-1'),
        sendWhenReady: 'fix the build',
      );
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
      await settle();
      expect(backend.runs, isEmpty, reason: 'nothing was even tried');
      expect(vm.draft, 'fix the build');
      expect(vm.agentNotice, 'A new agent started here');
      expect(vm.ended, isFalse);
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
      await settle();
      expect(backend.runs, isEmpty, reason: 'it now waits for a tap');
    });

    test('the_same_run_after_a_reconnect_still_sends', () async {
      final a = _withRun(agent('t1', phase: Phase.needsYou), 'p1-1');
      final (vm, backend, feed) = await _live(a, sendWhenReady: 'fix the build');
      feed.ctrl.add([onMachine('m1', a, stale: true)]);
      await settle();
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p1-1'))]);
      await settle();
      expect(backend.sent, ['fix the build']);
      expect(backend.runs, [('send', 'p1-1')]);
      expect(vm.agentNotice, isNull);
    });

    test('queued_and_sending_messages_are_refused_and_can_be_taken_back', () async {
      final (vm, backend, feed) = await _live(_withRun(agent('t1'), 'p1-1'));
      backend.sendResult = const SendResult(SendOutcome.queued);
      vm.draft = 'one';
      await vm.send();
      expect(vm.outbox.single.state, OutgoingState.queued);
      backend.sendGate = Completer<void>();
      vm.draft = 'two';
      final second = vm.send();
      await settle();
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
      await settle();
      expect(vm.outbox.map((o) => o.state), [
        OutgoingState.refused,
        OutgoingState.refused,
      ]);
      expect(vm.outbox.map((o) => o.reason), [
        'A new agent started here',
        'A new agent started here',
      ]);
      backend.sendGate!.complete();
      await second;
      expect(
        vm.outbox.last.state,
        OutgoingState.refused,
        reason: 'a late "queued" reply does not undo it',
      );
      expect(vm.draft, isEmpty);
      vm.takeBack(vm.outbox.first.id);
      expect(vm.draft, 'one');
    });

    test('an_unsure_message_stays_unsure', () async {
      final (vm, backend, feed) = await _live(_withRun(agent('t1'), 'p1-1'));
      backend.sendError = const Unconfirmed();
      vm.draft = 'hi';
      await vm.send();
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
      await settle();
      expect(vm.outbox.single.state, OutgoingState.unsure);
    });

    test('a_chat_opened_without_a_run_takes_the_first_it_sees', () async {
      final (vm, _, feed) = await _live(agent('t1'));
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p1-1'))]);
      await settle();
      expect(vm.agentNotice, isNull);
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
      await settle();
      expect(vm.agentNotice, 'A new agent started here');
    });

    test('the_next_send_clears_the_notice', () async {
      final (vm, _, feed) = await _live(_withRun(agent('t1'), 'p1-1'));
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
      await settle();
      vm.draft = 'hello new agent';
      await vm.send();
      expect(vm.agentNotice, isNull);
    });

    test('a_stale_entry_with_another_run_changes_nothing', () async {
      final (vm, _, feed) = await _live(_withRun(agent('t1'), 'p1-1'));
      feed.ctrl.add([
        onMachine('m1', _withRun(agent('t1'), 'p9-9'), stale: true),
      ]);
      await settle();
      expect(vm.agentNotice, isNull);
    });
  });

  group('an agent that ended', () {
    test('gone_from_a_fresh_list_has_ended_and_keeps_the_text', () async {
      final other = onMachine('m1', agent('t2'));
      final (vm, backend, feed) = await _live(
        _withRun(agent('t1'), 'p1-1'),
        others: [other],
      );
      vm.edit('half typed');
      feed.ctrl.add([other]);
      await settle();
      expect(vm.ended, isTrue);
      expect(vm.agentNotice, 'This agent has ended');
      expect(vm.draft, 'half typed');
      expect(vm.canSend, isFalse);
      await vm.send();
      expect(backend.runs, isEmpty);
      expect(vm.draft, 'half typed');
    });

    test('the_last_agent_of_a_machine_ending_has_ended_and_coming_back_is_not', () async {
      final a = _withRun(agent('t1'), 'p1-1');
      final (vm, _, feed) = await _live(a);
      feed.ctrl.add([]);
      await settle();
      expect(vm.ended, isTrue);
      feed.ctrl.add([onMachine('m1', a)]);
      await settle();
      expect(vm.ended, isFalse);
      expect(vm.agentNotice, isNull);
    });

    test('a_shell_left_behind_means_ended', () async {
      final (vm, _, feed) = await _live(_withRun(agent('t1'), 'p1-1'));
      feed.ctrl.add([
        onMachine('m1', _withRun(agent('t1', kind: AgentKind.shell), 't5')),
      ]);
      await settle();
      expect(vm.ended, isTrue);
      expect(vm.agentNotice, 'This agent has ended');
    });

    test('a_stale_list_changes_nothing', () async {
      final a = _withRun(agent('t1'), 'p1-1');
      final (vm, _, feed) = await _live(a, others: [onMachine('m1', agent('t2'))]);
      vm.edit('half typed');
      feed.ctrl.add([onMachine('m1', agent('t2'), stale: true)]);
      await settle();
      expect(vm.ended, isFalse);
      feed.ctrl.add([onMachine('m1', a, stale: true)]);
      await settle();
      feed.ctrl.add([]);
      await settle();
      expect(vm.ended, isFalse, reason: 'last seen stale: an empty list proves nothing');
      expect(vm.agentNotice, isNull);
      expect(vm.canSend, isTrue);
    });

    test('a_waiting_first_message_is_dropped_but_its_text_stays', () async {
      final (vm, backend, feed) = await _live(
        _withRun(agent('t1', phase: Phase.needsYou), 'p1-1'),
        sendWhenReady: 'fix the build',
      );
      feed.ctrl.add([]);
      await settle();
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p1-1'))]);
      await settle();
      expect(backend.runs, isEmpty, reason: 'ended once: it waits for a tap');
      expect(vm.draft, 'fix the build');
    });
  });
```

`SendResult` and `SendOutcome` come from `pocketd_client.dart` (already imported). `AgentKind`
comes from `wire/agent.dart` (already imported).

### app/test/chat_screen_test.dart

Add a top-level helper after `class _Live`:

```dart
Agent _withRun(Agent a, String run) =>
    Agent.fromJson({...a.toJson(), 'run_id': run});
```

Add these tests at the end of `main()` (they use the existing `open(...)` and `_Live`):

```dart
  testWidgets('an_ended_agent_disables_the_composer_and_keeps_the_text', (
    tester,
  ) async {
    final a = _withRun(agent('t1'), 'p1-1');
    final live = _Live([onMachine('m1', a)]);
    final (vm, _) = await open(
      tester,
      a: a,
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
      source: live,
    );
    await tester.enterText(find.byKey(const Key('composer')), 'half typed');
    await tester.pump();
    live.ctrl.add([onMachine('m1', agent('t2'))]);
    await tester.pump();
    await tester.pump();
    expect(find.text('This agent has ended'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('composer'))).enabled,
      isFalse,
    );
    expect(vm.draft, 'half typed');
    expect(find.byKey(const Key('attach')), findsNothing);
  });

  testWidgets('a_replaced_agent_says_so_and_keeps_the_composer', (
    tester,
  ) async {
    final a = _withRun(agent('t1'), 'p1-1');
    final live = _Live([onMachine('m1', a)]);
    await open(
      tester,
      a: a,
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
      source: live,
    );
    live.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
    await tester.pump();
    await tester.pump();
    expect(find.text('A new agent started here'), findsOneWidget);
    expect(find.text('This agent has ended'), findsNothing);
    expect(
      tester.widget<TextField>(find.byKey(const Key('composer'))).enabled,
      isTrue,
    );
  });

  testWidgets('a_stale_list_leaves_the_composer_live', (tester) async {
    final a = _withRun(agent('t1'), 'p1-1');
    final live = _Live([onMachine('m1', a)]);
    await open(
      tester,
      a: a,
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
      source: live,
    );
    live.ctrl.add([onMachine('m1', agent('t2'), stale: true)]);
    await tester.pump();
    await tester.pump();
    expect(find.text('This agent has ended'), findsNothing);
    expect(find.byKey(const Key('agent-notice')), findsNothing);
    expect(
      tester.widget<TextField>(find.byKey(const Key('composer'))).enabled,
      isTrue,
    );
  });
```

Before the change the attach button (`Key('attach')`) shows for a live agent; while ended it
must be gone.

## Steps

- [x] 1. Extend `_live` and add the view model tests. Run; most new tests must FAIL (no
  `ended`/`agentNotice` getters: a compile error is the expected failure).
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/chat_view_model_test.dart) || echo "fails as expected"
  ```
- [x] 2. Make the view model changes (constructor, new members, listener, `canSend`, `send`,
  rule 8 guards). Run the view model tests; all must pass.
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/chat_view_model_test.dart test/chat_view_models_test.dart)
  ```
- [x] 3. Add the screen tests. Run; the first two must fail (no notice line, composer enabled).
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/chat_screen_test.dart) || echo "fails as expected"
  ```
- [x] 4. Make the `chat_screen.dart` change. Run; all must pass.
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/chat_screen_test.dart)
  ```
- [x] 5. In `docs/TODO.md`, section `## 5. Known gaps`, delete exactly this one line and nothing
  else:
  `- An exited agent's open chat keeps a live composer and says nothing.`
  ```sh
  ! grep -q "An exited agent's open chat keeps a live composer" docs/TODO.md && echo ok
  ```
- [x] 6. Format, then analyze. Fix analyzer issues in the code; never add `// ignore:`.
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && dart format lib/ui/chat/chat_view_model.dart lib/ui/chat/chat_screen.dart test/chat_view_model_test.dart test/chat_screen_test.dart)
  (cd app && flutter analyze lib/ui/chat/chat_view_model.dart lib/ui/chat/chat_screen.dart test/chat_view_model_test.dart test/chat_screen_test.dart)
  ```

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
grep -q "static const endedText = 'This agent has ended';" app/lib/ui/chat/chat_view_model.dart
grep -q "static const replacedText = 'A new agent started here';" app/lib/ui/chat/chat_view_model.dart
grep -q '_run = initial.agent.runId' app/lib/ui/chat/chat_view_model.dart
grep -q 'bool _freshWithout' app/lib/ui/chat/chat_view_model.dart
test "$(grep -c 'if (out.state == OutgoingState.refused) return;' app/lib/ui/chat/chat_view_model.dart)" -eq 2
grep -q 'enabled: !vm.ended' app/lib/ui/chat/chat_screen.dart
grep -q "Key('agent-notice')" app/lib/ui/chat/chat_screen.dart
! grep -q "An exited agent's open chat keeps a live composer" docs/TODO.md
! grep -n '// ignore' app/lib/ui/chat/chat_view_model.dart app/lib/ui/chat/chat_screen.dart
FILES="lib/ui/chat/chat_view_model.dart lib/ui/chat/chat_screen.dart test/chat_view_model_test.dart test/chat_screen_test.dart"
(cd app && dart format --output=none --set-exit-if-changed $FILES)
(cd app && flutter analyze $FILES)
(cd app && flutter test test/chat_view_model_test.dart test/chat_screen_test.dart test/chat_view_models_test.dart test/agent_screen_test.dart test/new_agent_test.dart)
echo "plan 07 done"
```
