import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/data/wire/ask.dart';
import 'package:pocketdevdesk/ui/home/ask_card.dart';
import 'package:pocketdevdesk/ui/home/bulk_sheet.dart';
import 'package:pocketdevdesk/ui/home/home_screen.dart';
import 'package:pocketdevdesk/ui/home/home_view_model.dart';
import 'package:pocketdevdesk/ui/shell/hold_button.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/home_fakes.dart';

/// A source the test can push new agent lists into, and whose answers it can refuse.
class LiveSource implements AgentsSource {
  @override
  List<String> ovcharDown = const [];

  LiveSource(this.list);
  List<MachineAgent> list;
  final ctl = StreamController<List<MachineAgent>>.broadcast();
  final answers = <(String, String)>[];
  final runs = <String?>[];

  /// The ask id each answer carried, in order.
  final askIds = <String?>[];
  final refuse = <String, Object>{};

  /// When set, an answer waits for it: a slow link.
  Completer<void>? gate;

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
    askIds.add(a.agent.ask?.id);
    runs.add(a.agent.runId);
    await gate?.future;
    final e = refuse[a.agent.terminal];
    if (e != null) throw e;
  }

  @override
  Future<void> answerMany(MachineAgent a, List<String> choiceIds) =>
      answer(a, choiceIds.join(','));
}

MachineAgent waiting(
  String t, {
  String? id,
  String command = 'ls -la',
  Risk risk = Risk.normal,
}) => onMachine(
  'a',
  agent(
    t,
    phase: Phase.needsYou,
    title: 'Agent $t',
    ask: ask(id: id ?? 'ask-$t', command: command, risk: risk),
  ),
);

MachineAgent ran(String t, String run) => onMachine(
  'a',
  Agent.fromJson({...waiting(t).agent.toJson(), 'run_id': run}),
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
    final dimmed = find.ancestor(
      of: find.text('rm -rf /'),
      matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity < 1),
    );
    expect(dimmed, findsOneWidget, reason: 'a held row is dimmed');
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

  testWidgets('an_agent_ended_meanwhile_is_counted_as_changed', (tester) async {
    final (m, source, toasts) = await setUp([waiting('t1'), waiting('t2')]);
    source.refuse['t2'] = const NoPrompt();
    await tester.pumpWidget(app(m));
    await tester.pump();
    await tester.tap(find.text('Allow all (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pumpAndSettle();
    expect(toasts.message, 'Allowed 1 · 1 had changed');
  });

  testWidgets('a_new_agent_meanwhile_is_counted_as_changed', (tester) async {
    final (m, source, toasts) = await setUp([waiting('t1'), waiting('t2')]);
    source.refuse['t2'] = const AgentChanged();
    await tester.pumpWidget(app(m));
    await tester.pump();
    await tester.tap(find.text('Allow all (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pumpAndSettle();
    expect(source.answers, [('t1', '1'), ('t2', '1')]);
    expect(toasts.message, 'Allowed 1 · 1 had changed');
  });

  testWidgets('a_replaced_agent_rearms_the_wait_and_is_answered_with_its_run', (
    tester,
  ) async {
    final (m, source, _) = await setUp([ran('t1', 'p1-1'), ran('t2', 'p2-2')]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    await tester.tap(find.text('Allow all (2)'));
    await tester.pumpAndSettle();
    source.push([ran('t1', 'p1-1'), ran('t2', 'p9-9')]);
    await tester.pump();
    await tester.pump();
    await tester.tap(
      find.widgetWithText(FilledButton, 'Allow 2'),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(source.answers, isEmpty, reason: 'a thumb still moving');
    await tester.pump(BulkSheet.settle);
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pumpAndSettle();
    expect(source.runs, ['p1-1', 'p9-9']);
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

  Future<void> open(WidgetTester tester, HomeViewModel m, String label) async {
    await tester.pumpWidget(app(m));
    await tester.pump();
    await tester.tap(find.text(label));
  }

  testWidgets('an_ask_without_a_command_shows_its_subject', (tester) async {
    final edit = onMachine(
      'a',
      agent(
        't3',
        phase: Phase.needsYou,
        ask: const Ask(
          id: 'e',
          kind: AskKind.permission,
          subject: 'Edit lib/main.dart',
          choices: [Choice(id: '1', label: 'Yes', primary: true)],
          risk: Risk.normal,
        ),
      ),
    );
    final (m, _, _) = await setUp([waiting('t1'), waiting('t2'), edit]);
    await open(tester, m, 'Allow all (3)');
    await tester.pumpAndSettle();
    expect(find.text('Edit lib/main.dart'), findsWidgets);
    expect(find.widgetWithText(FilledButton, 'Allow 3'), findsOneWidget);
  });

  testWidgets('an_ask_with_nothing_to_show_is_not_allowed', (tester) async {
    final blank = onMachine(
      'a',
      agent(
        't3',
        phase: Phase.needsYou,
        ask: const Ask(
          id: 'e',
          kind: AskKind.permission,
          subject: '',
          choices: [Choice(id: '1', label: 'Yes', primary: true)],
          risk: Risk.normal,
        ),
      ),
    );
    final (m, source, _) = await setUp([waiting('t1'), waiting('t2'), blank]);
    await open(tester, m, 'Allow all (2)');
    await tester.pumpAndSettle();
    expect(find.text('Open it to see what it asks'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pumpAndSettle();
    expect(source.answers.map((a) => a.$1), ['t1', 't2']);
  });

  testWidgets('a_standing_only_ask_is_listed_but_not_allowed', (tester) async {
    final standing = onMachine(
      'a',
      agent(
        't3',
        phase: Phase.needsYou,
        ask: const Ask(
          id: 's',
          kind: AskKind.permission,
          subject: 'Run',
          command: 'make deploy',
          choices: [
            Choice(id: '1', label: "Yes, and don't ask again", primary: true),
          ],
          risk: Risk.normal,
        ),
      ),
    );
    final (m, source, _) = await setUp([
      waiting('t1'),
      waiting('t2'),
      standing,
    ]);
    await open(tester, m, 'Allow all (2)');
    await tester.pumpAndSettle();
    expect(find.text('make deploy'), findsOneWidget);
    expect(find.text('Needs a hold, answer it on its own'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pumpAndSettle();
    expect(source.answers.map((a) => a.$1), ['t1', 't2']);
  });

  testWidgets('the_confirm_waits_for_the_sheet_to_settle', (tester) async {
    final (m, source, _) = await setUp([waiting('t1'), waiting('t2')]);
    await open(tester, m, 'Allow all (2)');
    await tester.pump();
    await tester.pump(BulkSheet.settle ~/ 2);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Allow 2'),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(source.answers, isEmpty, reason: 'a thumb still moving');
    await tester.pump(BulkSheet.settle);
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pumpAndSettle();
    expect(source.answers.length, 2);
  });

  testWidgets('a_new_waiting_agent_rearms_the_wait', (tester) async {
    final (m, source, _) = await setUp([waiting('t1'), waiting('t2')]);
    await open(tester, m, 'Allow all (2)');
    await tester.pumpAndSettle();
    source.push([waiting('t1'), waiting('t2'), waiting('t3')]);
    await tester.pump();
    await tester.pump();
    await tester.tap(
      find.widgetWithText(FilledButton, 'Allow 3'),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(source.answers, isEmpty);
    await tester.pump(BulkSheet.settle);
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 3'));
    await tester.pumpAndSettle();
    expect(source.answers.map((a) => a.$1), ['t1', 't2', 't3']);
  });

  testWidgets('the_sheet_cannot_be_dismissed_while_sending', (tester) async {
    final (m, source, _) = await setUp([waiting('t1'), waiting('t2')]);
    source.gate = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(theme: PocketTheme.current(), home: const Text('base')),
    );
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(
            MaterialPageRoute<void>(
              builder: (_) => HomeScreen(viewModel: m, onOpen: (_) {}),
            ),
          ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow all (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(FilledButton, 'Allow 2'),
      findsOneWidget,
      reason: 'still open while answers are in flight',
    );
    source.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Allow 2'), findsNothing);
    expect(find.text('Agents'), findsOneWidget, reason: 'home stays');
    expect(find.text('base'), findsNothing);
  });

  testWidgets('a_failed_send_says_what_to_do_next', (tester) async {
    final (m, source, toasts) = await setUp([waiting('t1'), waiting('t2')]);
    source.refuse['t2'] = StateError('link down');
    await open(tester, m, 'Allow all (2)');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pumpAndSettle();
    expect(
      toasts.message,
      "Allowed 1 · 1 couldn't be sent. Check the machine and try again.",
    );
  });

  testWidgets('the_sheet_closes_itself_even_if_covered', (tester) async {
    final (m, source, _) = await setUp([waiting('t1'), waiting('t2')]);
    source.gate = Completer<void>();
    await open(tester, m, 'Allow all (2)');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pump();
    final context = tester.element(find.byType(HomeScreen));
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(content: Text('on top')),
      ),
    );
    await tester.pumpAndSettle();
    source.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('on top'), findsOneWidget, reason: 'the dialog stays');
    expect(find.widgetWithText(FilledButton, 'Allow 2'), findsNothing);
  });

  testWidgets('trusting_a_folder_needs_a_hold_and_is_never_bulk_allowed', (
    tester,
  ) async {
    const no = Choice(id: '1', label: 'No, exit', primary: false);
    const yes = Choice(
      id: '2',
      label: 'Yes, I trust this folder',
      primary: true,
    );
    const trust = Ask(
      id: 'trust',
      kind: AskKind.permission,
      subject: '/work',
      risk: Risk.high,
      choices: [no, yes],
    );
    expect(AskCard.needsHold(yes, true), isTrue);
    expect(AskCard.needsHold(no, true), isFalse);

    final (m, _, _) = await setUp([
      waiting('t1'),
      waiting('t2'),
      onMachine(
        'a',
        agent('t3', phase: Phase.needsYou, title: 'Fresh', ask: trust),
      ),
    ]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    expect(m.bulkAllowable.map((a) => a.agent.terminal), ['t1', 't2']);
    expect(m.bulkHeld.map((a) => a.agent.terminal), ['t3']);
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: AskCard(ask: trust, enabled: true, onChoose: (_) {}),
        ),
      ),
    );
    // A long label stacks the choices as tiles, nothing cut off.
    final noButton = find.widgetWithText(InkWell, 'No, exit');
    expect(noButton, findsOneWidget);
    expect(tester.getSize(noButton).height, greaterThanOrEqualTo(48));
    final hold = find.byType(HoldButton);
    expect(tester.getSize(hold).height, 48);
    final label = tester.widget<Text>(
      find.text('Hold: Yes, I trust this folder'),
    );
    expect(label.style!.fontSize, 13);
    // The compact style keeps the app's font, not the platform's.
    final noText = tester.renderObject<RenderParagraph>(
      find.descendant(of: noButton, matching: find.byType(RichText)),
    );
    expect(noText.text.style?.fontFamily, Tk.fontSans);
    expect(
      find.byWidgetPredicate(
        (w) => w is HoldButton && w.label == 'Yes, I trust this folder',
      ),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(FilledButton, 'Yes, I trust this folder'),
      findsNothing,
    );
  });

  const colours = Ask(
    id: 'q',
    kind: AskKind.question,
    subject: 'Which colour should the test banner be?',
    risk: Risk.normal,
    choices: [
      Choice(
        id: '1',
        label: 'Red',
        primary: false,
        detail: 'Bold and attention-grabbing.',
      ),
      Choice(id: '2', label: 'Green', primary: false),
    ],
  );

  testWidgets('a_question_is_never_bulk_allowed_and_needs_no_hold', (
    tester,
  ) async {
    final (m, _, _) = await setUp([
      waiting('t1'),
      waiting('t2'),
      onMachine(
        'a',
        agent('t3', phase: Phase.needsYou, title: 'Asking', ask: colours),
      ),
    ]);
    await tester.pumpWidget(app(m));
    await tester.pump();
    expect(m.bulkAllowable.map((a) => a.agent.terminal), ['t1', 't2']);
    expect(m.bulkHeld.map((a) => a.agent.terminal), isNot(contains('t3')));
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: AskCard(ask: colours, enabled: true, onChoose: (_) {}),
        ),
      ),
    );
    expect(find.byType(HoldButton), findsNothing);
  });

  testWidgets(
    'the_card_shows_the_question_its_options_and_why_one_is_unavailable',
    (tester) async {
      final chosen = <String>[];
      final ask = Ask(
        id: colours.id,
        kind: colours.kind,
        subject: colours.subject,
        risk: colours.risk,
        choices: [
          ...colours.choices,
          const Choice(
            id: '3',
            label: 'Blue',
            primary: false,
            unavailable: 'Answer it at the desk',
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: PocketTheme.current(),
          home: Scaffold(
            body: AskCard(ask: ask, enabled: true, onChoose: chosen.add),
          ),
        ),
      );
      expect(
        find.text('Which colour should the test banner be?'),
        findsOneWidget,
      );
      expect(find.text('Bold and attention-grabbing.'), findsOneWidget);
      expect(find.text('Answer it at the desk'), findsOneWidget);
      await tester.tap(find.text('Red'));
      await tester.tap(find.text('Blue'));
      expect(chosen, [
        '1',
      ], reason: 'an unavailable choice stays, dimmed, and does nothing');
    },
  );

  test('a_choice_without_detail_or_reason_still_parses', () {
    final c = Choice.fromJson({'id': '1', 'label': 'Yes', 'primary': true});
    expect(c.detail, isNull);
    expect(c.unavailable, isNull);
    expect(c.toJson().containsKey('detail'), isFalse);
  });

  testWidgets('short_choices_stay_a_compact_row', (tester) async {
    const ask = Ask(
      id: 'a',
      kind: AskKind.permission,
      subject: 'Run ls?',
      command: 'ls',
      risk: Risk.normal,
      choices: [
        Choice(id: '1', label: 'Yes', primary: true),
        Choice(id: '2', label: 'No', primary: false),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: AskCard(ask: ask, enabled: true, onChoose: (_) {}),
        ),
      ),
    );
    // Compact on the card: 36 dp to see, the touch area stays 48.
    final noButton = find.widgetWithText(OutlinedButton, 'No');
    expect(tester.getSize(noButton).height, lessThanOrEqualTo(48));
    final noBox = find.descendant(
      of: noButton,
      matching: find.byType(Material),
    );
    expect(tester.getSize(noBox.first).height, 36);
    // The compact style keeps the app's font, not the platform's.
    final noText = tester.renderObject<RenderParagraph>(
      find.descendant(of: noButton, matching: find.byType(RichText)),
    );
    expect(noText.text.style?.fontFamily, Tk.fontSans);
  });

  testWidgets('a_question_shows_in_full_with_whole_descriptions', (
    tester,
  ) async {
    final long =
        'Which of these should the phone do when a rename only '
        'changes a phone-side label, because hc cannot rename terminals?';
    final detail =
        'Names always match herdr-app. The stale rename is ignored '
        'and cleared so both apps agree.';
    final ask = Ask(
      id: 'a',
      kind: AskKind.question,
      subject: long,
      risk: Risk.normal,
      choices: [
        Choice(id: '1', label: 'Remove Rename', primary: true, detail: detail),
        const Choice(id: '2', label: 'Keep it', primary: false),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: AskCard(ask: ask, enabled: true, onChoose: (_) {}),
          ),
        ),
      ),
    );
    for (final t in [long, detail]) {
      final p = tester.renderObject<RenderParagraph>(find.text(t));
      expect(p.didExceedMaxLines, isFalse, reason: t);
      expect(p.maxLines, isNull, reason: 'never cut: $t');
    }
  });

  testWidgets('a_risky_choice_is_held_even_on_a_question_card', (tester) async {
    const mislabelled = Ask(
      id: 'q',
      kind: AskKind.question,
      subject: 'Run rm -rf build?',
      risk: Risk.high,
      choices: [
        Choice(id: '1', label: "Yes, and don't ask again", primary: false),
        Choice(id: '2', label: 'No', primary: false),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: AskCard(ask: mislabelled, enabled: true, onChoose: (_) {}),
        ),
      ),
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is HoldButton && w.label == "Yes, and don't ask again",
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(InkWell, 'No'), findsOneWidget);
  });

  testWidgets(
    'an_unavailable_choice_keeps_its_description_and_adds_the_reason',
    (tester) async {
      const ask = Ask(
        id: 'q',
        kind: AskKind.question,
        subject: 'Which?',
        risk: Risk.normal,
        choices: [
          Choice(
            id: '1',
            label: 'Cheese',
            primary: false,
            detail: 'Melted mozzarella.',
            unavailable: 'Answer it at the desk',
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: PocketTheme.current(),
          home: Scaffold(
            body: AskCard(ask: ask, enabled: true, onChoose: (_) {}),
          ),
        ),
      );
      expect(find.text('Melted mozzarella.'), findsOneWidget);
      expect(find.text('Answer it at the desk'), findsOneWidget);
    },
  );

  const toppings = Ask(
    id: 'm',
    kind: AskKind.question,
    subject: 'Which toppings?',
    risk: Risk.normal,
    multi: true,
    choices: [
      Choice(id: '1', label: 'Cheese', primary: false, checked: true),
      Choice(id: '2', label: 'Olives', primary: false),
      Choice(id: '3', label: 'Mushrooms', primary: false),
    ],
  );

  Future<void> show(WidgetTester tester, Widget card) => tester.pumpWidget(
    MaterialApp(
      theme: PocketTheme.current(),
      home: Scaffold(body: SingleChildScrollView(child: card)),
    ),
  );

  testWidgets('ticking_boxes_and_submit_sends_the_set', (tester) async {
    final sent = <List<String>>[];
    final single = <String>[];
    await show(
      tester,
      AskCard(
        ask: toppings,
        enabled: true,
        onChoose: single.add,
        onSubmit: sent.add,
      ),
    );
    // The boxes start as the screen shows them.
    expect(
      tester.widgetList<Checkbox>(find.byType(Checkbox)).map((c) => c.value),
      [true, false, false],
    );
    await tester.tap(find.text('Olives'));
    await tester.pump();
    await tester.tap(find.text('Cheese'));
    await tester.pump();
    await tester.tap(find.text('Mushrooms'));
    await tester.pump();
    expect(sent, isEmpty, reason: 'ticking is local until Submit');
    await tester.tap(find.widgetWithText(FilledButton, 'Submit'));
    expect(sent, [
      ['2', '3'],
    ]);
    expect(single, isEmpty);
  });

  testWidgets('a_ticked_standing_choice_makes_submit_a_hold', (tester) async {
    const risky = Ask(
      id: 'm',
      kind: AskKind.question,
      subject: 'Which?',
      risk: Risk.normal,
      multi: true,
      choices: [
        Choice(id: '1', label: 'Always allow', primary: false),
        Choice(id: '2', label: 'Never', primary: false),
      ],
    );
    await show(
      tester,
      AskCard(ask: risky, enabled: true, onChoose: (_) {}, onSubmit: (_) {}),
    );
    expect(find.byType(HoldButton), findsNothing);
    await tester.tap(find.text('Always allow'));
    await tester.pump();
    expect(find.byType(HoldButton), findsOneWidget);
  });

  testWidgets('a_held_question_choice_still_shows_its_detail', (tester) async {
    const ask = Ask(
      id: 'q',
      kind: AskKind.question,
      subject: 'Which?',
      risk: Risk.normal,
      choices: [
        Choice(
          id: '1',
          label: 'Always green',
          primary: false,
          detail: 'Green from now on.',
          unavailable: 'Answer it at the desk',
        ),
      ],
    );
    await show(tester, AskCard(ask: ask, enabled: true, onChoose: (_) {}));
    expect(find.byType(HoldButton), findsOneWidget);
    expect(find.text('Green from now on.'), findsOneWidget);
    expect(find.text('Answer it at the desk'), findsOneWidget);
  });

  testWidgets('a_tabbed_question_shows_which_tab_it_is', (tester) async {
    const tabbed = Ask(
      id: 't',
      kind: AskKind.question,
      subject: 'Which size?',
      risk: Risk.normal,
      tabs: ['Colour', 'Size', 'Submit'],
      tab: 'Size',
      choices: [Choice(id: '1', label: 'Small', primary: false)],
    );
    await show(tester, AskCard(ask: tabbed, enabled: true, onChoose: (_) {}));
    expect(find.text('Colour'), findsOneWidget);
    expect(find.text('Size'), findsOneWidget);
    expect(find.text('Which size?'), findsOneWidget);
  });

  testWidgets('a_multi_select_tab_moves_on_with_next', (tester) async {
    final sent = <List<String>>[];
    const tab = Ask(
      id: 't',
      kind: AskKind.question,
      subject: 'Which toppings?',
      risk: Risk.normal,
      multi: true,
      tabs: ['Drink', 'Toppings', 'Submit'],
      tab: 'Toppings',
      choices: [Choice(id: '1', label: 'Cheese', primary: false)],
    );
    await show(
      tester,
      AskCard(ask: tab, enabled: true, onChoose: (_) {}, onSubmit: sent.add),
    );
    // The review tab comes next: nothing is submitted to the agent yet.
    await tester.tap(find.widgetWithText(FilledButton, 'Next'));
    expect(sent, [<String>[]]);
  });

  test('agy_always_options_need_a_hold_whatever_the_risk', () {
    Choice c(String label) => Choice(id: '1', label: label, primary: false);
    expect(
      AskCard.needsHold(
        c(
          "Yes, and always allow in this conversation for commands that start with 'touch'",
        ),
        false,
      ),
      isTrue,
    );
    expect(
      AskCard.needsHold(
        c(
          "Yes, and always allow for commands that start with 'touch' (Persist to settings.json)",
        ),
        false,
      ),
      isTrue,
    );
    expect(AskCard.needsHold(c('Yes, run command'), false), isFalse);
    expect(AskCard.needsHold(c('Yes, run command'), true), isTrue);
    expect(AskCard.needsHold(c('No, cancel'), true), isFalse);
    // Codex's folder trust (high risk) words its Yes this way.
    expect(AskCard.needsHold(c('Trust and continue'), true), isTrue);
    expect(AskCard.needsHold(c('Back to Agent Command Center'), true), isFalse);
  });

  testWidgets('a_permission_choice_the_phone_cannot_give_is_dimmed_with_why', (
    tester,
  ) async {
    final chosen = <String>[];
    const ask = Ask(
      id: 'p',
      kind: AskKind.permission,
      subject: 'Run npm test?',
      risk: Risk.normal,
      choices: [
        Choice(id: '1', label: 'Yes', primary: true),
        Choice(
          id: '2',
          label: 'Tell it what to do',
          primary: false,
          unavailable: 'Type it at the desk',
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: AskCard(ask: ask, enabled: true, onChoose: chosen.add),
        ),
      ),
    );
    expect(find.textContaining('Type it at the desk'), findsOneWidget);
    await tester.tap(find.text('Tell it what to do'));
    await tester.tap(find.text('Yes'));
    expect(chosen, ['1']);
  });

  testWidgets('a_long_trust_path_wraps_whole_at_narrow_width_and_large_text', (
    tester,
  ) async {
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
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Twice the text size: more than the app ever allows (it clamps at 1.15).
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: AskCard(ask: trust, enabled: true, onChoose: (_) {}),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull, reason: 'nothing overflows');
    final p = tester.renderObject<RenderParagraph>(find.text(path));
    expect(p.maxLines, isNull);
    expect(p.didExceedMaxLines, isFalse);
    expect(p.overflow, isNot(TextOverflow.ellipsis));
    expect(p.text.toPlainText(), path, reason: 'every character kept');
    expect(find.text('Hold: Yes, I trust this folder'), findsOneWidget);
  });

  testWidgets('a_prompt_turned_risky_after_the_sheet_opened_is_left_out', (
    tester,
  ) async {
    final (m, source, _) = await setUp([waiting('t1'), waiting('t2')]);
    await open(tester, m, 'Allow all (2)');
    await tester.pumpAndSettle();
    source.push([
      waiting('t1'),
      waiting('t2', id: 'ask-t2-new', command: 'rm -rf /', risk: Risk.high),
    ]);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 1'));
    await tester.pumpAndSettle();
    expect(source.answers, [('t1', '1')]);
  });

  testWidgets('a_prompt_changed_after_the_sheet_opened_shows_and_rearms', (
    tester,
  ) async {
    final (m, source, _) = await setUp([
      waiting('t1'),
      waiting('t2', command: 'echo old'),
    ]);
    await open(tester, m, 'Allow all (2)');
    await tester.pumpAndSettle();
    source.push([
      waiting('t1'),
      waiting('t2', id: 'ask-t2-new', command: 'echo new'),
    ]);
    await tester.pump();
    await tester.pump();
    expect(find.text('echo old'), findsNothing);
    expect(find.text('echo new'), findsWidgets);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Allow 2'),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(source.answers, isEmpty, reason: 'the confirm waits again');
    await tester.pump(BulkSheet.settle);
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pumpAndSettle();
    expect(source.askIds, ['ask-t1', 'ask-t2-new']);
  });

  testWidgets('a_prompt_changed_while_sending_is_answered_as_confirmed', (
    tester,
  ) async {
    final (m, source, _) = await setUp([waiting('t1'), waiting('t2')]);
    await open(tester, m, 'Allow all (2)');
    await tester.pumpAndSettle();
    source.gate = Completer<void>();
    await tester.tap(find.widgetWithText(FilledButton, 'Allow 2'));
    await tester.pump();
    source.push([
      waiting('t1'),
      waiting('t2', id: 'ask-t2-new', command: 'echo new'),
    ]);
    await tester.pump();
    source.gate!.complete();
    await tester.pumpAndSettle();
    // The id confirmed is the one sent: pocketd refuses it if the screen moved on.
    expect(source.askIds, ['ask-t1', 'ask-t2']);
  });
}
