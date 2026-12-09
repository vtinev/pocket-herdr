import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/data/repositories/agents_repository.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/ui/home/agent_card.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';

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
}
