import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/repositories/launch_repository.dart';
import 'package:pocketdevdesk/data/wire/launch.dart';
import 'package:pocketdevdesk/ui/new_agent/new_agent_screen.dart';
import 'package:pocketdevdesk/ui/new_agent/new_agent_view_model.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/home_fakes.dart';

/// A machine whose pocketd starts agents [launchVia], with one agent and one template.
class _Launch implements LaunchBackend {
  _Launch(this.launchVia);
  LaunchVia launchVia;
  final starts = <StartRequest>[];

  @override
  LaunchVia via(String machineId) => launchVia;

  @override
  Future<Kinds> kinds(String machineId) async => const Kinds(
    agents: [AgentChoice(kind: 'claude', label: 'Claude Code')],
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
    return 'tmux-3';
  }
}

void main() {
  test('hello_says_where_new_agents_start', () {
    expect(LaunchVia.fromHello(null), LaunchVia.hc);
    expect(LaunchVia.fromHello({'pocketd_version': '0.1.0'}), LaunchVia.hc);
    expect(LaunchVia.fromHello({'launch': 'hc'}), LaunchVia.hc);
    expect(LaunchVia.fromHello({'launch': 'tmux'}), LaunchVia.tmux);
    expect(LaunchVia.fromHello({'launch': null}), LaunchVia.none);
    expect(LaunchVia.fromHello({'launch': 'zellij'}), LaunchVia.none);
    expect(LaunchVia.fromHello({'launch': 'ovchar'}), LaunchVia.ovchar);
    expect(
      LaunchVia.fromHello({'backend': 'ovchar', 'launch': null}),
      LaunchVia.ovcharStopped,
    );
  });

  test('the_launch_repository_reads_it_from_the_machines_link', () {
    final feed = FakeFeed();
    final link = feed.add('m1');
    final launch = LaunchRepository(feed: feed);
    expect(launch.via('m1'), LaunchVia.hc, reason: 'no hello yet');
    link.hello = {'launch': 'tmux'};
    expect(launch.via('m1'), LaunchVia.tmux);
    link.hello = {'launch': null};
    expect(launch.via('m1'), LaunchVia.none);
    expect(launch.via('nowhere'), LaunchVia.hc);
  });

  test('ovchar_follows_whether_its_supervisor_runs_after_hello', () async {
    final feed = FakeFeed();
    final link = feed.add('m1');
    link.hello = {'backend': 'ovchar', 'launch': 'ovchar', 'down': <String>[]};
    final launch = LaunchRepository(feed: feed);
    final agents = AgentsRepository(feed: feed, cache: MemoryCache());
    await agents.start();
    await pumpEventQueue();
    expect(launch.via('m1'), LaunchVia.ovchar);
    expect(agents.ovcharDown, isEmpty);

    // The supervisor stops: pocketd says so with an agents update, nothing else changed.
    link.notify('agents.changed', {
      'upsert': <Object?>[],
      'removed': <Object?>[],
      'down': ['ovchar'],
    });
    await pumpEventQueue();
    expect(launch.via('m1'), LaunchVia.ovcharStopped);
    expect(agents.ovcharDown, ['machine m1']);

    link.handlers['supervisor.start'] = (_) => {'started': true};
    await launch.startOvchar('m1');
    expect(launch.via('m1'), LaunchVia.ovchar);
    expect(agents.ovcharDown, isEmpty);
  });

  group('new agent', () {
    NewAgentViewModel newAgent(LaunchVia via) => NewAgentViewModel(
      launch: _Launch(via),
      machines: const [('m1', 'WSL')],
      agents: [onMachine('m1', agent('t1', cwd: '/w/app'))],
    );

    Future<NewAgentViewModel> show(WidgetTester tester, LaunchVia via) async {
      final v = newAgent(via);
      await tester.pumpWidget(
        MaterialApp(
          theme: PocketTheme.current(),
          home: NewAgentScreen(viewModel: v, onStarted: (_) {}),
        ),
      );
      await tester.pumpAndSettle();
      return v;
    }

    test('herdr_core_offers_its_templates', () async {
      final v = newAgent(LaunchVia.hc);
      await v.load();
      expect(v.templates.map((t) => t.name), ['reviewer']);
      expect(v.startOff, isNull);
    });

    test('tmux_has_no_templates_and_starts', () async {
      final v = newAgent(LaunchVia.tmux);
      await v.load();
      expect(v.via, LaunchVia.tmux);
      expect(v.kinds!.agents, isNotEmpty);
      expect(v.templates, isEmpty);
      v
        ..folder = '/w/app'
        ..choice = const LaunchChoice.agent('claude');
      expect(v.canStart, isTrue);
    });

    test('nowhere_to_start_keeps_start_off_with_the_reason', () async {
      final v = newAgent(LaunchVia.none);
      await v.load();
      v
        ..folder = '/w/app'
        ..choice = const LaunchChoice.agent('claude');
      expect(v.canStart, isFalse);
      expect(v.startOff, "This machine can't start agents from the phone.");
      expect(await v.start(), isNull);
    });

    testWidgets('the_screen_hides_templates_for_tmux', (tester) async {
      await show(tester, LaunchVia.tmux);
      expect(find.text('Claude Code'), findsOneWidget);
      expect(find.text('reviewer'), findsNothing);
      expect(find.byKey(const Key('start-off')), findsNothing);
    });

    testWidgets('ovchar_stopped_offers_start_ovchar_then_starts_once', (
      tester,
    ) async {
      final launch = _Launch(LaunchVia.ovcharStopped);
      final vm = NewAgentViewModel(
        launch: launch,
        machines: const [('m1', 'WSL')],
        agents: [onMachine('m1', agent('t1', cwd: '/w/app'))],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: PocketTheme.current(),
          home: NewAgentScreen(viewModel: vm, onStarted: (_) {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('reviewer'), findsNothing, reason: 'templates are hc');
      await tester.tap(find.text('/w/app'));
      await tester.tap(find.text('Claude Code'));
      await tester.pump();
      final start = find.byKey(const Key('start-agent'));
      expect(tester.widget<FilledButton>(start).onPressed, isNull);
      expect(
        tester.widget<Text>(find.byKey(const Key('start-off'))).data,
        NewAgentViewModel.ovcharStoppedText,
      );
      launch.launchVia = LaunchVia.ovchar;
      await tester.tap(find.byKey(const Key('start-ovchar')));
      await tester.pumpAndSettle();
      expect(launch.ovcharStarts, 1);
      expect(find.byKey(const Key('start-ovchar')), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('start-summary'))).data,
        'Runs claude in /w/app on WSL as me',
      );
      expect(tester.widget<FilledButton>(start).onPressed, isNotNull);
    });

    testWidgets('the_start_button_stays_dimmed_with_the_reason', (
      tester,
    ) async {
      await show(tester, LaunchVia.none);
      await tester.tap(find.text('/w/app'));
      await tester.tap(find.text('Claude Code'));
      await tester.pump();
      final start = find.byKey(const Key('start-agent'));
      expect(start, findsOneWidget);
      expect(tester.widget<FilledButton>(start).onPressed, isNull);
      expect(
        tester.widget<Text>(find.byKey(const Key('start-off'))).data,
        "This machine can't start agents from the phone.",
      );
      expect(find.text('reviewer'), findsOneWidget);
    });
  });
}
