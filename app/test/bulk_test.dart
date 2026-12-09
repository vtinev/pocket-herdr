import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/repositories/agents_repository.dart';
import 'package:pocket_herdr/data/services/pocketd_client.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/data/wire/ask.dart';
import 'package:pocket_herdr/ui/home/home_screen.dart';
import 'package:pocket_herdr/ui/home/home_view_model.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';

import 'support/home_fakes.dart';

/// A source the test can push new agent lists into, and whose answers it can refuse.
class LiveSource implements AgentsSource {
  LiveSource(this.list);
  List<MachineAgent> list;
  final ctl = StreamController<List<MachineAgent>>.broadcast();
  final answers = <(String, String)>[];
  final refuse = <String, Object>{};

  @override
  Stream<List<MachineAgent>> get agents async* {
    yield list;
    yield* ctl.stream;
  }

  void push(List<MachineAgent> l) {
    list = l;
    ctl.add(l);
  }

  @override
  Future<void> answer(MachineAgent a, String choiceId) async {
    answers.add((a.agent.terminal, choiceId));
    final e = refuse[a.agent.terminal];
    if (e != null) throw e;
  }
}

MachineAgent waiting(
  String t, {
  String command = 'ls -la',
  Risk risk = Risk.normal,
}) => onMachine(
  'a',
  agent(
    t,
    phase: Phase.needsYou,
    title: 'Agent $t',
    ask: ask(id: 'ask-$t', command: command, risk: risk),
  ),
);

Future<(HomeViewModel, LiveSource, Toasts)> setUp(
  List<MachineAgent> list,
) async {
  final toasts = Toasts();
  final source = LiveSource(list);
  final m = HomeViewModel(source: source, prefs: MemoryPrefs(), toasts: toasts);
  await m.load();
  return (m, source, toasts);
}

Widget app(HomeViewModel m) => MaterialApp(
  theme: PocketTheme.current(),
  home: HomeScreen(viewModel: m, onOpen: (_) {}),
);

void main() {
  testWidgets('allow_all_shows_with_two_or_more_normal_asks', (tester) async {
    final (m, _, _) = await setUp([waiting('t1'), waiting('t2')]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    expect(find.widgetWithText(TextButton, 'Allow all (2)'), findsOneWidget);

    final (one, _, _) = await setUp([waiting('t1')]);
    await tester.pumpWidget(app(one));
    await tester.pump();
    expect(find.textContaining('Allow all'), findsNothing);
  });

  testWidgets('the_sheet_lists_each_command_live', (tester) async {
    final (m, source, _) = await setUp([
      waiting('t1', command: 'echo one'),
      waiting('t2', command: 'echo two'),
      waiting('t3', command: 'echo three'),
    ]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    await tester.tap(find.text('Allow all (3)'));
    await tester.pumpAndSettle();
    expect(find.text('echo one'), findsWidgets);
    expect(find.widgetWithText(FilledButton, 'Allow 3'), findsOneWidget);

    source.push([waiting('t1', command: 'echo one'), waiting('t3')]);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Allow 2'), findsOneWidget);
    source.push([waiting('t1', command: 'echo one')]);
    await tester.pumpAndSettle();
    expect(find.text('echo two'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Allow 1'), findsOneWidget);
  });

  testWidgets('high_risk_asks_are_listed_but_not_allowed', (tester) async {
    final (m, source, _) = await setUp([
      waiting('t1'),
      waiting('t2'),
      waiting('t3', command: 'rm -rf /', risk: Risk.high),
    ]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    expect(m.bulkAllowable.map((a) => a.agent.terminal), ['t1', 't2']);
    expect(m.bulkHeld.map((a) => a.agent.terminal), ['t3']);
    await tester.tap(find.text('Allow all (2)'));
    await tester.pumpAndSettle();
    expect(find.text('rm -rf /'), findsWidgets);
    expect(find.text('Needs a hold, answer it on its own'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pumpAndSettle();
    expect(source.answers.map((a) => a.$1), ['t1', 't2']);
  });

  testWidgets('confirm_allows_each_with_its_primary_choice', (tester) async {
    final (m, source, toasts) = await setUp([waiting('t1'), waiting('t2')]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    await tester.tap(find.text('Allow all (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pumpAndSettle();
    expect(source.answers, [('t1', '1'), ('t2', '1')]);
    expect(find.widgetWithText(FilledButton, 'Allow 2'), findsNothing);
    expect(toasts.message, 'Allowed 2');
  });

  testWidgets('a_prompt_changed_at_the_desk_is_skipped_and_counted', (
    tester,
  ) async {
    final (m, source, toasts) = await setUp([waiting('t1'), waiting('t2')]);
    source.refuse['t2'] = const PromptChanged();
    await tester.pumpWidget(app(m));
    await tester.pump();
    await tester.tap(find.text('Allow all (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pumpAndSettle();
    expect(source.answers, [('t1', '1'), ('t2', '1')]);
    expect(toasts.message, 'Allowed 1 · 1 had changed');
  });

  testWidgets('nothing_is_sent_without_confirm', (tester) async {
    final (m, source, toasts) = await setUp([waiting('t1'), waiting('t2')]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    await tester.tap(find.text('Allow all (2)'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10)); // the scrim
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Allow 2'), findsNothing);
    expect(source.answers, isEmpty);
    expect(toasts.message, isNull);
  });
}
