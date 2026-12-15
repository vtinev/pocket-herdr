import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/home/agent_card.dart';
import 'package:pocketdevdesk/ui/home/terminal_row.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/home_fakes.dart';

Future<void> show(
  WidgetTester tester,
  MachineAgent item, {
  required List<String> taps,
  bool answered = false,
}) => tester.pumpWidget(
  MaterialApp(
    theme: PocketTheme.current(),
    home: Scaffold(
      body: AgentCard(
        item: item,
        now: DateTime(2026, 12, 9),
        onOpen: () => taps.add('chat'),
        onOpenScreen: () => taps.add('screen'),
        ask: null,
        answering: false,
        onAnswer: (_) {},
      ),
    ),
  ),
);

void main() {
  testWidgets('a_needs_you_agent_without_a_prompt_says_open_it', (
    tester,
  ) async {
    final taps = <String>[];
    final blind = onMachine(
      'a',
      agent('t1', phase: Phase.needsYou, title: 'Fix it'),
    );
    await show(tester, blind, taps: taps);
    expect(find.text('Needs you — open it to answer'), findsOneWidget);
    await tester.tap(find.text('Needs you — open it to answer'));
    expect(taps, ['screen'], reason: 'the real prompt is on the screen view');
  });

  testWidgets('a_prompt_that_was_just_answered_does_not_flash_the_line', (
    tester,
  ) async {
    final taps = <String>[];
    final answered = onMachine(
      'a',
      agent('t1', phase: Phase.needsYou, ask: ask()),
    );
    await show(tester, answered, taps: taps);
    expect(find.text('Needs you — open it to answer'), findsNothing);
  });

  testWidgets('a_working_agent_has_no_such_line', (tester) async {
    await show(
      tester,
      onMachine('a', agent('t1', phase: Phase.working)),
      taps: [],
    );
    expect(find.text('Needs you — open it to answer'), findsNothing);
  });

  testWidgets('a_working_agent_quiet_for_hours_reads_as_quiet', (tester) async {
    final now = DateTime(2026, 12, 9).millisecondsSinceEpoch;
    final quiet = Agent.fromJson({
      ...agent('t1', phase: Phase.working, since: now - 5 * 3600000).toJson(),
      'active_ms': now - 3 * 3600000,
    });
    await show(tester, onMachine('a', quiet), taps: []);
    expect(find.textContaining('quiet 3h'), findsOneWidget);
    final busy = Agent.fromJson({
      ...agent('t1', phase: Phase.working, since: now - 5 * 3600000).toJson(),
      'active_ms': now - 60000,
    });
    await show(tester, onMachine('a', busy), taps: []);
    expect(find.textContaining('quiet'), findsNothing);
    expect(find.textContaining('5h'), findsOneWidget);
  });

  testWidgets('a_stale_card_says_when_its_machine_was_last_seen', (
    tester,
  ) async {
    final item = MachineAgent(
      machineId: 'a',
      machineName: 'WSL',
      agent: agent('t1'),
      stale: true,
      offlineReason: 'Offline',
      seenAt: DateTime(2026, 12, 9).subtract(const Duration(minutes: 12)),
    );
    await show(tester, item, taps: []);
    expect(find.text('Offline · last seen 12m ago'), findsOneWidget);
  });

  testWidgets('a_tmux_pane_says_which_pane_it_is_on_the_card_and_the_row', (
    tester,
  ) async {
    Agent pane(AgentKind kind) => Agent(
      terminal: 'tmux-2',
      kind: kind,
      title: 'proj',
      cwd: '/home/me/proj',
      phase: Phase.idle,
      phaseSinceMs: 1000,
      hasChat: kind != AgentKind.shell,
      backend: 'tmux',
      place: '1:0.0',
    );
    MachineAgent item(AgentKind kind) => MachineAgent(
      machineId: 'a',
      machineName: 'WSL',
      agent: pane(kind),
      stale: false,
    );
    await show(tester, item(AgentKind.claude), taps: []);
    expect(find.textContaining('tmux 1:0.0 · WSL'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: TerminalRow(item: item(AgentKind.shell), onOpen: () {}),
        ),
      ),
    );
    expect(find.text('/home/me/proj · tmux 1:0.0 · WSL'), findsOneWidget);
  });
}
