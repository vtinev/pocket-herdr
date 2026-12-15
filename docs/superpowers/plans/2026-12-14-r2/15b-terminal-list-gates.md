# 15b. Terminal, keys and the list card: unavailable stays, dimmed, with the reason

**Scope:** `app/lib/ui/chat/widgets/terminal_pane.dart`, `app/lib/ui/chat/agent_screen_page.dart`,
`app/lib/ui/chat/chat_screen.dart`, `app/lib/ui/home/agent_card.dart`,
`app/lib/ui/home/home_view_model.dart`, `app/test/capability_gates_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §B, third checkbox, app part, second half:
the terminal screen view (`AgentScreenPage`, the chat's plain-terminal and no-chat views),
its keys and typed line, and answering from the list (one card, and "Allow all"), for an agent
whose backend does not offer `send`, `keys` or `answer`. herdr-core agents are unchanged.

**Prerequisites:** plan 15a is done. Proof (must print `ok`):

```sh
grep -q "Key('menu-end')" app/lib/ui/chat/chat_screen.dart && grep -q 'Agent onTmux(Agent a' app/test/capability_gates_test.dart && echo ok
```

## Behaviour (rules)

1. `TerminalPane` gains `String? sendOff` and `String? keysOff` (pocketd's reasons; `null` =
   allowed). The screen is still read (screen is a separate capability, granted on tmux).
   - typing (composer) needs the link as today AND `sendOff == null`;
   - keys (the whole `KeyRow`, Enter included) need the link as today AND `keysOff == null`;
   - the muted line under the screen: offline wins (unchanged text); else the off reasons,
     each distinct one once, joined by a space; else the existing "Waiting for the screen" line.
2. Every `TerminalPane` built from an agent passes `sendOff: <agent>.whyNot('send')` and
   `keysOff: <agent>.whyNot('keys')`: the chat's no-chat view, the chat's `_Shell`, and
   `AgentScreenPage`.
3. `AgentCard`'s `AskCard`: `enabled` also needs `a.can('answer')`; `refusal` is
   `refusal ?? a.whyNot('answer')`.
4. "Allow all": an ask whose agent cannot `answer` is never allowable; it is listed held, and
   `bulkNote` gives `whyNot('answer')` first.

The 6 new tests were run against exactly this code on 2026-12-15 and pass (5 of them fail
without it; `a_herdr_core_screen_is_unchanged` passes both ways, as it should), as does the
whole suite.

## Steps

- [ ] 1. **Add the failing tests.** In `app/test/capability_gates_test.dart`:
  - replace `import 'package:pocket_herdr/ui/chat/chat_screen.dart';` with

```dart
import 'package:pocket_herdr/ui/chat/agent_screen_page.dart';
import 'package:pocket_herdr/ui/chat/chat_screen.dart';
```

  - replace `import 'package:pocket_herdr/ui/chat/chat_view_model.dart';` with

```dart
import 'package:pocket_herdr/ui/chat/chat_view_model.dart';
import 'package:pocket_herdr/ui/home/agent_card.dart';
import 'package:pocket_herdr/ui/home/home_view_model.dart';
```

  - the file ends with the group `'chat screen'`, i.e. with `    });\n  });\n}` (its last test
    `the_terminal_button_needs_screen`). Insert this between that group's closing `  });` and
    the final `}`:

```dart

  group('terminal and list', () {
    Future<FakeBackend> openScreen(WidgetTester tester, Agent a) async {
      tester.view.physicalSize = const Size(411, 891);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final backend = FakeBackend()..screenText = r'me@box:~$ ';
      final item = onMachine('m1', a);
      await tester.pumpWidget(
        MaterialApp(
          theme: PocketTheme.current(),
          home: AgentScreenPage(
            backend: backend,
            source: FakeSource([item]),
            item: item,
            toasts: Toasts(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      return backend;
    }

    bool tappable(WidgetTester tester, String key) =>
        tester
            .widget<InkWell>(
              find.descendant(
                of: find.byKey(Key(key)),
                matching: find.byType(InkWell),
              ),
            )
            .onTap !=
        null;

    bool composerOn(WidgetTester tester) =>
        tester.widget<TextField>(find.byKey(const Key('composer'))).enabled ??
        true;

    testWidgets('a_read_only_pane_shows_its_screen_with_keys_and_typing_off', (
      tester,
    ) async {
      final backend = await openScreen(tester, onTmux(agent('tmux-7')));
      expect(backend.screenSubs, 1, reason: 'the screen is still read');
      expect(composerOn(tester), isFalse);
      expect(tappable(tester, 'key-esc'), isFalse);
      expect(tappable(tester, 'key-enter'), isFalse);
      expect(find.text(tmuxReason), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('keys_without_send_keep_the_keys_on', (tester) async {
      await openScreen(
        tester,
        onTmux(agent('tmux-7'), grants: {'screen', 'history', 'keys'}),
      );
      expect(composerOn(tester), isFalse);
      expect(tappable(tester, 'key-esc'), isTrue);
      expect(tappable(tester, 'key-enter'), isTrue);
      expect(find.text(tmuxReason), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a_herdr_core_screen_is_unchanged', (tester) async {
      await openScreen(tester, agent('t1'));
      expect(composerOn(tester), isTrue);
      expect(tappable(tester, 'key-esc'), isTrue);
      expect(find.text(tmuxReason), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a_tmux_shell_in_the_chat_is_read_only_with_the_reason', (
      tester,
    ) async {
      await openChat(
        tester,
        onTmux(agent('tmux-3', kind: AgentKind.shell, hasChat: false)),
      );
      await tester.pump();
      expect(composerOn(tester), isFalse);
      expect(tappable(tester, 'key-esc'), isFalse);
      expect(find.text(tmuxReason), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the_list_card_shows_why_it_cannot_answer', (tester) async {
      final item = onMachine(
        'm1',
        onTmux(agent('tmux-7', phase: Phase.needsYou, ask: ask())),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: PocketTheme.current(),
          home: Scaffold(
            body: AgentCard(
              item: item,
              now: DateTime(2026, 12, 9),
              onOpen: () {},
              ask: item.agent.ask,
              answering: false,
              onAnswer: (_) {},
            ),
          ),
        ),
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('ask-refusal'))).data,
        tmuxReason,
      );
      final yes = tester.widget<ButtonStyleButton>(
        find.ancestor(
          of: find.text('Yes'),
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
      );
      expect(yes.onPressed, isNull);
    });

    test('bulk_never_allows_what_it_cannot_answer_and_says_why', () async {
      final hc = onMachine(
        'm1',
        agent('t1', phase: Phase.needsYou, ask: ask()),
      );
      final tmux = onMachine(
        'm1',
        onTmux(agent('tmux-7', phase: Phase.needsYou, ask: ask())),
      );
      final m = HomeViewModel(
        source: sourceOf([hc, tmux]),
        prefs: MemoryPrefs(),
        toasts: Toasts(),
      );
      await m.load();
      await Future<void>.delayed(Duration.zero);
      expect(m.bulkAllowable.map((a) => a.agent.terminal), ['t1']);
      expect(m.bulkHeld.map((a) => a.agent.terminal), ['tmux-7']);
      expect(m.bulkNote(m.bulkHeld.single), tmuxReason);
    });
  });
```

  Check: the new group fails (5 of its 6 tests):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/capability_gates_test.dart --plain-name 'terminal and list') ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **The terminal pane.** In `app/lib/ui/chat/widgets/terminal_pane.dart`:
  - in the constructor replace `    this.offlineReason,\n    this.guarded = true,` with

```dart
    this.offlineReason,
    this.sendOff,
    this.keysOff,
    this.guarded = true,
```

  - replace `  final String? offlineReason;\n  final bool guarded;` with

```dart
  final String? offlineReason;

  /// Why the agent's backend takes no typed line; `null` when it does.
  final String? sendOff;

  /// Why the agent's backend takes no keys; `null` when it does.
  final String? keysOff;
  final bool guarded;
```

  - in `build` replace

```dart
    final canType = widget.guarded ? live : !widget.stale;
    final why = widget.stale
        ? '${widget.offlineReason ?? 'Offline'}. Typing is off until the screen is live.'
        : (_fresh
```

    with

```dart
    final reachable = widget.guarded ? live : !widget.stale;
    final canType = reachable && widget.sendOff == null;
    final canPress = reachable && widget.keysOff == null;
    // What the backend does not offer, each reason once.
    final off = {widget.sendOff, widget.keysOff}.nonNulls.join(' ');
    final why = widget.stale
        ? '${widget.offlineReason ?? 'Offline'}. Typing is off until the screen is live.'
        : off.isNotEmpty
        ? off
        : (_fresh
```

    (the two lines after it, `? null` and the "Waiting for the screen" text, stay.)
  - replace `        KeyRow(onPress: _press, enabled: canType, enterEnabled: live),` with

```dart
        KeyRow(
          onPress: _press,
          enabled: canPress,
          enterEnabled: live && widget.keysOff == null,
        ),
```

  Check: `grep -c 'widget.keysOff == null' app/lib/ui/chat/widgets/terminal_pane.dart` prints `2`.

- [ ] 3. **Pass the reasons.**
  - In `app/lib/ui/chat/agent_screen_page.dart` replace

```dart
        stale: _item.stale,
        offlineReason: _item.offlineReason,
```

    with

```dart
        stale: _item.stale,
        offlineReason: _item.offlineReason,
        sendOff: _item.agent.whyNot('send'),
        keysOff: _item.agent.whyNot('keys'),
```

  - In `app/lib/ui/chat/chat_screen.dart` replace

```dart
                                offlineReason: vm.item.offlineReason,
                                note: 'No chat view for this agent yet',
```

    with

```dart
                                offlineReason: vm.item.offlineReason,
                                sendOff: a.whyNot('send'),
                                keysOff: a.whyNot('keys'),
                                note: 'No chat view for this agent yet',
```

    and, in class `_Shell`, replace

```dart
      offlineReason: vm.item.offlineReason,
      guarded: false,
```

    with

```dart
      offlineReason: vm.item.offlineReason,
      sendOff: vm.agent.whyNot('send'),
      keysOff: vm.agent.whyNot('keys'),
      guarded: false,
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/agent_screen_test.dart test/chat_screen_test.dart)
```

  (In `capability_gates_test.dart` the two list tests still fail until step 4.)

- [ ] 4. **The list.**
  - In `app/lib/ui/home/agent_card.dart` replace

```dart
                  enabled: !item.stale && !answering,
                  onChoose: onAnswer,
                  onSubmit: onAnswerMany,
                  refusal: refusal,
```

    with

```dart
                  enabled: !item.stale && !answering && a.can('answer'),
                  onChoose: onAnswer,
                  onSubmit: onAnswerMany,
                  refusal: refusal ?? a.whyNot('answer'),
```

  - In `app/lib/ui/home/home_view_model.dart`, in `_allowable`, replace

```dart
    return ask.risk == Risk.normal &&
        !a.stale &&
```

    with

```dart
    return ask.risk == Risk.normal &&
        !a.stale &&
        a.agent.can('answer') &&
```

    and replace

```dart
  String bulkNote(MachineAgent a) => shown(askFor(a)!) == null
      ? 'Open it to see what it asks'
      : 'Needs a hold, answer it on its own';
```

    with

```dart
  String bulkNote(MachineAgent a) =>
      a.agent.whyNot('answer') ??
      (shown(askFor(a)!) == null
          ? 'Open it to see what it asks'
          : 'Needs a hold, answer it on its own');
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/capability_gates_test.dart test/agent_card_test.dart test/bulk_test.dart test/home_screen_test.dart)
```

- [ ] 5. **Format and analyze.** Run
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/ui/chat/widgets/terminal_pane.dart lib/ui/chat/agent_screen_page.dart lib/ui/chat/chat_screen.dart lib/ui/home/agent_card.dart lib/ui/home/home_view_model.dart test/capability_gates_test.dart)`
  then `(cd app && flutter analyze)`: `No issues found!`. Fix issues in the code; never add
  `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/capability_gates_test.dart)
(cd app && flutter test)
(cd app && dart format --output=none --set-exit-if-changed lib/ui/chat/widgets/terminal_pane.dart lib/ui/chat/agent_screen_page.dart lib/ui/chat/chat_screen.dart lib/ui/home/agent_card.dart lib/ui/home/home_view_model.dart test/capability_gates_test.dart)
(cd app && flutter analyze)
grep -q 'final String? keysOff;' app/lib/ui/chat/widgets/terminal_pane.dart
test "$(grep -c "sendOff: .*whyNot('send')," app/lib/ui/chat/chat_screen.dart)" = 2
grep -q "sendOff: _item.agent.whyNot('send')," app/lib/ui/chat/agent_screen_page.dart
grep -q "refusal: refusal ?? a.whyNot('answer')," app/lib/ui/home/agent_card.dart
grep -q "a.agent.can('answer') &&" app/lib/ui/home/home_view_model.dart
! grep -rn 'ignore:' app/lib/ui/chat/widgets/terminal_pane.dart app/lib/ui/home/home_view_model.dart
echo "plan 15b ok"
```
