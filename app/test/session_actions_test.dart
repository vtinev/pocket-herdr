import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/chat/chat_screen.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_model.dart';
import 'package:pocketdevdesk/ui/home/agent_card.dart';
import 'package:pocketdevdesk/ui/home/home_screen.dart';
import 'package:pocketdevdesk/ui/home/home_view_model.dart';
import 'package:pocketdevdesk/ui/home/session_sheet.dart';
import 'package:pocketdevdesk/ui/ai/ai.dart';
import 'package:pocketdevdesk/ui/mods/mods_controller.dart';
import 'package:pocketdevdesk/ui/settings/settings_screen.dart';
import 'package:pocketdevdesk/ui/shell/hold_button.dart';
import 'package:pocketdevdesk/ui/theme/theme_controller.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';
import 'support/mods_fakes.dart';

/// A source whose list the test changes.
class LiveSource extends FakeSource {
  LiveSource(super.list);
  final _ctl = StreamController<List<MachineAgent>>.broadcast();

  @override
  Stream<List<MachineAgent>> get agents async* {
    yield list;
    yield* _ctl.stream;
  }

  Future<void> push(List<MachineAgent> l) async {
    list = l;
    _ctl.add(l);
    await Future<void>.delayed(Duration.zero);
  }
}

Future<HomeViewModel> homeOf(FakeSource source, {MemoryPrefs? prefs}) async {
  final m = HomeViewModel(
    source: source,
    prefs: prefs ?? MemoryPrefs(),
    toasts: Toasts(),
  );
  await m.load();
  await Future<void>.delayed(Duration.zero);
  return m;
}

void main() {
  test('a_turn_that_ends_unseen_is_finished_until_its_chat_opens', () async {
    final source = LiveSource([
      onMachine('m', agent('tmux-1', phase: Phase.working)),
    ]);
    final home = await homeOf(source);
    final idle = onMachine('m', agent('tmux-1', phase: Phase.idle, since: 2));
    await source.push([idle]);
    expect(home.isFinished(idle), isTrue);
    // Its own section, never folded into Idle.
    expect(home.sections.map((s) => s.title), ['Finished']);
    home.markSeen(idle);
    expect(home.isFinished(idle), isFalse);
    expect(home.sections.map((s) => s.title), ['Idle']);

    // herdr-core's done counts until opened, and again for the next turn.
    final done = onMachine('m', agent('t1', phase: Phase.done, since: 5));
    await source.push([done]);
    expect(home.isFinished(done), isTrue);
    home.markSeen(done);
    expect(home.isFinished(done), isFalse);
    final next = onMachine('m', agent('t1', phase: Phase.done, since: 9));
    await source.push([next]);
    expect(home.isFinished(next), isTrue);

    // Working again clears what tmux finished.
    await source.push([
      onMachine('m', agent('tmux-1', phase: Phase.working)),
      next,
    ]);
    await source.push([idle, next]);
    expect(home.isFinished(idle), isTrue);
    await source.push([onMachine('m', agent('tmux-1', phase: Phase.working))]);
    expect(
      home.isFinished(onMachine('m', agent('tmux-1', phase: Phase.idle))),
      isFalse,
    );
  });

  test('pins_lead_every_sort_and_are_remembered', () async {
    final prefs = MemoryPrefs();
    final list = [
      onMachine('m', agent('t1', phase: Phase.needsYou, ask: ask())),
      onMachine('m', agent('t2', phase: Phase.idle)),
    ];
    final home = await homeOf(FakeSource(list), prefs: prefs);
    await home.togglePin(list[1]);
    expect(home.sections.first.title, 'Pinned');
    expect(home.sections.first.items.single.agent.terminal, 't2');
    // Listed once only.
    expect(
      home.sections
          .expand((s) => s.items)
          .where((a) => a.agent.terminal == 't2'),
      hasLength(1),
    );
    home.sortMode = SortMode.machines;
    expect(home.sections.first.title, 'Pinned');

    final again = await homeOf(FakeSource(list), prefs: prefs);
    expect(again.isPinned(list[1]), isTrue);
    await again.togglePin(list[1]);
    expect(again.sections.map((s) => s.title), isNot(contains('Pinned')));
  });

  testWidgets('a_finished_card_says_done', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AgentCard(
            item: onMachine('m', agent('t1', phase: Phase.done)),
            now: DateTime(2026),
            onOpen: () {},
            ask: null,
            answering: false,
            onAnswer: (_) {},
            finished: true,
          ),
        ),
      ),
    );
    expect(find.text('Done'), findsOneWidget);
    expect(find.byKey(const Key('phase-dot')), findsOneWidget);
  });

  Future<(HomeViewModel, FakeBackend, AiSettings)> held(
    WidgetTester tester,
    MachineAgent item, {
    bool model = false,
  }) async {
    final prefs = MemoryPrefs();
    // A real wait: the fake clock never ends Future.delayed.
    final home = (await tester.runAsync(
      () => homeOf(FakeSource([item]), prefs: prefs),
    ))!;
    final backend = FakeBackend();
    final summary = AiSettings(prefs: prefs);
    if (model) await summary.select(AiModel.all.first);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          viewModel: home,
          onOpen: (_) {},
          onHold: (i) => showSessionSheet(
            tester.element(find.byType(HomeScreen)),
            item: i,
            home: home,
            backend: backend,
            ai: summary,
            toasts: Toasts(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.longPress(find.byType(AgentCard));
    await tester.pumpAndSettle();
    return (home, backend, summary);
  }

  testWidgets('holding_a_session_offers_pin', (tester) async {
    final item = onMachine('m', agent('t1'));
    final (home, _, _) = await held(tester, item);
    await tester.tap(find.byKey(const Key('session-pin')));
    await tester.pumpAndSettle();
    expect(home.isPinned(item), isTrue);
    expect(find.byKey(const Key('pinned')), findsOneWidget);
  });

  testWidgets('summarize_is_off_until_a_model_is_chosen', (tester) async {
    await held(tester, onMachine('m', agent('t1')));
    final tile = tester.widget<ListTile>(
      find.byKey(const Key('session-summarize')),
    );
    expect(tile.enabled, isFalse);
    // Marked as AI even while off.
    expect(
      find.descendant(
        of: find.byKey(const Key('session-summarize')),
        matching: find.byKey(const Key('ai-badge')),
      ),
      findsOneWidget,
    );
    expect(find.text('Choose an AI model in Settings'), findsOneWidget);
  });

  testWidgets('summarize_runs_with_the_chosen_model', (tester) async {
    final (_, backend, _) = await held(
      tester,
      onMachine('m', agent('t1')),
      model: true,
    );
    // Says whose tokens it spends before it runs.
    expect(
      find.text('Uses your Claude Haiku tokens, on machine m'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('session-summarize')));
    await tester.pumpAndSettle();
    expect(backend.summaries, ['claude/haiku']);
    expect(find.byKey(const Key('summary-text')), findsOneWidget);
  });

  testWidgets('delete_ends_the_agent_only_on_a_hold', (tester) async {
    final (_, backend, _) = await held(
      tester,
      onMachine(
        'm',
        Agent.fromJson({
          ...agent('t1').toJson(),
          'capabilities': ['end'],
        }),
      ),
    );
    final del = find.byKey(const Key('session-delete'));
    await tester.tap(del);
    await tester.pumpAndSettle();
    expect(backend.ends, isEmpty);
    final g = await tester.startGesture(tester.getCenter(del));
    await tester.pump();
    await tester.pump(HoldButton.holdTime + const Duration(milliseconds: 50));
    await g.up();
    await tester.pumpAndSettle();
    expect(backend.ends, [('m', 't1')]);
  });

  testWidgets('the_summary_setting_is_remembered', (tester) async {
    final prefs = MemoryPrefs();
    final c = AiSettings(prefs: prefs);
    await c.load();
    expect(c.model, isNull);
    await c.select(AiModel.all[2]);
    final again = AiSettings(prefs: prefs);
    await again.load();
    expect(again.model?.id, 'codex/');
    await again.select(null);
    await c.load();
    expect(c.model, isNull);
  });

  Future<(ChatViewModel, FakeBackend)> chat(
    WidgetTester tester, {
    void Function(String, String)? onNewHere,
    void Function(String, String)? onAskProject,
    Phase phase = Phase.idle,
  }) async {
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final backend = FakeBackend();
    final item = onMachine(
      'm1',
      agent('t1', phase: phase, cwd: '/w/app/src', projectRoot: '/w/app/'),
    );
    final vm = ChatViewModel(
      backend: backend,
      source: FakeSource([item]),
      initial: item,
      toasts: Toasts(),
    )..start();
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: ChatScreen(
          viewModel: vm,
          onNewHere: onNewHere,
          onAskProject: onAskProject,
        ),
      ),
    );
    await tester.pump();
    return (vm, backend);
  }

  testWidgets('the_menu_starts_a_new_session_in_the_same_project', (
    tester,
  ) async {
    (String, String)? asked;
    await chat(tester, onNewHere: (m, f) => asked = (m, f));
    await tester.tap(find.byKey(const Key('chat-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu-new-here')));
    await tester.pumpAndSettle();
    expect(asked, ('m1', '/w/app'));
  });

  testWidgets('the_menu_asks_about_the_same_project', (tester) async {
    (String, String)? asked;
    await chat(tester, onAskProject: (m, f) => asked = (m, f));
    await tester.tap(find.byKey(const Key('chat-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu-ask-project')));
    await tester.pumpAndSettle();
    expect(asked, ('m1', '/w/app'));
  });

  testWidgets('a_long_new_reply_opens_at_its_top', (tester) async {
    final (_, backend) = await chat(tester);
    var state = const ChatState().apply([agentMsg('a', 'hi')], cur(1));
    backend.controller.add(state);
    await tester.pump();
    await tester.pump();
    final long = [for (var i = 0; i < 80; i++) 'line $i of the answer'];
    state = state.apply([agentMsg('b', long.join('\n\n'))], cur(2));
    backend.controller.add(state);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.textContaining('line 0 of'), findsOneWidget);
    // Its first line is on screen near the top, not scrolled away above.
    final top = tester.getTopLeft(find.textContaining('line 0 of')).dy;
    expect(top, inInclusiveRange(0, 300));
  });

  testWidgets('the_working_dot_is_still_when_animations_are_off', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await chat(tester, phase: Phase.working);
    expect(find.byKey(const Key('working-pulse')), findsOneWidget);
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('settings_offer_the_ai_model_with_its_mark_and_cost', (
    tester,
  ) async {
    final prefs = MemoryPrefs();
    final ai = AiSettings(prefs: prefs);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          theme: ThemeController(prefs: prefs),
          ai: ai,
          mods: ModsController(
            backend: FakeMods(),
            prefs: prefs,
            machines: () => const [],
          ),
        ),
      ),
    );
    final row = find.byKey(const Key('ai-model'));
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.descendant(of: row, matching: find.byKey(const Key('ai-badge'))),
      findsOneWidget,
    );
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('ai-claude/sonnet')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ai-claude/sonnet')));
    await tester.pumpAndSettle();
    expect(ai.model?.id, 'claude/sonnet');
    expect(
      find.text('Claude Sonnet · Uses your Claude Sonnet tokens'),
      findsOneWidget,
    );
  });
}
