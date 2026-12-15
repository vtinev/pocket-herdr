import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/chat/chat_screen.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_model.dart';
import 'package:pocketdevdesk/ui/home/agent_card.dart';
import 'package:pocketdevdesk/ui/home/answerer.dart';
import 'package:pocketdevdesk/ui/home/ask_card.dart';
import 'package:pocketdevdesk/ui/home/home_view_model.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

/// A source whose answers wait for [gate] when it is set, then refuse like [FakeSource].
class _Gated extends FakeSource {
  _Gated(super.list);
  Completer<void>? gate;

  @override
  Future<void> answer(MachineAgent a, String choiceId) async {
    await gate?.future;
    await super.answer(a, choiceId);
  }
}

MachineAgent waiting({
  String terminal = 't',
  String id = 'a1',
  int since = 1000,
  bool stale = false,
}) => onMachine(
  'a',
  agent(
    terminal,
    phase: Phase.needsYou,
    since: since,
    ask: ask(id: id),
  ),
  stale: stale,
);

void main() {
  test(
    'an_unconfirmed_answer_keeps_its_reason_until_the_prompt_changes',
    () async {
      final a = waiting();
      final source = FakeSource([a])..answerError = const Unconfirmed();
      final answerer = Answerer(source: source, toasts: Toasts());
      expect(answerer.refusalFor(a), isNull);
      expect(await answerer.answer(a, '1'), AnswerOutcome.failed);
      expect(answerer.refusalFor(a), "Couldn't confirm; look again");
      expect(
        answerer.refusalFor(waiting()),
        "Couldn't confirm; look again",
        reason: 'a fresh copy of the same prompt keeps the reason',
      );
      expect(
        answerer.refusalFor(waiting(id: 'a2')),
        isNull,
        reason: 'another prompt',
      );
      expect(
        answerer.refusalFor(waiting(since: 2000)),
        isNull,
        reason: 'the same words asked again are a new prompt',
      );
      expect(
        answerer.refusalFor(waiting(terminal: 't2')),
        isNull,
        reason: 'another agent',
      );
    },
  );

  test('pocketds_own_words_are_kept', () async {
    final a = waiting();
    final source = FakeSource([a])
      ..answerError = const Unconfirmed(
        "Couldn't tell if it was sent. Check the desk.",
      );
    final answerer = Answerer(source: source, toasts: Toasts());
    await answerer.answer(a, '1');
    expect(
      answerer.refusalFor(a),
      "Couldn't tell if it was sent. Check the desk.",
    );
  });

  test('a_second_tap_in_flight_says_still_sending', () async {
    final a = waiting();
    final source = _Gated([a])..gate = Completer<void>();
    final toasts = Toasts();
    final answerer = Answerer(source: source, toasts: toasts);
    final first = answerer.answer(a, '1');
    expect(await answerer.answer(a, '2'), AnswerOutcome.failed);
    expect(answerer.refusalFor(a), 'Still sending the first answer');
    expect(toasts.message, isNull, reason: 'the card says it; no toast');
    source.gate!.complete();
    expect(await first, AnswerOutcome.ok);
    expect(source.answers, [('t', '1')], reason: 'the second tap sent nothing');
    expect(answerer.askFor(a), isNull);
  });

  test('a_failed_first_answer_replaces_still_sending', () async {
    final a = waiting();
    final source = _Gated([a])
      ..gate = Completer<void>()
      ..answerError = const Unconfirmed();
    final answerer = Answerer(source: source, toasts: Toasts());
    final first = answerer.answer(a, '1');
    await answerer.answer(a, '2');
    source.gate!.complete();
    await first;
    expect(answerer.refusalFor(a), "Couldn't confirm; look again");
  });

  test('the_next_answer_clears_the_reason_when_it_starts', () async {
    final a = waiting();
    final source = _Gated([a])..answerError = const Unconfirmed();
    final answerer = Answerer(source: source, toasts: Toasts());
    await answerer.answer(a, '1');
    expect(answerer.refusalFor(a), isNotNull);
    source
      ..answerError = null
      ..gate = Completer<void>();
    final next = answerer.answer(a, '1');
    expect(answerer.isAnswering(a), isTrue);
    expect(
      answerer.refusalFor(a),
      isNull,
      reason: 'cleared at the start, not the end',
    );
    source.gate!.complete();
    expect(await next, AnswerOutcome.ok);
    expect(answerer.refusalFor(a), isNull);
  });

  test('a_stale_machine_keeps_its_reason', () async {
    final a = waiting(stale: true);
    final toasts = Toasts();
    final answerer = Answerer(source: FakeSource([a]), toasts: toasts);
    expect(await answerer.answer(a, '1'), AnswerOutcome.failed);
    const why = 'machine a is not reachable, so it cannot be answered.';
    expect(answerer.refusalFor(a), why);
    expect(toasts.message, why, reason: 'the toast stays');
    expect(
      answerer.refusalFor(waiting()),
      why,
      reason: 'the machine came back but nothing was answered yet',
    );
  });

  test('a_quiet_answer_records_the_reason_without_a_toast', () async {
    final a = waiting();
    final toasts = Toasts();
    final answerer = Answerer(
      source: FakeSource([a])..answerError = const Unconfirmed(),
      toasts: toasts,
    );
    await answerer.answer(a, '1', quiet: true);
    expect(toasts.message, isNull);
    expect(answerer.refusalFor(a), "Couldn't confirm; look again");
  });

  test('a_dropped_link_and_other_failures_say_so', () async {
    final a = waiting();
    final source = FakeSource([a])
      ..answerError = const LinkError(LinkFailure.closed);
    final answerer = Answerer(source: source, toasts: Toasts());
    await answerer.answer(a, '1');
    expect(
      answerer.refusalFor(a),
      "Couldn't tell if it was answered — look again",
    );
    source.answerError = StateError('x');
    await answerer.answer(a, '1');
    expect(answerer.refusalFor(a), "Couldn't send the answer. Try again.");
  });

  test('a_changed_or_gone_prompt_leaves_no_reason', () async {
    for (final error in [const PromptChanged(), const NoPrompt()]) {
      final a = waiting();
      final answerer = Answerer(
        source: FakeSource([a])..answerError = error,
        toasts: Toasts(),
      );
      expect(await answerer.answer(a, '1'), AnswerOutcome.changed);
      expect(answerer.refusalFor(a), isNull, reason: '$error');
    }
  });

  test('a_refusal_notifies_listeners', () async {
    final a = waiting();
    final source = _Gated([a])..gate = Completer<void>();
    final answerer = Answerer(source: source, toasts: Toasts());
    final first = answerer.answer(a, '1');
    var heard = 0;
    answerer.addListener(() => heard++);
    await answerer.answer(a, '2');
    expect(heard, 1);
    source.gate!.complete();
    await first;
  });

  testWidgets('the_card_shows_the_reason_under_the_choices_in_muted_text', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: AskCard(
              ask: ask(),
              enabled: true,
              onChoose: (_) {},
              refusal: 'Still sending the first answer',
            ),
          ),
        ),
      ),
    );
    final why = find.text('Still sending the first answer');
    expect(why, findsOneWidget);
    expect(
      tester.getTopLeft(why).dy,
      greaterThan(tester.getBottomLeft(find.text('No')).dy),
      reason: 'under the choices',
    );
    expect(tester.widget<Text>(why).style?.color, Tk.muted);
  });

  testWidgets('a_card_without_a_refusal_shows_no_line', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: AskCard(ask: ask(), enabled: true, onChoose: (_) {}),
        ),
      ),
    );
    expect(find.byKey(const Key('ask-refusal')), findsNothing);
  });

  test('the_home_list_reads_the_reason', () async {
    final a = waiting();
    final model = HomeViewModel(
      source: FakeSource([a])..answerError = const Unconfirmed(),
      prefs: MemoryPrefs(),
      toasts: Toasts(),
    );
    await model.load();
    await model.answer(a, '1');
    expect(model.refusalFor(a), "Couldn't confirm; look again");
  });

  testWidgets('the_home_card_shows_the_reason', (tester) async {
    final a = waiting();
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: AgentCard(
            item: a,
            now: DateTime(2026, 12, 9),
            onOpen: () {},
            ask: a.agent.ask,
            answering: false,
            onAnswer: (_) {},
            refusal: "Couldn't confirm; look again",
          ),
        ),
      ),
    );
    expect(find.text("Couldn't confirm; look again"), findsOneWidget);
  });

  testWidgets('the_chat_shows_the_reason_under_its_prompt', (tester) async {
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final item = onMachine(
      'm1',
      agent('t1', phase: Phase.needsYou, ask: ask()),
    );
    final vm = ChatViewModel(
      backend: FakeBackend(),
      source: FakeSource([item])..answerError = const Unconfirmed(),
      initial: item,
      toasts: Toasts(),
    )..start();
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: ChatScreen(viewModel: vm),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('ask-refusal')), findsNothing);
    await tester.tap(find.text('Yes'));
    await tester.pump();
    await tester.pump();
    expect(
      find.text("Couldn't confirm; look again"),
      findsOneWidget,
      reason: 'the chat screen hosts no toast; this is the line on the card',
    );
  });
}
