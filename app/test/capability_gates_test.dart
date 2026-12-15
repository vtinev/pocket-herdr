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
