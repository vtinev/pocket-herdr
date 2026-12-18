import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/repositories/launch_repository.dart';
import 'package:pocketdevdesk/data/services/incoming_share.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/data/wire/launch.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_model.dart';
import 'package:pocketdevdesk/ui/new_agent/new_agent_screen.dart';
import 'package:pocketdevdesk/ui/new_agent/new_agent_view_model.dart';
import 'package:pocketdevdesk/ui/shell/provider_logo.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

class FakeLaunch implements LaunchBackend {
  final starts = <StartRequest>[];
  LaunchVia launchVia = LaunchVia.hc;

  @override
  LaunchVia via(String machineId) => launchVia;

  @override
  Future<Kinds> kinds(String machineId) async => const Kinds(
    agents: [
      AgentChoice(kind: 'claude', label: 'Claude Code'),
      AgentChoice(kind: 'codex', label: 'Codex'),
    ],
    templates: [TemplateChoice(name: 'reviewer', description: 'Review')],
  );

  @override
  String? owner(String machineId) => 'me';

  int ovcharStarts = 0;

  @override
  Future<void> startOvchar(String machineId) async => ovcharStarts++;

  @override
  Future<String> start(String machineId, StartRequest r) async {
    starts.add(r);
    return 't9';
  }
}

/// Its first start fails as a lost answer would.
class _FailingOnce extends FakeLaunch {
  var _failed = false;

  @override
  Future<String> start(String machineId, StartRequest r) async {
    starts.add(r);
    if (!_failed) {
      _failed = true;
      throw StateError('This machine is not reachable.');
    }
    return 't9';
  }
}

NewAgentViewModel vm(FakeLaunch launch) => NewAgentViewModel(
  launch: launch,
  machines: const [('m1', 'WSL')],
  agents: [
    onMachine('m1', agent('t1', cwd: '/w/app/lib', projectRoot: '/w/app')),
    onMachine('m1', agent('t2', cwd: '/w/site')),
    onMachine('m1', agent('t3', cwd: '/w/app')),
  ],
);

void main() {
  test('recent_folders_are_the_projects_agents_work_in', () async {
    final v = vm(FakeLaunch());
    await v.load();
    expect(v.recentFolders, ['/w/app', '/w/site']);
  });

  test('folders_started_from_the_phone_come_first_newest_first', () async {
    final v = NewAgentViewModel(
      launch: FakeLaunch(),
      machines: const [('m1', 'WSL')],
      agents: [
        for (var i = 0; i < 9; i++)
          for (var n = 0; n <= i; n++)
            onMachine('m1', agent('t$i$n', cwd: '/w/busy$i')),
        onMachine('m1', agent('tn', cwd: '/tmp/new')),
      ],
      remembered: const [
        ('m1', '/tmp/new'),
        ('m2', '/elsewhere'),
        ('m1', '/w/old'),
      ],
    );
    // A folder with one agent would fall behind eight busier ones: remembered ones lead.
    expect(v.recentFolders.take(3), ['/tmp/new', '/w/old', '/w/busy8']);
    expect(v.recentFolders, hasLength(8));
    expect(v.recentFolders, isNot(contains('/elsewhere')));
  });

  test('a_template_carries_the_message_and_an_agent_waits_for_it', () async {
    final launch = FakeLaunch();
    final v = vm(launch);
    await v.load();
    v
      ..folder = '/w/app'
      ..choice = const LaunchChoice.agent('claude')
      ..message = 'fix the build';
    final started = await v.start();
    expect(launch.starts.single.kind, 'claude');
    expect(
      launch.starts.single.message,
      isNull,
      reason: 'sent from the chat once the agent is ready',
    );
    expect(started!.terminal, 't9');
    expect(started.sendWhenReady, 'fix the build');

    v.choice = const LaunchChoice.template('reviewer');
    final t = await v.start();
    expect(launch.starts.last.template, 'reviewer');
    expect(launch.starts.last.message, 'fix the build');
    expect(t!.sendWhenReady, isNull);
  });

  testWidgets('start_needs_a_folder_and_an_agent', (tester) async {
    final launch = FakeLaunch();
    final v = vm(launch);
    StartedAgent? started;
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: NewAgentScreen(viewModel: v, onStarted: (s) => started = s),
      ),
    );
    await tester.pumpAndSettle();
    final start = find.byKey(const Key('start-agent'));
    expect(tester.widget<FilledButton>(start).onPressed, isNull);
    await tester.tap(find.text('/w/site'));
    await tester.tap(find.text('Codex'));
    await tester.pump();
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(launch.starts.single.cwd, '/w/site');
    expect(launch.starts.single.kind, 'codex');
    expect(started?.terminal, 't9');
  });

  test('a_retry_after_a_failure_sends_the_same_request_id', () async {
    final launch = _FailingOnce();
    final v = vm(launch);
    await v.load();
    v
      ..folder = '/w/app'
      ..choice = const LaunchChoice.agent('claude');
    expect(await v.start(), isNull);
    expect(await v.start(), isNotNull);
    final ids = launch.starts.map((r) => r.requestId).toList();
    expect(ids[0], isNotNull);
    expect(ids[1], ids[0]);
    // Started: the next start is a new one.
    await v.start();
    expect(launch.starts.last.requestId, isNot(ids[0]));
  });

  testWidgets('each_agent_choice_shows_its_logo_and_reads_its_name', (
    tester,
  ) async {
    final v = vm(FakeLaunch());
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: NewAgentScreen(viewModel: v, onStarted: (_) {}),
      ),
    );
    await tester.pumpAndSettle();
    for (final (kind, label) in [
      ('claude', 'Claude Code'),
      ('codex', 'Codex'),
    ]) {
      final chip = find.byKey(Key('agent-$kind'));
      final logo = tester.widget<ProviderLogo>(
        find.descendant(of: chip, matching: find.byType(ProviderLogo)),
      );
      expect(logo.kind, AgentKind.parse(kind));
      expect(
        find.descendant(of: chip, matching: find.text(label)),
        findsOneWidget,
      );
      await tester.tap(chip);
      await tester.pump();
      expect(tester.widget<ChoiceChip>(chip).showCheckmark, isFalse);
      expect(
        find.descendant(of: chip, matching: find.byType(ProviderLogo)),
        findsOneWidget,
        reason: 'selected, the logo stays',
      );
    }
  });

  testWidgets('start_stays_above_the_keyboard', (tester) async {
    final v = vm(FakeLaunch());
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: NewAgentScreen(viewModel: v, onStarted: (_) {}),
      ),
    );
    await tester.pumpAndSettle();
    // The keyboard takes the lower 300 logical pixels of the 780.
    tester.view.viewInsets = FakeViewPadding(bottom: 300 * 3);
    await tester.pumpAndSettle();
    final start = tester.getRect(find.byKey(const Key('start-agent')));
    expect(start.bottom, lessThanOrEqualTo(780 - 300));
  });

  testWidgets('new_agent_offers_a_terminal_and_starts_a_shell', (tester) async {
    final launch = FakeLaunch();
    final v = vm(launch);
    StartedAgent? started;
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: NewAgentScreen(viewModel: v, onStarted: (s) => started = s),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Terminal'), findsOneWidget);
    expect(find.byIcon(Icons.terminal), findsOneWidget);
    await tester.tap(find.text('/w/site'));
    await tester.tap(find.text('Terminal'));
    await tester.pump();
    expect(
      find.byKey(const Key('first-message')),
      findsNothing,
      reason: 'a shell has no one to tell',
    );
    await tester.tap(find.byKey(const Key('start-agent')));
    await tester.pumpAndSettle();
    expect(launch.starts.single.cwd, '/w/site');
    expect(launch.starts.single.kind, 'shell');
    expect(launch.starts.single.template, isNull);
    expect(started?.terminal, 't9');
    expect(started?.sendWhenReady, isNull);
  });

  test('the_first_message_goes_once_the_new_agent_is_ready', () async {
    final backend = FakeBackend();
    final source = FakeSource([
      onMachine('m1', agent('t9', phase: Phase.needsYou)),
    ]);
    final agents = StreamController<List<MachineAgent>>();
    final v = ChatViewModel(
      backend: backend,
      source: _Streamed(source, agents.stream),
      initial: source.list.single,
      toasts: Toasts(),
      sendWhenReady: 'fix the build',
    )..start();
    agents.add([onMachine('m1', agent('t9', phase: Phase.needsYou))]);
    await pumpEventQueue();
    expect(backend.sent, isEmpty, reason: 'not into a trust prompt');
    expect(v.draft, 'fix the build', reason: 'visible while it waits');
    agents.add([onMachine('m1', agent('t9', phase: Phase.idle))]);
    await pumpEventQueue();
    agents.add([onMachine('m1', agent('t9', phase: Phase.idle))]);
    await pumpEventQueue();
    expect(backend.sent, ['fix the build']);
    v.dispose();
  });

  group('with a share', () {
    const share = ShareReceipt(
      id: 's1',
      text: 'look',
      items: [
        SharedItem(name: 'a.png', mime: 'image/png', path: '/x', size: 3),
      ],
    );

    testWidgets('a_share_disables_terminal_with_reason_and_shows_the_strip', (
      tester,
    ) async {
      final v = vm(FakeLaunch());
      await tester.pumpWidget(
        MaterialApp(
          theme: PocketTheme.current(),
          home: NewAgentScreen(viewModel: v, onStarted: (_) {}, share: share),
        ),
      );
      await tester.pumpAndSettle();
      final terminal = find.widgetWithText(ChoiceChip, 'Terminal');
      expect(tester.widget<ChoiceChip>(terminal).onSelected, isNull);
      expect(
        find.text('A terminal has no chat for what you shared'),
        findsOneWidget,
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('new-agent-share'))).data,
        'Shared: 1 file and text - it waits in the new chat',
      );
    });

    test('a_share_never_becomes_the_first_message', () async {
      final launch = FakeLaunch();
      final v = vm(launch);
      await v.load();
      v.folder = '/w/app';
      v.choice = const LaunchChoice.agent('claude');
      final s = await v.start();
      expect(s!.sendWhenReady, isNull);
      expect(launch.starts.single.message, isNull);
    });
  });
}

class _Streamed extends FakeSource {
  _Streamed(FakeSource s, this.stream) : super(s.list);
  final Stream<List<MachineAgent>> stream;

  @override
  Stream<List<MachineAgent>> get agents => stream;
}
