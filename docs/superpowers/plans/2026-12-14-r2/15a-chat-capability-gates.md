# 15a. Chat actions an agent's backend does not offer stay, dimmed, with the reason

**Scope:** `app/lib/ui/chat/chat_view_model.dart`, `app/lib/ui/chat/chat_screen.dart`,
`app/test/capability_gates_test.dart` (new).
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §B, third checkbox, app part ("In
chat_screen.dart show read-only reason and disable unsupported actions"). Plan 08a gave `Agent`
`can(name)` and `whyNot(name)`; a herdr-core agent can do everything, so nothing changes for
it. This plan extends the existing pattern (`enabled: !vm.item.stale`, `_menuReason(vm)`): the
same rows and buttons are also dimmed when the agent's backend lacks the capability, with
pocketd's reason. Plan 15b does the terminal pane, the keys and the list card.

**Prerequisites:** plan 08a is done. Proof (must print `ok`):

```sh
grep -q 'bool can(String capability)' app/lib/data/wire/agent.dart && grep -q 'Widget? _menuReason(ChatViewModel vm) =>' app/lib/ui/chat/chat_screen.dart && echo ok
```

## Behaviour (rules)

| Capability | Where | Without it |
|---|---|---|
| `send` | `ChatViewModel.canSend`, the composer (`enabled`, attach, paste) | composer dimmed; `agentNotice` (the line above the composer) is `agent.whyNot('send')` unless the agent ended or was replaced (those texts win) |
| `answer` | the pinned `AskCard` in the chat | choices disabled; `refusal` shows `vm.refusal ?? agent.whyNot('answer')` |
| `interrupt` | `ChatViewModel.canStop` | no Stop button (as for an idle agent) |
| `end` | menu row `Key('menu-end')`, the hold in the End sheet | row dimmed with the reason as subtitle; hold disabled with the reason under it (`Key('end-reason')`) |
| `model` | menu row `Key('menu-model')`, the header's model switch | row dimmed with the reason; header shows the model without the chevron |
| `screen` | the header's Terminal button (`Key('open-screen')`) | button disabled, its tooltip is the reason |
| `history` | `ChatViewModel.loadOlder` | asks for no older page |

An offline machine keeps its existing reason (`offlineReason ?? 'Offline'`), which wins over a
capability reason. The new tests were run against exactly this code on 2026-12-15 and pass
(and all 8 fail without it), as does the whole suite.

## Steps

- [ ] 1. **Add the failing tests.** Create `app/test/capability_gates_test.dart` with exactly:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/data/models/chat_state.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/ui/chat/chat_screen.dart';
import 'package:pocket_herdr/ui/chat/chat_view_model.dart';
import 'package:pocket_herdr/ui/shell/hold_button.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

const tmuxReason = 'Not available for tmux yet';
const modelReason = "Model control isn't available for tmux yet";

/// [a] as pocketd sends a tmux pane: only [grants] are offered, every other one says why.
Agent onTmux(Agent a, {Set<String> grants = const {'screen', 'history'}}) =>
    Agent.fromJson({
      ...a.toJson(),
      'backend': 'tmux',
      'capabilities': grants.toList(),
      'unavailable_reasons': {
        for (final name in Agent.capabilityNames)
          if (!grants.contains(name) && name != 'launch')
            name: name == 'model' ? modelReason : tmuxReason,
      },
    });

ChatViewModel chat(Agent a, FakeBackend backend) {
  final item = onMachine('m1', a);
  return ChatViewModel(
    backend: backend,
    source: FakeSource([item]),
    initial: item,
    toasts: Toasts(),
  )..start();
}

Future<ChatViewModel> openChat(WidgetTester tester, Agent a) async {
  tester.view.physicalSize = const Size(411, 891);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final vm = chat(a, FakeBackend());
  await tester.pumpWidget(
    MaterialApp(
      theme: PocketTheme.current(),
      home: ChatScreen(viewModel: vm),
    ),
  );
  await tester.pump();
  return vm;
}

void main() {
  group('chat view model', () {
    test('an_agent_that_cannot_take_messages_says_why', () {
      final vm = chat(onTmux(agent('tmux-7')), FakeBackend())..edit('hi');
      expect(vm.canSend, isFalse);
      expect(vm.agentNotice, tmuxReason);

      final hc = chat(agent('t1'), FakeBackend())..edit('hi');
      expect(hc.canSend, isTrue);
      expect(hc.agentNotice, isNull);

      final typing = chat(
        onTmux(agent('tmux-7'), grants: {'screen', 'history', 'send'}),
        FakeBackend(),
      )..edit('hi');
      expect(typing.canSend, isTrue);
      expect(typing.agentNotice, isNull);
    });

    test('stop_needs_interrupt', () {
      final working = agent('tmux-7', phase: Phase.working);
      expect(chat(onTmux(working), FakeBackend()).canStop, isFalse);
      expect(
        chat(
          onTmux(working, grants: {'screen', 'history', 'interrupt'}),
          FakeBackend(),
        ).canStop,
        isTrue,
      );
      expect(chat(working, FakeBackend()).canStop, isTrue);
    });

    test('older_messages_need_history', () async {
      final backend = FakeBackend();
      final vm = chat(onTmux(agent('tmux-7'), grants: {'screen'}), backend);
      backend.controller.add(
        const ChatState(hasOlder: true)
            .apply([agentMsg('b', 'b')], cur(50))
            .copyWith(start: cur(40)),
      );
      await Future<void>.delayed(Duration.zero);
      expect(vm.state.hasOlder, isTrue);
      // backend.older is null: asking for a page would throw and toast.
      await vm.loadOlder();
      expect(vm.toasts.message, isNull, reason: 'it never asked for a page');
      expect(vm.state.events.map((e) => e.id), ['b']);
    });
  });

  group('chat screen', () {
    testWidgets('the_composer_is_dimmed_with_the_reason', (tester) async {
      await openChat(tester, onTmux(agent('tmux-7')));
      final field = tester.widget<TextField>(find.byKey(const Key('composer')));
      expect(field.enabled, isFalse);
      expect(find.text(tmuxReason), findsOneWidget);
      expect(find.byKey(const Key('attach')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('end_and_model_stay_in_the_menu_dimmed_with_their_reasons', (
      tester,
    ) async {
      await openChat(tester, onTmux(agent('tmux-7')));
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      final end = tester.widget<ListTile>(find.byKey(const Key('menu-end')));
      expect(end.enabled, isFalse);
      expect(
        find.descendant(
          of: find.byKey(const Key('menu-end')),
          matching: find.text(tmuxReason),
        ),
        findsOneWidget,
      );
      final model = tester.widget<ListTile>(
        find.byKey(const Key('menu-model')),
      );
      expect(model.enabled, isFalse);
      expect(
        find.descendant(
          of: find.byKey(const Key('menu-model')),
          matching: find.text(modelReason),
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a_herdr_core_agent_keeps_every_action', (tester) async {
      await openChat(tester, agent('t1'));
      final field = tester.widget<TextField>(find.byKey(const Key('composer')));
      expect(field.enabled, isTrue);
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ListTile>(find.byKey(const Key('menu-end'))).enabled,
        isTrue,
      );
      expect(
        tester.widget<ListTile>(find.byKey(const Key('menu-model'))).enabled,
        isTrue,
      );
      await tester.tap(find.byKey(const Key('menu-end')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<HoldButton>(find.byType(HoldButton)).enabled,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a_prompt_it_cannot_answer_shows_why', (tester) async {
      await openChat(
        tester,
        onTmux(agent('tmux-7', phase: Phase.needsYou, ask: ask())),
      );
      expect(find.text('ls -la'), findsOneWidget);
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
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the_terminal_button_needs_screen', (tester) async {
      await openChat(tester, onTmux(agent('tmux-7'), grants: {'history'}));
      final button = tester.widget<IconButton>(
        find.descendant(
          of: find.byKey(const Key('open-screen')),
          matching: find.byType(IconButton),
        ),
      );
      expect(button.onPressed, isNull);
      expect(button.tooltip, tmuxReason);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
```

  Check: it fails (all 8 tests fail; the file compiles):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/capability_gates_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **The view model.** In `app/lib/ui/chat/chat_view_model.dart`:
  - replace

```dart
  /// The line about the agent itself, above the composer; null when there is nothing to say.
  String? get agentNotice =>
      _ended ? endedText : (_replaced ? replacedText : null);
```

    with

```dart
  /// The line about the agent itself, above the composer; null when there is nothing to say.
  /// An agent whose backend can't take messages says why here.
  String? get agentNotice =>
      _ended ? endedText : (_replaced ? replacedText : agent.whyNot('send'));
```

  - replace

```dart
  /// Stop is offered while the agent works and the copy is live.
  bool get canStop => agent.phase == Phase.working && !_item.stale;
```

    with

```dart
  /// Stop is offered while the agent works, the copy is live and its backend can stop it.
  bool get canStop =>
      agent.phase == Phase.working && !_item.stale && agent.can('interrupt');
```

  - in `canSend` replace `      !_ended &&` with

```dart
      !_ended &&
      agent.can('send') &&
```

  - in `loadOlder` replace `    if (loadingOlder || !state.hasOlder || before == null) return;` with

```dart
    if (loadingOlder ||
        !state.hasOlder ||
        before == null ||
        !agent.can('history')) {
      return;
    }
```

  Check: the 3 view model tests pass:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/capability_gates_test.dart --plain-name 'chat view model')
```

- [ ] 3. **The header and the menu.** In `app/lib/ui/chat/chat_screen.dart`:
  - replace `        final switchable = vm.canSwitchModel && !vm.item.stale;` with

```dart
        final switchable =
            vm.canSwitchModel && !vm.item.stale && a.can('model');
```

  - replace

```dart
                          _RoundButton(
                            tooltip: 'Terminal',
                            icon: Icons.terminal,
                            onPressed: () => openAgentScreen(context, vm),
                          ),
```

    with

```dart
                          _RoundButton(
                            key: const Key('open-screen'),
                            tooltip: a.whyNot('screen') ?? 'Terminal',
                            icon: Icons.terminal,
                            onPressed: a.can('screen')
                                ? () => openAgentScreen(context, vm)
                                : null,
                          ),
```

  - in class `_RoundButton` replace `  final VoidCallback onPressed;` with
    `  final VoidCallback? onPressed;`
  - replace

```dart
/// Why a menu row is dimmed: the agent's machine is not reachable.
Widget? _menuReason(ChatViewModel vm) =>
    vm.item.stale ? Text(vm.item.offlineReason ?? 'Offline') : null;
```

    with

```dart
/// Why a menu row is dimmed: the agent's machine is not reachable, or the agent's
/// backend does not offer [capability].
Widget? _menuReason(ChatViewModel vm, [String? capability]) {
  if (vm.item.stale) return Text(vm.item.offlineReason ?? 'Offline');
  final why = capability == null ? null : vm.agent.whyNot(capability);
  return why == null ? null : Text(why);
}
```

  - in the `menu-model` tile replace

```dart
              enabled: !vm.item.stale,
              leading: const Icon(Icons.tune),
              title: const Text('Model'),
              subtitle:
                  _menuReason(vm) ??
```

    with

```dart
              enabled: !vm.item.stale && vm.agent.can('model'),
              leading: const Icon(Icons.tune),
              title: const Text('Model'),
              subtitle:
                  _menuReason(vm, 'model') ??
```

  - the End tile: replace

```dart
          ListTile(
            enabled: !vm.item.stale,
            leading: Icon(Icons.stop_circle_outlined, color: Tk.danger),
```

    with

```dart
          ListTile(
            key: const Key('menu-end'),
            enabled: !vm.item.stale && vm.agent.can('end'),
            leading: Icon(Icons.stop_circle_outlined, color: Tk.danger),
```

    and, a few lines below in the same tile, replace `            subtitle: _menuReason(vm),`
    (the one right after `style: TextStyle(color: Tk.danger),` and `),`) with
    `            subtitle: _menuReason(vm, 'end'),`. Leave the Preview tile's `_menuReason(vm)` as it is.
  - in `_confirmEnd` replace

```dart
                  enabled: !vm.item.stale,
                ),
                if (vm.item.stale) ...[
                  const SizedBox(height: Tk.s8),
                  Text(
                    vm.item.offlineReason ?? 'Offline',
```

    with

```dart
                  enabled: !vm.item.stale && vm.agent.can('end'),
                ),
                if (vm.item.stale || !vm.agent.can('end')) ...[
                  const SizedBox(height: Tk.s8),
                  Text(
                    vm.item.stale
                        ? vm.item.offlineReason ?? 'Offline'
                        : vm.agent.whyNot('end')!,
```

  Check: `grep -c "_menuReason(vm, '" app/lib/ui/chat/chat_screen.dart` prints `2`.

- [ ] 4. **The prompt and the composer.** In the same file:
  - in the pinned `AskCard` replace

```dart
                enabled: !vm.item.stale && !vm.answering,
                onChoose: vm.answer,
                onSubmit: vm.answerMany,
                refusal: vm.refusal,
```

    with

```dart
                enabled:
                    !vm.item.stale && !vm.answering && vm.agent.can('answer'),
                onChoose: vm.answer,
                onSubmit: vm.answerMany,
                refusal: vm.refusal ?? vm.agent.whyNot('answer'),
```

  - in the chat's `Composer(` replace

```dart
          enabled: !vm.ended,
          onPaste: vm.item.stale || vm.ended
              ? null
              : (p) => vm.attach(p.$1, p.$2),
          onAttach: vm.item.stale || vm.ended
```

    with

```dart
          enabled: !vm.ended && vm.agent.can('send'),
          onPaste: vm.item.stale || vm.ended || !vm.agent.can('send')
              ? null
              : (p) => vm.attach(p.$1, p.$2),
          onAttach: vm.item.stale || vm.ended || !vm.agent.can('send')
```

  Check: all 8 tests pass, and the existing chat tests too:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/capability_gates_test.dart test/chat_screen_test.dart test/chat_view_model_test.dart test/model_sheet_test.dart test/preview_sheet_test.dart)
```

- [ ] 5. **Format and analyze.** Run
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/ui/chat/chat_view_model.dart lib/ui/chat/chat_screen.dart test/capability_gates_test.dart)`
  then `(cd app && flutter analyze)`: `No issues found!`. Fix issues in the code; never add
  `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/capability_gates_test.dart)
(cd app && flutter test)
(cd app && dart format --output=none --set-exit-if-changed lib/ui/chat/chat_view_model.dart lib/ui/chat/chat_screen.dart test/capability_gates_test.dart)
(cd app && flutter analyze)
grep -q "agent.can('send') &&" app/lib/ui/chat/chat_view_model.dart
grep -q "agent.can('interrupt')" app/lib/ui/chat/chat_view_model.dart
grep -q "!agent.can('history')" app/lib/ui/chat/chat_view_model.dart
grep -q "Key('menu-end')" app/lib/ui/chat/chat_screen.dart
grep -q "vm.refusal ?? vm.agent.whyNot('answer')" app/lib/ui/chat/chat_screen.dart
grep -q "Key('open-screen')" app/lib/ui/chat/chat_screen.dart
! grep -rn 'ignore:' app/lib/ui/chat/chat_view_model.dart app/lib/ui/chat/chat_screen.dart
echo "plan 15a ok"
```
