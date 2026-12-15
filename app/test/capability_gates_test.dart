import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/chat/agent_screen_page.dart';
import 'package:pocketdevdesk/ui/chat/chat_screen.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_model.dart';
import 'package:pocketdevdesk/ui/home/agent_card.dart';
import 'package:pocketdevdesk/ui/home/home_view_model.dart';
import 'package:pocketdevdesk/ui/shell/hold_button.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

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
}
