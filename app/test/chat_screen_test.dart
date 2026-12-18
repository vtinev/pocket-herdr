import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/wire/ask.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/models/slash_command.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/data/wire/chat_event.dart';
import 'package:pocketdevdesk/data/wire/cursor.dart';
import 'package:pocketdevdesk/ui/shell/hold_button.dart';
import 'package:pocketdevdesk/ui/chat/chat_screen.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_model.dart';
import 'package:pocketdevdesk/ui/chat/widgets/composer.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/chat_fakes.dart';
import 'support/files_fakes.dart';

import 'package:pocketdevdesk/ui/home/home_screen.dart';
import 'package:pocketdevdesk/ui/home/home_view_model.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';

import 'support/home_fakes.dart';
import 'support/terminal_text.dart';

ChatEvent fixture(String name) => ChatEvent.fromJson(
  jsonDecode(File('../fixtures/wire/$name.json').readAsStringSync())
      as Map<String, Object?>,
);

Future<HomeViewModel> homeModel(List<MachineAgent> list) async {
  final m = HomeViewModel(
    source: sourceOf(list),
    prefs: MemoryPrefs(),
    toasts: Toasts(),
  );
  await m.load();
  return m;
}

class _Live extends FakeSource {
  _Live(super.list);
  final ctrl = StreamController<List<MachineAgent>>.broadcast();

  @override
  Stream<List<MachineAgent>> get agents => ctrl.stream;
}

Agent _withRun(Agent a, String run) =>
    Agent.fromJson({...a.toJson(), 'run_id': run});

Future<(ChatViewModel, FakeBackend)> open(
  WidgetTester tester, {
  required Agent a,
  ChatState? state,
  bool stale = false,
  FakeFiles? files,
  FakeSource? source,
}) async {
  tester.view.physicalSize = const Size(411, 891);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = FakeBackend();
  final item = onMachine(
    'm1',
    a,
    stale: stale,
    reason: stale ? 'Offline' : null,
  );
  final vm = ChatViewModel(
    backend: backend,
    files: files,
    source: source ?? FakeSource([item]),
    initial: item,
    toasts: Toasts(),
  )..start();
  await tester.pumpWidget(
    MaterialApp(
      theme: PocketTheme.current(),
      home: ChatScreen(viewModel: vm),
    ),
  );
  if (state != null) {
    backend.controller.add(state);
  }
  await tester.pump();
  await tester.pump();
  return (vm, backend);
}

const caveman = SlashCommand(
  name: 'caveman',
  description: 'Terse voice',
  trigger: '/',
  source: 'user',
);
const cost = SlashCommand(
  name: 'cost',
  description: 'Show cost',
  trigger: '/',
  source: 'builtin',
);

void main() {
  testWidgets('the_chat_text_size_setting_scales_the_chat', (tester) async {
    Tk.chatScale = 1.4;
    addTearDown(() => Tk.chatScale = 1);
    await open(
      tester,
      a: agent('t1', phase: Phase.idle),
      state: const ChatState(),
    );
    final scaler = MediaQuery.textScalerOf(
      tester.element(find.text('No messages yet')),
    );
    expect(scaler.scale(10), closeTo(14, 0.01));
  });

  testWidgets('pendingBubbleShowsSendingThenUnsureActions', (tester) async {
    final (vm, backend) = await open(
      tester,
      a: agent('t1', phase: Phase.idle),
      state: const ChatState(),
    );
    backend.sendGate = Completer<void>();
    vm.draft = 'deploy it';
    final done = vm.send();
    await tester.pump();
    expect(find.text('deploy it'), findsOneWidget);
    expect(find.text('Sending…'), findsOneWidget);
    backend.sendError = const Unconfirmed("Couldn't tell if it was sent");
    backend.sendGate!.complete();
    await done;
    await tester.pump();
    expect(find.text('Check screen'), findsOneWidget);
    expect(find.text('Send again'), findsOneWidget);
  });

  testWidgets('a refused message offers Edit, a queued one says so', (
    tester,
  ) async {
    final (vm, backend) = await open(
      tester,
      a: agent('t1', phase: Phase.idle),
      state: const ChatState(),
    );
    backend.sendGate = Completer<void>();
    backend.sendError = const PromptShowing('Answer it from its card');
    vm.draft = 'first';
    final done = vm.send();
    vm.draft = 'typed meanwhile';
    backend.sendGate!.complete();
    await done;
    await tester.pump();
    expect(find.text('Edit'), findsOneWidget);
    backend.sendGate = null;
    backend.sendError = null;
    backend.sendResult = const SendResult(SendOutcome.queued, logOffset: 1);
    vm.draft = 'second';
    await vm.send();
    await tester.pump();
    expect(find.text('Queued - the agent is busy'), findsOneWidget);
  });

  testWidgets('a_path_in_the_chat_opens_the_file', (tester) async {
    final files = FakeFiles()
      ..files['/home/me/proj/lib/main.dart'] = textFile(
        '/home/me/proj/lib/main.dart',
        'void main() {}',
      );
    await open(
      tester,
      a: agent('t1'),
      files: files,
      state: const ChatState().apply([
        agentMsg('a', 'I changed `lib/main.dart` and ran `cargo build`.'),
      ], cur(1)),
    );
    await tester.tap(find.text('cargo build'));
    await tester.pumpAndSettle();
    expect(files.reads, isEmpty, reason: 'a command is not a path');
    await tester.tap(find.text('lib/main.dart'));
    await tester.pumpAndSettle();
    expect(files.reads, ['/home/me/proj/lib/main.dart']);
    expect(find.textContaining('void main() {}'), findsOneWidget);
  });

  testWidgets('the_header_opens_the_agents_folder', (tester) async {
    final files = FakeFiles()..dirs['/home/me/proj'] = const [];
    await open(
      tester,
      a: agent('t1'),
      files: files,
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
    );
    // In More, so the title gets the header's width.
    expect(find.byTooltip('Files'), findsNothing);
    await tester.tap(find.byKey(const Key('chat-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    expect(find.text('Empty folder'), findsOneWidget);
  });

  testWidgets('attach_offers_the_library_and_the_camera', (tester) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
    );
    await tester.tap(find.byKey(const Key('attach')));
    await tester.pumpAndSettle();
    expect(find.text('Photo library'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
  });

  testWidgets('a_compaction_is_a_quiet_notice', (tester) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([
        agentMsg('m1', 'before'),
        const ChatNotice(id: 'c1', text: 'Context compacted'),
      ], cur(1)),
    );
    expect(find.text('Context compacted'), findsOneWidget);
  });

  testWidgets('a_subagent_report_is_formatted_and_not_the_persons_bubble', (
    tester,
  ) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([
        ChatNotice(
          id: 'r1',
          text: 'Subagent report',
          detail: '**Status: done.**\n\n${'More detail. ' * 60}',
          markdown: true,
        ),
      ], cur(1)),
    );
    expect(find.text('Subagent report'), findsOneWidget);
    // Rendered as markdown: the bold markers are gone.
    expect(find.textContaining('**Status'), findsNothing);
    expect(
      find.textContaining('Status: done.', findRichText: true),
      findsWidgets,
    );
    await tester.tap(find.text('Show all'));
    await tester.pump();
    expect(find.text('Show less'), findsOneWidget);
  });

  testWidgets('a_command_output_shows_under_its_name', (tester) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([
        const ChatNotice(
          id: 'o1',
          text: '/mcp',
          detail: 'Reconnected 2 servers',
        ),
      ], cur(1)),
    );
    expect(find.text('/mcp'), findsOneWidget);
    expect(find.textContaining('Reconnected 2 servers'), findsOneWidget);
  });

  testWidgets('typing_a_slash_suggests_the_agents_commands', (tester) async {
    final (vm, backend) = await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
    );
    backend.commands = const [caveman, cost];
    expect(find.text('/caveman'), findsNothing);
    await tester.enterText(find.byKey(const Key('composer')), '/cav');
    await tester.pump();
    await tester.pump();
    expect(find.text('/caveman'), findsOneWidget);
    expect(
      find.text('/cost'),
      findsNothing,
      reason: 'filtered by what was typed',
    );
    await tester.tap(find.text('/caveman'));
    await tester.pump();
    expect(vm.draft, '/caveman ');
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('composer')))
          .controller!
          .text,
      '/caveman ',
    );
    expect(
      find.text('/caveman'),
      findsNothing,
      reason: 'the list closes once a command is chosen',
    );
    expect(backend.commandLoads, 1);
  });

  testWidgets('a_sentence_is_not_a_command', (tester) async {
    final (_, backend) = await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
    );
    backend.commands = const [caveman];
    await tester.enterText(find.byKey(const Key('composer')), 'fix /cav');
    await tester.pump();
    expect(find.text('/caveman'), findsNothing);
    expect(backend.commandLoads, 0);
  });

  testWidgets('a_builtin_command_opens_its_live_panel_with_keys', (
    tester,
  ) async {
    final (_, backend) = await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
    );
    backend.commands = const [caveman, cost];
    backend.screenText = 'Total cost: \$1.20';
    await tester.enterText(find.byKey(const Key('composer')), '/cost');
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const Key('send')));
    await tester.pumpAndSettle();
    expect(backend.sent, ['/cost']);
    expect(find.byKey(const Key('command-panel')), findsOneWidget);
    expect(shown(tester), contains('Total cost'));
    expect(backend.screenSubs, 1);
    await tester.tap(find.byKey(const Key('key-esc')));
    await tester.pump();
    expect(backend.keys, [
      ['esc'],
    ]);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(backend.screenCancels, 1, reason: 'closed: nobody looks');
  });

  Future<(FakeBackend, _Live, MachineAgent)> panel(WidgetTester tester) async {
    final a = agent('t1');
    final item = onMachine('m1', a);
    final live = _Live([item]);
    final (_, backend) = await open(
      tester,
      a: a,
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
      source: live,
    );
    backend.commands = const [caveman, cost];
    await tester.enterText(find.byKey(const Key('composer')), '/cost');
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const Key('send')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('command-panel')), findsOneWidget);
    expect(backend.screenSubs, 1);
    return (backend, live, item);
  }

  bool keysOn(WidgetTester tester) =>
      tester
          .widget<InkWell>(
            find.descendant(
              of: find.byKey(const Key('key-esc')),
              matching: find.byType(InkWell),
            ),
          )
          .onTap !=
      null;

  testWidgets('commandPanelPausesWhenStale', (tester) async {
    final (backend, live, item) = await panel(tester);
    expect(keysOn(tester), isTrue);
    live.ctrl.add([
      onMachine('m1', item.agent, stale: true, reason: 'Offline'),
    ]);
    await tester.pump();
    await tester.pump();
    expect(find.text('Offline - showing the last screen'), findsOneWidget);
    expect(keysOn(tester), isFalse, reason: 'a dead screen answers nothing');
    expect(
      backend.screenCancels,
      1,
      reason: 'no stream while the link is down',
    );
    live.ctrl.add([item]);
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(
      backend.screenSubs,
      2,
      reason: 'subscribed again for a fresh redraw',
    );
    expect(find.text('Offline - showing the last screen'), findsNothing);
    expect(keysOn(tester), isTrue, reason: 'a hash arrived on the new stream');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  });

  testWidgets('commandPanelStopsInBackground', (tester) async {
    final (backend, _, _) = await panel(tester);
    final b = tester.binding;
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      b.handleAppLifecycleStateChanged(s);
    }
    expect(backend.screenCancels, 1, reason: 'nobody looks: no stream');
    backend.autoScreen = false;
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      b.handleAppLifecycleStateChanged(s);
    }
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(backend.screenSubs, 2, reason: 'a fresh stream, a full redraw');
    expect(keysOn(tester), isFalse, reason: 'no hash on the new stream yet');
    backend.showScreen('again');
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(keysOn(tester), isTrue);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  });

  testWidgets('a_skill_goes_to_the_chat_without_a_panel', (tester) async {
    final (_, backend) = await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
    );
    backend.commands = const [caveman, cost];
    await tester.enterText(find.byKey(const Key('composer')), '/caveman');
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const Key('send')));
    await tester.pumpAndSettle();
    expect(backend.sent, ['/caveman']);
    expect(find.byKey(const Key('command-panel')), findsNothing);
  });

  testWidgets('a_needs_you_agent_without_a_card_points_at_the_screen', (
    tester,
  ) async {
    await open(
      tester,
      a: agent('t1', phase: Phase.needsYou),
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
    );
    expect(find.text('Needs you - open the screen to answer'), findsOneWidget);
    await tester.tap(find.text('Needs you - open the screen to answer'));
    await tester.pumpAndSettle();
    expect(find.text('Terminal'), findsOneWidget);
  });

  testWidgets('a_card_or_an_offline_copy_has_no_such_line', (tester) async {
    await open(
      tester,
      a: agent('t1', phase: Phase.needsYou, ask: ask()),
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
    );
    expect(find.text('Needs you - open the screen to answer'), findsNothing);
    await open(
      tester,
      a: agent('t1', phase: Phase.needsYou),
      stale: true,
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
    );
    expect(find.text('Needs you - open the screen to answer'), findsNothing);
  });

  testWidgets('a_working_agent_says_what_it_is_doing', (tester) async {
    await open(
      tester,
      a: agent('t1', phase: Phase.working, activity: 'Running cargo build'),
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
    );
    expect(find.textContaining('Running cargo build'), findsOneWidget);
  });

  testWidgets('consecutive_tools_fold_into_one_row_until_tapped', (
    tester,
  ) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([
        agentMsg('m1', 'Checking'),
        tool('x', title: 'ls'),
        tool('y', title: 'pwd', status: ToolStatus.error),
        tool('r', title: 'a.dart', kind: ToolKind.read),
        agentMsg('m2', 'Done'),
      ], cur(1)),
    );
    expect(find.byKey(const Key('tool-group')), findsOneWidget);
    expect(find.text('ls'), findsNothing);
    await tester.tap(find.byKey(const Key('tool-group')));
    await tester.pump();
    expect(find.text('ls'), findsOneWidget);
    expect(find.text('pwd'), findsOneWidget);
    expect(find.text('a.dart'), findsOneWidget);
  });

  testWidgets('a_stretch_of_work_with_thoughts_between_is_one_row', (
    tester,
  ) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([
        agentMsg('m1', 'Checking'),
        tool('x', title: 'ls'),
        const ChatThinking(id: 'k1', text: 'hmm'),
        tool('y', title: 'pwd'),
        const ChatThinking(id: 'k2', text: 'now read'),
        tool('r', title: 'a.dart', kind: ToolKind.read),
        agentMsg('m2', 'Done'),
      ], cur(1)),
    );
    expect(find.byKey(const Key('tool-group')), findsOneWidget);
    expect(find.text('Ran 2 commands, read 1 file'), findsOneWidget);
    expect(find.text('Thought'), findsNothing, reason: 'inside the row');
    await tester.tap(find.byKey(const Key('tool-group')));
    await tester.pump();
    expect(find.text('Thought'), findsNWidgets(2));
    expect(find.text('a.dart'), findsOneWidget);
  });

  testWidgets('an_empty_thought_is_not_shown', (tester) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([
        agentMsg('m1', 'a'),
        const ChatThinking(id: 'k', text: '  '),
        tool('x', title: 'ls'),
        agentMsg('m2', 'b'),
      ], cur(1)),
    );
    expect(find.text('Thought'), findsNothing);
    expect(find.byKey(const Key('tool-group')), findsNothing);
    expect(find.text('ls'), findsOneWidget);
  });

  testWidgets('a_running_stretch_names_its_current_step', (tester) async {
    await open(
      tester,
      a: agent('t1', phase: Phase.working),
      state: const ChatState().apply([
        tool('x', title: 'ls'),
        tool('y', title: 'cargo test', status: ToolStatus.running),
      ], cur(1)),
    );
    expect(find.textContaining('Running cargo test'), findsOneWidget);
  });

  testWidgets('the_working_line_shows_what_the_screen_has_ahead_of_the_log', (
    tester,
  ) async {
    await open(
      tester,
      a: agent('t1', phase: Phase.working),
      state: const ChatState()
          .apply([userMsg('u1', 'count')], cur(1))
          .withLive('Thought for 2s\none\ntwo'),
    );
    expect(find.text('Thought for 2s'), findsOneWidget);
    expect(find.textContaining('two'), findsOneWidget);
  });

  testWidgets(
    'the_status_line_leads_over_what_hc_says_and_is_never_cut_early',
    (tester) async {
      await open(
        tester,
        a: agent('t1', phase: Phase.working, activity: 'Working on it'),
        state: const ChatState()
            .apply([userMsg('u1', 'count')], cur(1))
            .withLive(
              'Considering… (14s · ↓ 593 tokens)\n'
              'Reading 1 file…\n'
              'a.txt\n'
              'general-purpose · Reading a.txt · 3s · ↓ 30.7k tokens',
            ),
      );
      expect(
        find.text('Considering… (14s · ↓ 593 tokens)'),
        findsOneWidget,
        reason: 'the head keeps the time and the tokens',
      );
      expect(find.text('Working on it'), findsNothing);
      expect(find.text('Reading 1 file…'), findsOneWidget);
      expect(find.textContaining('general-purpose'), findsOneWidget);
    },
  );

  testWidgets('the_step_title_stays_visible_with_results_and_subagents', (
    tester,
  ) async {
    await open(
      tester,
      a: agent('t1', phase: Phase.working),
      state: const ChatState()
          .apply([userMsg('u1', 'count')], cur(1))
          .withLive(
            'Considering… (3s · ↓ 5 tokens)\n'
            'Listing 1 directory…\n'
            'one\n'
            'two\n'
            'a · one\n'
            'b · two\n'
            'c · three',
          ),
    );
    expect(find.text('Listing 1 directory…'), findsOneWidget);
    expect(find.text('c · three'), findsOneWidget);
  });

  testWidgets(
    'without_live_text_the_working_line_falls_back_to_hc_then_working',
    (tester) async {
      await open(
        tester,
        a: agent('t1', phase: Phase.working),
        state: const ChatState().apply([userMsg('u1', 'count')], cur(1)),
      );
      expect(find.text('Working…'), findsOneWidget);
    },
  );

  testWidgets('an_answered_question_says_what_was_picked', (tester) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([
        tool(
          'q',
          name: 'AskUserQuestion',
          kind: ToolKind.other,
          title: 'Colour: Blue · Size: M',
        ),
      ], cur(1)),
    );
    expect(find.text('Answered'), findsOneWidget);
    expect(find.text('Colour: Blue · Size: M'), findsOneWidget);
  });

  testWidgets('a_single_tool_is_not_folded', (tester) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([tool('x', title: 'ls')], cur(1)),
    );
    expect(find.byKey(const Key('tool-group')), findsNothing);
    expect(find.text('ls'), findsOneWidget);
  });

  testWidgets('the_header_names_the_model', (tester) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState(model: 'claude-opus-5-5')
          .apply([agentMsg('m1', 'hi')], cur(1)),
    );
    expect(find.textContaining('Opus 5.5'), findsOneWidget);
  });

  testWidgets('renders_markdown_tool_rows_and_pinned_ask', (tester) async {
    final events = [
      userMsg('u1', 'List the files'),
      const ChatMessage(
        id: 'a1',
        role: Role.agent,
        text: 'Here is **bold** and a list:\n\n- first\n- second',
      ),
      fixture('chat-tool'),
      fixture('chat-plan'),
      fixture('chat-subagent'),
      fixture('chat-thinking'),
    ];
    final a = agent(
      't1',
      phase: Phase.needsYou,
      ask: ask(command: 'rm -rf build/'),
    );
    await open(tester, a: a, state: const ChatState().apply(events, cur(10)));
    expect(find.text('List the files'), findsOneWidget);
    expect(find.textContaining('first'), findsOneWidget);
    expect(
      find.text('Ran'),
      findsOneWidget,
      reason: 'the tool row says what it did, on one line',
    );
    expect(find.text('flutter test'), findsOneWidget);
    expect(find.textContaining('Subagent: '), findsOneWidget);
    expect(find.text('Thought'), findsOneWidget);
    expect(
      find.text('rm -rf build/'),
      findsOneWidget,
      reason: 'the ask is pinned above the composer',
    );
    expect(find.byKey(const Key('composer')), findsOneWidget);
  });

  testWidgets('a_chat_without_a_log_yet_is_quiet_and_shows_the_prompt', (
    tester,
  ) async {
    final a = agent(
      't1',
      phase: Phase.needsYou,
      ask: ask(command: 'touch marker.txt'),
    );
    // pocketd's answer while it has no log: a cursor with no file.
    await open(
      tester,
      a: a,
      state: const ChatState(cursor: Cursor(file: '', offset: 0)),
    );
    expect(find.textContaining('No chat log found yet'), findsOneWidget);
    expect(find.text('No messages yet'), findsNothing);
    expect(find.textContaining("Couldn't open"), findsNothing);
    expect(find.text('Try again'), findsNothing);
    expect(
      find.text('touch marker.txt'),
      findsOneWidget,
      reason: 'the prompt comes from the agent, not from the log',
    );
  });

  testWidgets('a_thought_shows_its_first_line_until_tapped', (tester) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([
        const ChatThinking(
          id: 'k',
          text: 'Check the log first\nthen the screen',
        ),
      ], cur(1)),
    );
    expect(find.text('Check the log first'), findsOneWidget);
    expect(find.textContaining('then the screen'), findsNothing);
    await tester.tap(find.text('Thought'));
    await tester.pump();
    expect(find.textContaining('then the screen'), findsOneWidget);
  });

  testWidgets('truncated_output_says_so', (tester) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([
        tool('x', out: 'last lines', truncated: true),
        tool('y', title: 'pwd', out: 'ok'),
      ], cur(1)),
    );
    await tester.tap(find.byKey(const Key('tool-group')));
    await tester.pump();
    await tester.tap(find.text('ls'));
    await tester.pump();
    expect(find.text('last lines'), findsOneWidget);
    expect(find.text('Showing the last 4 KB'), findsOneWidget);
    await tester.tap(find.text('pwd'));
    await tester.pump();
    expect(
      find.text('Showing the last 4 KB'),
      findsOneWidget,
      reason: 'only the truncated one says it',
    );
  });

  testWidgets('an edit shows its added and removed counts and the diff', (
    tester,
  ) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([
        tool(
          'e',
          kind: ToolKind.edit,
          title: 'a.dart',
          diff: '--- a\n+++ b\n+one\n+two\n-three',
        ),
      ], cur(1)),
    );
    expect(find.text('+2'), findsOneWidget);
    expect(find.text('−1'), findsOneWidget);
    await tester.tap(find.text('a.dart'));
    await tester.pump();
    // One selectable block, so a copied stretch keeps its line breaks.
    expect(find.textContaining('+one\n+two'), findsOneWidget);
  });

  testWidgets('a_cut_diff_says_it_shows_the_start', (tester) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([
        tool(
          'e',
          kind: ToolKind.edit,
          title: 'big.txt',
          diff: '+first line',
          truncated: true,
        ),
      ], cur(1)),
    );
    await tester.tap(find.text('big.txt'));
    await tester.pump();
    expect(find.text('Showing the first 4 KB'), findsOneWidget);
    expect(find.text('Showing the last 4 KB'), findsNothing);
  });

  testWidgets('no_chat_agent_shows_screen_view_note', (tester) async {
    final a = Agent(
      terminal: 't1',
      kind: AgentKind.gemini,
      title: 'g',
      cwd: '/w',
      phase: Phase.idle,
      phaseSinceMs: 1,
      hasChat: false,
    );
    final (_, backend) = await open(tester, a: a);
    backend.showScreen('PROMPT> ');
    await tester.pump();
    await tester.pump();
    expect(find.text('No chat view for this agent yet'), findsOneWidget);
    expect(shown(tester), contains('PROMPT>'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an_agent_without_a_chat_has_a_keyboard', (tester) async {
    final a = Agent(
      terminal: 't1',
      kind: AgentKind.gemini,
      title: 'g',
      cwd: '/w',
      phase: Phase.idle,
      phaseSinceMs: 1,
      hasChat: false,
    );
    final (_, backend) = await open(tester, a: a);
    backend.showScreen('PROMPT> ');
    await tester.pump();
    await tester.pump();
    await tester.enterText(find.byKey(const Key('composer')), 'help');
    await tester.pump();
    await tester.tap(find.byKey(const Key('send')));
    await tester.pump();
    expect(backend.sent, ['help']);
    expect(backend.sentHashes, ['h1'], reason: 'guarded like any agent screen');
    await tester.tap(find.byKey(const Key('key-esc')));
    await tester.pump();
    expect(backend.keys.last, ['esc']);
    expect(backend.keyHashes.last, 'h1');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tapping_a_terminal_opens_the_screen_view', (tester) async {
    final shell = agent(
      't1',
      kind: AgentKind.shell,
      title: 'build box',
      hasChat: false,
    );
    final backend = FakeBackend()..screenText = r'me@box:~/app$ ';
    final item = onMachine('m1', shell);
    final vm = ChatViewModel(
      backend: backend,
      source: FakeSource([item]),
      initial: item,
      toasts: Toasts(),
    )..start();
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final opened = <MachineAgent>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: HomeScreen(
          viewModel: await homeModel([item]),
          onOpen: opened.add,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Terminals · 1'));
    await tester.pump();
    await tester.tap(find.text('build box'));
    expect(opened.single.agent.terminal, 't1');

    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: ChatScreen(viewModel: vm),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(shown(tester), contains(r'me@box:~/app$'));
    expect(backend.opens, 0, reason: 'no chat is opened for a terminal');
    expect(find.text('No chat view for this agent yet'), findsNothing);
    // Typing goes to the terminal, as a line.
    await tester.enterText(find.byKey(const Key('composer')), 'ls -la');
    await tester.pump();
    await tester.tap(find.byKey(const Key('send')));
    await tester.pump();
    expect(backend.sent, ['ls -la']);
    await tester.tap(find.byKey(const Key('key-tab')));
    await tester.pump();
    expect(backend.keys.last, ['tab']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('long_unbroken_line_does_not_overflow', (tester) async {
    final long = 'x' * 400;
    await open(
      tester,
      a: agent('t1', phase: Phase.working),
      state: const ChatState().apply([
        userMsg('u', long),
        agentMsg('a', long),
        agentMsg('b', 'see https://example.com/${'a' * 300}'),
        tool('t', title: long, out: long),
        ChatPlan(
          id: 'p',
          items: [
            PlanItem(text: 'step ${'z' * 300}', status: PlanStatus.active),
          ],
        ),
      ], cur(1)),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale chat says it is a saved copy', (tester) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState(stale: true)
          .apply([agentMsg('a', 'old')], cur(1))
          .copyWith(stale: true),
      stale: true,
    );
    expect(find.textContaining('saved copy'), findsOneWidget);
  });

  testWidgets('while working an empty field offers stop in send\'s place', (
    tester,
  ) async {
    final (vm, _) = await open(
      tester,
      a: agent('t1', phase: Phase.working),
      state: const ChatState().apply([agentMsg('a', 'hi')], cur(1)),
    );
    expect(find.byKey(const Key('send')), findsNothing);
    expect(find.byKey(const Key('stop')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('composer')), 'go on');
    await tester.pump();
    // Typed text: send again, and stop is gone, never side by side.
    expect(find.byKey(const Key('stop')), findsNothing);
    expect(
      tester.widget<IconButton>(find.byKey(const Key('send'))).onPressed,
      isNotNull,
    );
    await tester.tap(find.byKey(const Key('send')));
    await tester.pump();
    await tester.pump();
    expect(vm.draft, isEmpty);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('composer')))
          .controller!
          .text,
      isEmpty,
    );
  });

  group('the chat menu', () {
    final agent = Agent(
      terminal: 't1',
      kind: AgentKind.claude,
      title: 'Refactor auth',
      cwd: '/w/app',
      phase: Phase.idle,
      phaseSinceMs: 1,
      hasChat: true,
    );

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
    }

    testWidgets('names_come_from_herdr_so_there_is_no_rename', (tester) async {
      await open(tester, a: agent);
      await openMenu(tester);
      expect(find.text('Rename'), findsNothing);
    });

    testWidgets('end_is_dimmed_when_offline', (tester) async {
      final (_, backend) = await open(tester, a: agent, stale: true);
      await openMenu(tester);
      final end = find.widgetWithText(ListTile, 'End agent');
      expect(tester.widget<ListTile>(end).enabled, isFalse);
      expect(
        find.descendant(of: end, matching: find.text('Offline')),
        findsOneWidget,
      );
      await tester.tap(end);
      await tester.pumpAndSettle();
      expect(backend.ends, isEmpty);
    });

    testWidgets('the_open_menu_follows_the_link', (tester) async {
      final live = _Live([onMachine('m1', agent)]);
      final (_, backend) = await open(tester, a: agent, source: live);
      await openMenu(tester);
      final end = find.widgetWithText(ListTile, 'End agent');
      final model = find.byKey(const Key('menu-model'));
      expect(tester.widget<ListTile>(end).enabled, isTrue);
      expect(tester.widget<ListTile>(model).enabled, isTrue);

      live.ctrl.add([onMachine('m1', agent, stale: true, reason: 'Offline')]);
      await tester.pump();
      await tester.pump();
      expect(tester.widget<ListTile>(end).enabled, isFalse);
      expect(tester.widget<ListTile>(model).enabled, isFalse);
      expect(
        find.descendant(of: end, matching: find.text('Offline')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: model, matching: find.text('Offline')),
        findsOneWidget,
      );
      await tester.tap(end);
      await tester.pumpAndSettle();
      expect(find.byType(HoldButton), findsNothing);
      expect(backend.ends, isEmpty);

      live.ctrl.add([onMachine('m1', agent)]);
      await tester.pump();
      await tester.pump();
      expect(tester.widget<ListTile>(end).enabled, isTrue);
      expect(tester.widget<ListTile>(model).enabled, isTrue);
      expect(
        find.descendant(of: end, matching: find.text('Offline')),
        findsNothing,
      );
    });

    testWidgets('the_end_hold_follows_the_link', (tester) async {
      final live = _Live([onMachine('m1', agent)]);
      final (_, backend) = await open(tester, a: agent, source: live);
      await openMenu(tester);
      await tester.tap(find.text('End agent'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<HoldButton>(find.byType(HoldButton)).enabled,
        isTrue,
      );

      live.ctrl.add([onMachine('m1', agent, stale: true, reason: 'Offline')]);
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<HoldButton>(find.byType(HoldButton)).enabled,
        isFalse,
      );
      expect(find.byKey(const Key('end-reason')), findsOneWidget);
      final hold = await tester.startGesture(
        tester.getCenter(find.byType(HoldButton)),
      );
      await tester.pump();
      await tester.pump(HoldButton.holdTime + const Duration(milliseconds: 50));
      await hold.up();
      await tester.pumpAndSettle();
      expect(backend.ends, isEmpty, reason: 'an offline hold ends nothing');

      final resumed = Agent(
        terminal: 't1',
        kind: AgentKind.claude,
        title: 'Refactor auth, resumed',
        cwd: '/w/app',
        phase: Phase.idle,
        phaseSinceMs: 2,
        hasChat: true,
      );
      live.ctrl.add([onMachine('m1', resumed)]);
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<HoldButton>(find.byType(HoldButton)).enabled,
        isTrue,
      );
      expect(find.byKey(const Key('end-reason')), findsNothing);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Refactor auth, resumed'),
        ),
        findsOneWidget,
        reason: 'the sheet shows the agent from the fresh list',
      );
    });

    testWidgets('ending_needs_a_hold', (tester) async {
      final (_, backend) = await open(tester, a: agent);
      await openMenu(tester);
      await tester.tap(find.text('End agent'));
      await tester.pumpAndSettle();
      expect(find.byType(HoldButton), findsOneWidget);
      expect(find.text('Hold: End agent'), findsOneWidget);
      await tester.tap(find.byType(HoldButton));
      await tester.pump(const Duration(milliseconds: 100));
      expect(backend.ends, isEmpty);
      await tester.pumpAndSettle();
      expect(backend.ends, isEmpty, reason: 'a tap is not a hold');
    });

    Future<(Toasts, bool)> endWith(WidgetTester tester, Object error) async {
      tester.view.physicalSize = const Size(411, 891);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final backend = FakeBackend()..endError = error;
      final item = onMachine('m1', agent);
      final toasts = Toasts();
      final vm = ChatViewModel(
        backend: backend,
        source: FakeSource([item]),
        initial: item,
        toasts: toasts,
      )..start();
      await tester.pumpWidget(
        MaterialApp(
          theme: PocketTheme.current(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ChatScreen(viewModel: vm),
                ),
              ),
              child: const Text('list'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('list'));
      await tester.pumpAndSettle();
      await openMenu(tester);
      await tester.tap(find.text('End agent'));
      await tester.pumpAndSettle();
      final hold = await tester.startGesture(
        tester.getCenter(find.byType(HoldButton)),
      );
      await tester.pump();
      await tester.pump(HoldButton.holdTime + const Duration(milliseconds: 50));
      await hold.up();
      await tester.pumpAndSettle();
      return (toasts, find.byType(ChatScreen).evaluate().isNotEmpty);
    }

    testWidgets('ending_a_gone_agent_says_so_and_leaves', (tester) async {
      final (toasts, stayed) = await endWith(
        tester,
        const RpcException(-32050, 'no such terminal', {'kind': 'not_found'}),
      );
      expect(toasts.message, contains('already gone'));
      expect(stayed, isFalse);
      expect(find.text('list'), findsOneWidget);
    });

    testWidgets('ending_closes_its_own_chat_even_if_covered', (tester) async {
      tester.view.physicalSize = const Size(411, 891);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final backend = FakeBackend()..endGate = Completer<void>();
      final item = onMachine('m1', agent);
      final vm = ChatViewModel(
        backend: backend,
        source: FakeSource([item]),
        initial: item,
        toasts: Toasts(),
      )..start();
      await tester.pumpWidget(
        MaterialApp(
          theme: PocketTheme.current(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ChatScreen(viewModel: vm),
                ),
              ),
              child: const Text('list'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('list'));
      await tester.pumpAndSettle();
      await openMenu(tester);
      await tester.tap(find.text('End agent'));
      await tester.pumpAndSettle();
      final hold = await tester.startGesture(
        tester.getCenter(find.byType(HoldButton)),
      );
      await tester.pump();
      await tester.pump(HoldButton.holdTime + const Duration(milliseconds: 50));
      await hold.up();
      await tester.pump();
      // While the end is in flight, another page opens on top of the chat.
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('cover')),
              ),
            ),
      );
      await tester.pumpAndSettle();
      backend.endGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('cover'), findsOneWidget, reason: 'the cover stays');
      expect(find.byType(ChatScreen, skipOffstage: false), findsNothing);
    });

    testWidgets('a_refused_end_stays_and_says_why', (tester) async {
      final (toasts, stayed) = await endWith(
        tester,
        const RpcException(-32050, 'machine busy', {'kind': 'unavailable'}),
      );
      expect(toasts.message, startsWith("Couldn't end it"));
      expect(stayed, isTrue);
    });
  });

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

  testWidgets(
    'a_long_trust_path_fits_the_chat_at_narrow_width_and_large_text',
    (tester) async {
      const path =
          '/home/someone/work/clients/acme-corporation/monorepo/packages/'
          'backend-services/payments-reconciliation-worker/src/main/'
          'kotlin/com/acme/payments/reconciliation/internal';
      const trust = Ask(
        id: 'trust',
        kind: AskKind.permission,
        subject: path,
        risk: Risk.high,
        choices: [
          Choice(id: '1', label: 'No, exit', primary: false),
          Choice(id: '2', label: 'Yes, I trust this folder', primary: true),
        ],
      );
      // The largest text the app allows: the phone's 1.15 times the chat's "Larger".
      tester.platformDispatcher.textScaleFactorTestValue = 1.15;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      Tk.chatScale = 1.3;
      addTearDown(() => Tk.chatScale = 1);
      await open(
        tester,
        a: agent('t1', phase: Phase.needsYou, ask: trust),
        state: const ChatState(),
      );
      tester.view.physicalSize = const Size(360, 640);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'nothing overflows');
      final p = tester.renderObject<RenderParagraph>(find.text(path));
      expect(p.maxLines, isNull);
      expect(p.didExceedMaxLines, isFalse);
      expect(p.overflow, isNot(TextOverflow.ellipsis));
      // The hold is still there and can be scrolled to inside the card.
      await tester.ensureVisible(find.byType(HoldButton));
      await tester.pump();
      expect(
        tester.getRect(find.byType(HoldButton)).bottom,
        lessThanOrEqualTo(640),
      );
    },
  );

  testWidgets('a_long_question_leaves_the_composer_above_the_keyboard', (
    tester,
  ) async {
    final long = List.filled(
      12,
      'and the place depends on what it touches',
    ).join(' ');
    final ask = Ask(
      id: 'q',
      kind: AskKind.question,
      subject: 'Where should the new test go? $long',
      risk: Risk.normal,
      choices: [
        for (var i = 1; i <= 4; i++)
          Choice(
            id: '$i',
            label: 'Option $i beside the code it covers in its crate',
            detail: long,
            primary: i == 1,
          ),
      ],
    );
    await open(
      tester,
      a: agent('t1', phase: Phase.needsYou, ask: ask),
      state: const ChatState(),
    );
    // A phone with its keyboard open: 892 dp tall, the keyboard takes 420.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 892);
    tester.view.viewInsets = const FakeViewPadding(bottom: 420);
    addTearDown(tester.view.reset);
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'nothing overflows');
    final composer = tester.getRect(find.byType(Composer));
    expect(composer.bottom, lessThanOrEqualTo(892 - 420));
    expect(composer.height, greaterThan(40), reason: 'the composer is whole');
    // The question still scrolls inside its box: the last option can be reached.
    await tester.ensureVisible(
      find.text('Option 4 beside the code it covers in its crate'),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a_cut_diff_marks_its_counts_partial', (tester) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([
        tool(
          'e',
          kind: ToolKind.edit,
          title: 'big.txt',
          diff: '+one\n+two\n-three',
          truncated: true,
        ),
      ], cur(1)),
    );
    expect(find.text('+2'), findsOneWidget);
    expect(find.text('−1'), findsOneWidget);
    expect(find.text('partial'), findsOneWidget);
  });

  testWidgets('a_whole_diff_has_no_partial_mark', (tester) async {
    await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([
        tool('e', kind: ToolKind.edit, title: 'small.txt', diff: '+one\n-two'),
      ], cur(1)),
    );
    expect(find.text('+1'), findsOneWidget);
    expect(find.text('partial'), findsNothing);
  });
}
