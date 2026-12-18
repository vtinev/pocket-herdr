import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/data/wire/ask.dart';
import 'package:pocketdevdesk/ui/home/agent_card.dart' show formatAge;
import 'package:pocketdevdesk/ui/home/ask_card.dart';
import 'package:pocketdevdesk/ui/projects/project_logo.dart';
import 'package:pocketdevdesk/ui/home/home_screen.dart';
import 'package:pocketdevdesk/ui/home/home_view_model.dart';
import 'package:pocketdevdesk/ui/notify/notify_policy.dart';
import 'package:pocketdevdesk/ui/shell/hold_button.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/home_fakes.dart';

Future<HomeViewModel> model(List<MachineAgent> list, {Toasts? toasts}) async {
  final m = HomeViewModel(
    source: sourceOf(list),
    prefs: MemoryPrefs(),
    toasts: toasts ?? Toasts(),
  );
  await m.load();
  return m;
}

Widget app(HomeViewModel m, {void Function(MachineAgent)? onOpen}) =>
    MaterialApp(
      theme: PocketTheme.current(),
      home: HomeScreen(viewModel: m, onOpen: onOpen ?? (_) {}),
    );

void main() {
  _cardsKeepTheirPlace();
  testWidgets('plus_starts_a_new_agent', (tester) async {
    final m = await model([]);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: HomeScreen(viewModel: m, onOpen: (_) {}, onNew: () => opened++),
      ),
    );
    await tester.tap(find.byTooltip('New agent'));
    expect(opened, 1);
  });

  testWidgets('a_machine_whose_ovchar_is_down_is_named_not_hidden', (
    tester,
  ) async {
    final source = sourceOf([])..ovcharDown = ['Desk'];
    final m = HomeViewModel(
      source: source,
      prefs: MemoryPrefs(),
      toasts: Toasts(),
    );
    await m.load();
    await tester.pumpWidget(app(m));
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const Key('ovchar-down'))).data,
      "Ovchar isn't running on Desk. Start it from New agent.",
    );
    expect(find.textContaining('Add a machine'), findsNothing);
  });

  testWidgets('renders_needs_you_card_with_command', (tester) async {
    final a = onMachine(
      'a',
      agent(
        't1',
        phase: Phase.needsYou,
        title: 'Refactor auth',
        ask: ask(command: 'rm -rf build/', risk: Risk.high),
      ),
    );
    final m = await model([a]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    expect(find.text('Agents'), findsOneWidget);
    expect(find.text('Needs you'), findsWidgets);
    expect(find.text('Refactor auth'), findsOneWidget);
    expect(find.text('rm -rf build/'), findsOneWidget);
    expect(
      find.byType(HoldButton),
      findsOneWidget,
      reason: 'the primary choice of a risky ask is a hold',
    );
    expect(find.widgetWithText(OutlinedButton, 'No'), findsOneWidget);
  });

  testWidgets('approvals_on_a_risky_ask_and_standing_permissions_need_a_hold', (
    tester,
  ) async {
    Ask withChoices(Risk risk) => Ask(
      id: 'a',
      kind: AskKind.permission,
      subject: 'Run',
      command: 'x',
      risk: risk,
      choices: const [
        Choice(id: '1', label: 'Yes', primary: true),
        Choice(id: '2', label: 'Yes, and switch to auto mode', primary: false),
        Choice(
          id: '3',
          label: "Yes, and don't ask again for this",
          primary: false,
        ),
        Choice(id: '4', label: 'No', primary: false),
      ],
    );
    final normal = onMachine(
      'a',
      agent('t1', phase: Phase.needsYou, ask: withChoices(Risk.normal)),
    );
    await tester.pumpWidget(app(await model([normal])));
    await tester.pump();
    expect(
      find.byType(HoldButton),
      findsNWidgets(2),
      reason: 'standing permissions hold even for a normal command',
    );
    // Long labels stack as tiles: a tap for Yes and No, a hold for the rest.
    expect(
      find.descendant(
        of: find.byType(AskCard),
        matching: find.widgetWithText(InkWell, 'Yes'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AskCard),
        matching: find.widgetWithText(InkWell, 'No'),
      ),
      findsOneWidget,
    );
    final high = onMachine(
      'a',
      agent('t1', phase: Phase.needsYou, ask: withChoices(Risk.high)),
    );
    await tester.pumpWidget(app(await model([high])));
    await tester.pump();
    expect(
      find.byType(HoldButton),
      findsNWidgets(3),
      reason: 'every yes holds on a risky command',
    );
    expect(
      find.descendant(
        of: find.byType(AskCard),
        matching: find.widgetWithText(InkWell, 'No'),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'cards are keyed by agent so a reorder never moves a tap to another agent',
    (tester) async {
      final a = onMachine('a', agent('t1', phase: Phase.needsYou, ask: ask()));
      await tester.pumpWidget(app(await model([a])));
      await tester.pump();
      expect(find.byKey(const ValueKey('a/t1')), findsOneWidget);
      expect(find.byKey(const ValueKey('ask/a1')), findsOneWidget);
    },
  );

  testWidgets('a normal ask answers with a tap', (tester) async {
    final a = onMachine('a', agent('t1', phase: Phase.needsYou, ask: ask()));
    final src = sourceOf([a]);
    final m = HomeViewModel(
      source: src,
      prefs: MemoryPrefs(),
      toasts: Toasts(),
    );
    await m.load();
    await tester.pumpWidget(app(m));
    await tester.pump();
    expect(find.byType(HoldButton), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pump();
    expect(src.answers, [('t1', '1')]);
  });

  testWidgets('tapping a card opens its chat', (tester) async {
    final a = onMachine('a', agent('t1', phase: Phase.working, title: 'Build'));
    MachineAgent? opened;
    await tester.pumpWidget(app(await model([a]), onOpen: (x) => opened = x));
    await tester.pump();
    await tester.tap(find.text('Build'));
    expect(opened?.agent.terminal, 't1');
  });

  testWidgets('a stale card says why and cannot be answered', (tester) async {
    final a = onMachine(
      'a',
      agent('t1', phase: Phase.needsYou, ask: ask()),
      stale: true,
      reason: 'Offline',
    );
    await tester.pumpWidget(app(await model([a])));
    await tester.pump();
    expect(find.text('Offline'), findsWidgets);
    final yes = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Yes'),
    );
    expect(yes.onPressed, isNull);
  });

  testWidgets('switching the sort shows the sections of that mode', (
    tester,
  ) async {
    final a = onMachine('a', agent('t1', cwd: '/w/zeta'));
    await tester.pumpWidget(app(await model([a])));
    await tester.pump();
    await tester.tap(find.text('Projects'));
    await tester.pump();
    expect(find.text('zeta · 1'), findsOneWidget);
    await tester.tap(find.text('Machines'));
    await tester.pump();
    expect(find.text('machine a · 1'), findsOneWidget);
  });

  testWidgets('long_titles_ellipsize_without_overflow', (tester) async {
    final long = 'x' * 120;
    final list = [
      for (var i = 0; i < 40; i++)
        onMachine(
          'm${i % 3}',
          agent(
            't$i',
            title: long,
            phase: i % 5 == 0
                ? Phase.needsYou
                : Phase.values[i % Phase.values.length],
            cwd: '/w/${'p' * 80}$i',
            ask: i % 5 == 0
                ? ask(
                    command: 'echo ${'long ' * 60}',
                    risk: i % 10 == 0 ? Risk.high : Risk.normal,
                  )
                : null,
          ),
          stale: i % 7 == 0,
          reason: i % 7 == 0 ? 'Offline' : null,
        ),
    ];
    for (final size in const [Size(320, 640), Size(411, 891)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final m = await model(list);
      await tester.pumpWidget(app(m));
      await tester.pump();
      for (final mode in SortMode.values) {
        m.sortMode = mode;
        await tester.pump();
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, -3000),
        );
        await tester.pump();
      }
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });

  test('time in phase reads like a person would say it', () {
    expect(formatAge(const Duration(seconds: 20)), 'now');
    expect(formatAge(const Duration(minutes: 5)), '5m');
    expect(formatAge(const Duration(hours: 3, minutes: 10)), '3h');
    expect(formatAge(const Duration(days: 2)), '2d');
  });

  MachineAgent terminal(String t, {String title = 'build box', Phase? phase}) =>
      onMachine(
        'a',
        agent(
          t,
          kind: AgentKind.shell,
          phase: phase ?? Phase.idle,
          title: title,
          cwd: '/w/app',
          hasChat: false,
        ),
      );

  testWidgets('terminals_are_a_quiet_collapsed_section', (tester) async {
    final m = await model([
      onMachine('a', agent('t1', phase: Phase.working, title: 'Fix login')),
      terminal('t2', title: 'build box'),
      terminal('t3', title: 'logs'),
      terminal('t4', title: 'db'),
    ]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    expect(find.text('Terminals · 3'), findsOneWidget);
    expect(find.text('build box'), findsNothing, reason: 'collapsed');
    expect(find.text('Working · 1'), findsOneWidget);
    expect(find.text('Idle · 3'), findsNothing, reason: 'not agents');

    await tester.tap(find.text('Terminals · 3'));
    await tester.pump();
    expect(find.text('build box'), findsOneWidget);
    expect(find.text('logs'), findsOneWidget);
    expect(find.textContaining('/w/app'), findsWidgets);
    // Last on the board.
    expect(
      tester.getTopLeft(find.text('Terminals · 3')).dy,
      greaterThan(tester.getTopLeft(find.text('Fix login')).dy),
    );

    await tester.tap(find.text('Terminals · 3'));
    await tester.pump();
    expect(find.text('build box'), findsNothing);
  });

  testWidgets('a_terminal_sits_in_its_project_like_herdr_app', (tester) async {
    final m = await model([
      onMachine(
        'a',
        agent('t1', phase: Phase.working, title: 'Fix login', cwd: '/w/app'),
      ),
      terminal('t2', title: 'build box'),
      onMachine(
        'a',
        agent(
          't3',
          kind: AgentKind.shell,
          title: 'site shell',
          cwd: '/w/site',
          hasChat: false,
        ),
      ),
    ]);
    m.sortMode = SortMode.projects;
    await tester.pumpWidget(app(m));
    await tester.pump();
    expect(
      find.text('Terminals · 2'),
      findsNothing,
      reason: 'no separate list',
    );
    expect(find.text('app · 2'), findsOneWidget);
    expect(
      find.text('site · 1'),
      findsOneWidget,
      reason: 'a shell-only project',
    );
    expect(find.text('build box'), findsOneWidget);
    expect(find.text('site shell'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('build box')).dy,
      lessThan(tester.getTopLeft(find.text('site · 1')).dy),
      reason: 'inside its own project',
    );
  });

  testWidgets('a_workspace_logo_comes_from_its_own_folder_only', (
    tester,
  ) async {
    final m = await model([
      // herdr-app's dropkeep workspace, but the agent works in onescan's folder.
      onMachine('a', agent('t1', cwd: '/w/onescan', workspace: 'dropkeep')),
      onMachine('a', agent('t2', cwd: '/w/onescan', workspace: 'onescan')),
      onMachine(
        'a',
        agent(
          't3',
          cwd: '/w/dropkeep/sub',
          projectRoot: '/w/dropkeep',
          workspace: 'dropkeep',
        ),
      ),
      onMachine('a', agent('t4', cwd: '/home/me', workspace: 'wsl-cleanup')),
    ]);
    m.sortMode = SortMode.projects;
    await tester.pumpWidget(app(m));
    await tester.pump();
    String? pathOf(String group) {
      final header = find.ancestor(
        of: find.text(group),
        matching: find.byType(ProjectInfoBuilder),
      );
      return header.evaluate().isEmpty
          ? null
          : tester.widget<ProjectInfoBuilder>(header.first).path;
    }

    expect(pathOf('dropkeep · 2'), '/w/dropkeep');
    expect(pathOf('onescan · 1'), '/w/onescan');
    expect(find.text('wsl-cleanup · 1'), findsOneWidget);
    expect(pathOf('wsl-cleanup · 1'), isNull, reason: 'no folder of its name');
  });

  testWidgets('a_project_on_two_machines_shows_neither_logo', (tester) async {
    final m = await model([
      onMachine('a', agent('t1', cwd: '/w/app')),
      onMachine('b', agent('t2', cwd: '/w/app')),
      onMachine('a', agent('t3', cwd: '/w/site')),
      onMachine('a', agent('t4', cwd: '/w/site')),
    ]);
    m.sortMode = SortMode.projects;
    await tester.pumpWidget(app(m));
    await tester.pump();
    bool hasInfo(String group) => find
        .ancestor(
          of: find.text(group),
          matching: find.byType(ProjectInfoBuilder),
        )
        .evaluate()
        .isNotEmpty;
    expect(find.text('app · 2'), findsOneWidget);
    expect(hasInfo('app · 2'), isFalse, reason: 'not one machine\'s logo');
    expect(hasInfo('site · 2'), isTrue, reason: 'one folder on one machine');
  });

  testWidgets('idle_agents_fold_away_under_what_needs_attention', (
    tester,
  ) async {
    final m = await model([
      onMachine('a', agent('t1', phase: Phase.working, title: 'Fix login')),
      onMachine('a', agent('t2', phase: Phase.idle, title: 'Old refactor')),
      onMachine('a', agent('t3', phase: Phase.idle, title: 'Docs pass')),
    ]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    expect(find.text('Fix login'), findsOneWidget);
    expect(find.text('Idle · 2'), findsOneWidget);
    expect(find.text('Old refactor'), findsNothing, reason: 'folded');

    await tester.tap(find.text('Idle · 2'));
    await tester.pump();
    expect(find.text('Old refactor'), findsOneWidget);
    expect(find.text('Docs pass'), findsOneWidget);
  });

  testWidgets('idle_agents_show_when_they_are_all_there_is', (tester) async {
    final m = await model([
      onMachine('a', agent('t2', phase: Phase.idle, title: 'Old refactor')),
    ]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    expect(find.text('Old refactor'), findsOneWidget);
  });

  testWidgets('a_working_card_keeps_its_activity_to_one_line', (tester) async {
    final m = await model([
      onMachine(
        'a',
        agent(
          't1',
          phase: Phase.working,
          title: 'Fix login',
          activity: 'Reading the session store and the cookie code',
        ),
      ),
    ]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    final t = tester.widget<Text>(find.textContaining('Reading the session'));
    expect(t.maxLines, 1);
  });

  testWidgets('a_terminal_never_needs_you', (tester) async {
    // Even a record that says it does (a wrong or newer pocketd) stays a quiet terminal.
    final wire = Agent.fromJson({
      'terminal': 't2',
      'kind': 'shell',
      'title': 'build box',
      'cwd': '/w',
      'phase': 'needs_you',
      'phase_since_ms': 1,
      'has_chat': false,
    });
    expect(wire.phase, isNot(Phase.needsYou));
    final shell = onMachine('a', wire);
    final m = await model([shell]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    expect(find.text('Needs you · 1'), findsNothing);
    expect(find.text('Terminals · 1'), findsOneWidget);
    expect(m.bulkAllowable, isEmpty);

    // And it announces nothing, even when its phase is forced.
    final forced = onMachine(
      'a',
      Agent(
        terminal: 't3',
        kind: AgentKind.shell,
        title: 'x',
        cwd: '/w',
        phase: Phase.needsYou,
        phaseSinceMs: 1,
        hasChat: false,
      ),
    );
    final p = NotifyPolicy();
    p.update([], DateTime(2026), foreground: false);
    expect(p.update([forced], DateTime(2026), foreground: false), isEmpty);
  });
}

class _LiveSource extends FakeSource {
  _LiveSource(super.list);
  final ctl = StreamController<List<MachineAgent>>();
  @override
  Stream<List<MachineAgent>> get agents => ctl.stream;
}

void _cardsKeepTheirPlace() {
  testWidgets('a card keeps its state when the card above it leaves', (
    tester,
  ) async {
    final a = onMachine('a', agent('t1', phase: Phase.working));
    final b = onMachine('a', agent('t2', phase: Phase.working));
    final src = _LiveSource([a, b]);
    final m = HomeViewModel(
      source: src,
      prefs: MemoryPrefs(),
      toasts: Toasts(),
    );
    await m.load();
    src.ctl.add([a, b]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    final before = tester.element(find.byKey(const ValueKey('a/t2')));
    src.ctl.add([b]);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('a/t1')), findsNothing);
    expect(tester.element(find.byKey(const ValueKey('a/t2'))), same(before));
  });
}
