# 15. A refused answer says why, and keeps saying it

Executes the release plan's §4 step "A refused answer says why, and keeps saying it"
(`../2026-12-14-reliability.md`). It does NOT include the step "Look for why a first tap is
refused": that stays with someone else.

**Scope.** You may touch only these files:

- `app/lib/ui/home/answerer.dart`
- `app/lib/ui/home/ask_card.dart`
- `app/lib/ui/home/agent_card.dart`
- `app/lib/ui/home/home_view_model.dart`
- `app/lib/ui/home/home_screen.dart`
- `app/lib/ui/chat/chat_view_model.dart`
- `app/lib/ui/chat/chat_screen.dart`
- `app/test/answerer_test.dart` (new)

Do not touch anything else. Do not commit. Never add `// ignore:` comments or
`// ignore_for_file:`; fix the warning instead.

Read `docs/answering.md` once before you start (the "Error codes" table). Nothing in it changes.

## Prerequisites

None. This plan does not depend on any other plan in this folder.

Other plans (14, and the run-id plans) also edit `ask_card.dart`, `answerer.dart` or
`chat_screen.dart`. If those edits are already there, keep them; find the anchors below by
their text, not by line number.

Check that the starting point is as expected:

```sh
grep -q 'if (!_answering.add(key)) return AnswerOutcome.failed;' app/lib/ui/home/answerer.dart && \
grep -q 'bool isAnswering(MachineAgent a) => _answering.contains(_key(a));' app/lib/ui/home/answerer.dart && \
! grep -q 'refusalFor' app/lib/ui/home/answerer.dart && echo OK
```

It must print `OK`.

## What the code does today

`Answerer._send` in `app/lib/ui/home/answerer.dart` shows a refusal only as a toast (gone after
3 s). A tap while another answer to the same prompt is in flight returns
`AnswerOutcome.failed` and shows nothing at all (checked: no toast, no text).

## Behaviour (numbered rules)

1. `Answerer` gets a public method `String? refusalFor(MachineAgent a)`. It returns the words of
   the last refusal for this agent's **current prompt**, or `null`.
2. A refusal is stored per agent (`machineId` + `terminal`) together with the prompt key
   `_key(a)` it was made for. `refusalFor(a)` returns it only when the stored prompt key equals
   `_key(a)` now. So a different `ask.id`, or the same ask with another `phaseSinceMs`, or
   another terminal, gives `null` ("cleared when the prompt changes"). Storing per agent keeps at
   most one entry per agent: a new refusal for the same agent replaces the old one.
3. These outcomes store a refusal, with exactly these words (the same words as the toast):

   | Case in `_send` | Words stored |
   |---|---|
   | `a.stale` | `'${a.machineName} is not reachable, so it cannot be answered.'` |
   | a second tap while this prompt is already being answered (`_answering.add(key)` returns false) | `Still sending the first answer` |
   | `on Unconfirmed catch (e)` | `e.message` |
   | `on LinkError` | `Couldn't tell if it was answered — look again` |
   | `on Object` | `Couldn't send the answer. Try again.` |
   | `on AgentChanged` (only if another plan already added this catch clause) | `A new agent started here` |

4. `PromptChanged` and `NoPrompt` store nothing: the card goes away (`_resolved`).
5. Order inside `_send`, after the stale check and the `_resolved` check:
   FIRST try `_answering.add(key)`; if it returns false, store "Still sending the first answer",
   call `notifyListeners()`, return `AnswerOutcome.failed`. THEN (only when the add succeeded)
   remove this agent's stored refusal, then `notifyListeners()` as today.
   Why: clearing before the in-flight check would let the second tap wipe the first refusal and
   show nothing.
6. The second tap still sends nothing and shows **no toast** (today it shows none; keep it so).
   Every other case keeps its toast exactly as today, and still honours `quiet` for the toast.
7. A refusal is stored even when `quiet` is true (the bulk sheet answers quietly): `quiet` only
   suppresses the toast.
8. Every place that stores a refusal outside the `try` (stale, second tap) calls
   `notifyListeners()` itself. Inside the `try` the existing `finally` already notifies.
9. `AskCard` (`app/lib/ui/home/ask_card.dart`) gets an optional `final String? refusal;`. When
   not null it shows the text as the **last child** of the card's column (below the choices and
   below the "label: why" lines), with `key: const Key('ask-refusal')`, style
   `TextStyle(color: Tk.muted, fontSize: 13)`, top padding `Tk.s8`. When null, nothing is added.
10. The home card and the chat pass the refusal in:
    - `HomeViewModel.refusalFor(MachineAgent a) => _answerer.refusalFor(a);`
    - `AgentCard` gets `this.refusal` / `final String? refusal;` and passes `refusal: refusal` to
      its `AskCard`; `home_screen.dart` passes `refusal: viewModel.refusalFor(item)`.
    - `ChatViewModel` gets `String? get refusal => _answerer.refusalFor(_item);` and
      `chat_screen.dart` passes `refusal: vm.refusal` to the pinned `AskCard`.

Rule-to-test map (all tests are in the new `app/test/answerer_test.dart`, given in full below):

| Rule | Test |
|---|---|
| 1, 2, 3 (Unconfirmed) | `an_unconfirmed_answer_keeps_its_reason_until_the_prompt_changes`, `pocketds_own_words_are_kept` |
| 3 (second tap), 5, 6 | `a_second_tap_in_flight_says_still_sending`, `a_failed_first_answer_replaces_still_sending` |
| 5 (clear at start) | `the_next_answer_clears_the_reason_when_it_starts` |
| 3 (stale) | `a_stale_machine_keeps_its_reason` |
| 7 | `a_quiet_answer_records_the_reason_without_a_toast` |
| 3 (LinkError, Object) | `a_dropped_link_and_other_failures_say_so` |
| 4 | `a_changed_or_gone_prompt_leaves_no_reason` |
| 8 | `a_refusal_notifies_listeners` |
| 9 | `the_card_shows_the_reason_under_the_choices_in_muted_text`, `a_card_without_a_refusal_shows_no_line` |
| 10 | `the_home_list_reads_the_reason`, `the_home_card_shows_the_reason`, `the_chat_shows_the_reason_under_its_prompt` |

The expected values in these tests were computed by running them against a working version of
this change; they all passed there.

## Steps

- [x] 1. **Add the failing unit tests.** Create `app/test/answerer_test.dart` with exactly the
  content of "Test file, part A" below. Check that it fails because `refusalFor` does not exist
  yet:

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/answerer_test.dart) 2>&1 | grep -q "refusalFor" && echo FAILS_AS_EXPECTED
  ```

  It must print `FAILS_AS_EXPECTED`.

- [x] 2. **Make the unit tests pass** in `app/lib/ui/home/answerer.dart`.

  a. Directly after this existing line:

  ```dart
    bool isAnswering(MachineAgent a) => _answering.contains(_key(a));
  ```

  add:

  ```dart

    /// The last refusal for each agent, with the prompt key it was for.
    final _refusals = <String, (String, String)>{};

    static String _agentKey(MachineAgent a) =>
        '${a.machineId}/${a.agent.terminal}';

    /// Why the last answer to this prompt was refused, until the prompt changes or the
    /// next answer starts. Null when nothing was refused.
    String? refusalFor(MachineAgent a) {
      final r = _refusals[_agentKey(a)];
      return r != null && r.$1 == _key(a) ? r.$2 : null;
    }

    void _refuse(MachineAgent a, String why) {
      _refusals[_agentKey(a)] = (_key(a), why);
    }
  ```

  b. Replace the stale branch. Today:

  ```dart
      if (a.stale) {
        if (!quiet) {
          toasts.show(
            '${a.machineName} is not reachable, so it cannot be answered.',
          );
        }
        return AnswerOutcome.failed;
      }
  ```

  becomes:

  ```dart
      if (a.stale) {
        final why =
            '${a.machineName} is not reachable, so it cannot be answered.';
        _refuse(a, why);
        notifyListeners();
        if (!quiet) toasts.show(why);
        return AnswerOutcome.failed;
      }
  ```

  c. Replace the in-flight check (rule 5: this order, do not swap it). Today:

  ```dart
      if (!_answering.add(key)) return AnswerOutcome.failed;
      notifyListeners();
  ```

  becomes:

  ```dart
      if (!_answering.add(key)) {
        _refuse(a, 'Still sending the first answer');
        notifyListeners();
        return AnswerOutcome.failed;
      }
      _refusals.remove(_agentKey(a));
      notifyListeners();
  ```

  d. In the `catch` clauses store the words before the toast:

  ```dart
      } on Unconfirmed catch (e) {
        // The prompt may still be there: keep the card, pocketd pushes what is on screen now.
        _refuse(a, e.message);
        if (!quiet) toasts.show(e.message);
        return AnswerOutcome.failed;
  ```

  ```dart
      } on LinkError {
        // The answer may have landed before the link dropped: never "try again".
        const why = "Couldn't tell if it was answered — look again";
        _refuse(a, why);
        if (!quiet) toasts.show(why);
        return AnswerOutcome.failed;
      } on Object {
        const why = "Couldn't send the answer. Try again.";
        _refuse(a, why);
        if (!quiet) toasts.show(why);
        return AnswerOutcome.failed;
  ```

  If (and only if) the file already has an `on AgentChanged` clause, add
  `_refuse(a, 'A new agent started here');` as its first line. Do not add that clause yourself.
  Leave the `PromptChanged` and `NoPrompt` clauses and the `finally` unchanged.

  Check:

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && dart format lib/ui/home/answerer.dart test/answerer_test.dart && flutter test test/answerer_test.dart test/home_view_model_test.dart)
  ```

  All tests must pass. `home_view_model_test.dart` must still pass unchanged (it already covers
  the toasts).

- [x] 3. **Add the failing card tests.** Append the two tests of "Test file, part B" inside
  `main()` of `app/test/answerer_test.dart` (before its last `}`), and add the imports listed
  there. Check that it fails:

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/answerer_test.dart) 2>&1 | grep -q "refusal" && echo FAILS_AS_EXPECTED
  ```

- [x] 4. **Make the card tests pass** in `app/lib/ui/home/ask_card.dart`.

  a. In the constructor, after `this.onSubmit,` add `this.refusal,`:

  ```dart
      this.onSubmit,
      this.refusal,
    });
  ```

  b. After the field `final ValueChanged<List<String>>? onSubmit;` add:

  ```dart

    /// Why the last answer was refused, shown under the choices until it no longer applies.
    final String? refusal;
  ```

  c. In `build`, the `Column`'s children end with the "A choice the phone cannot give stays,
  dimmed, with why." loop:

  ```dart
                        style: TextStyle(color: Tk.muted, fontSize: 13),
                      ),
                    ),
              ],
  ```

  Insert, as the last children of that same list (just before its closing `],`):

  ```dart
                if (widget.refusal case final why?)
                  Padding(
                    padding: const EdgeInsets.only(top: Tk.s8),
                    child: Text(
                      why,
                      key: const Key('ask-refusal'),
                      style: TextStyle(color: Tk.muted, fontSize: 13),
                    ),
                  ),
  ```

  Check:

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && dart format lib/ui/home/ask_card.dart test/answerer_test.dart && flutter test test/answerer_test.dart test/bulk_test.dart)
  ```

- [x] 5. **Add the failing wiring tests.** Append the three tests of "Test file, part C" inside
  `main()` and add its imports. Check that it fails (compile errors naming `refusal` /
  `refusalFor`):

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/answerer_test.dart) 2>&1 | grep -q "refusal" && echo FAILS_AS_EXPECTED
  ```

- [x] 6. **Wire home and chat.**

  a. `app/lib/ui/home/home_view_model.dart`, directly after
  `bool isAnswering(MachineAgent a) => _answerer.isAnswering(a);` add:

  ```dart

    /// Why the last answer to this prompt was refused, until the prompt changes.
    String? refusalFor(MachineAgent a) => _answerer.refusalFor(a);
  ```

  b. `app/lib/ui/home/agent_card.dart`: in the constructor after `this.info,` add
  `this.refusal,`; after the field `final ProjectInfoBackend? info;` add:

  ```dart

    /// Why the last answer to [ask] was refused; shown under its choices.
    final String? refusal;
  ```

  and in its `AskCard(...)` call, after `onSubmit: onAnswerMany,` add `refusal: refusal,`.

  c. `app/lib/ui/home/home_screen.dart`: in the `AgentCard(...)` call, after
  `answering: viewModel.isAnswering(item),` add `refusal: viewModel.refusalFor(item),`.

  d. `app/lib/ui/chat/chat_view_model.dart`, directly after
  `bool get answering => _answerer.isAnswering(_item);` add:

  ```dart

    /// Why the last answer to [pinnedAsk] was refused, until the prompt changes.
    String? get refusal => _answerer.refusalFor(_item);
  ```

  e. `app/lib/ui/chat/chat_screen.dart`: in the pinned `AskCard(...)` (the one with
  `enabled: !vm.item.stale && !vm.answering,`), after `onSubmit: vm.answerMany,` add
  `refusal: vm.refusal,`.

  Check:

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && dart format lib/ui/home lib/ui/chat/chat_view_model.dart lib/ui/chat/chat_screen.dart test/answerer_test.dart && flutter test test/answerer_test.dart test/agent_card_test.dart test/chat_screen_test.dart)
  ```

  If `the_chat_shows_the_reason_under_its_prompt` fails, the wiring in 6d or 6e is wrong; fix
  the wiring, do not change the test's expected text.

- [x] 7. Run the Final check below. Fix any `flutter analyze` finding in the files of this plan
  (unused import: delete the import). Do not add `// ignore`.

## Test file, part A (step 1: the whole new file)

```dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/repositories/agents_repository.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/services/pocketd_client.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/ui/home/answerer.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';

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
}
```

If another plan has already changed `FakeSource.answer`'s signature (for example an added
named `runId`), make `_Gated.answer` match it and pass the extra argument through to `super`;
change nothing else in the tests.

## Test file, part B (step 3)

Add these imports at the top (keep the list sorted the way `dart format` leaves it):

```dart
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/ui/home/ask_card.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';
```

Add inside `main()`:

```dart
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
```

## Test file, part C (step 5)

Add these imports:

```dart
import 'package:pocket_herdr/ui/chat/chat_screen.dart';
import 'package:pocket_herdr/ui/chat/chat_view_model.dart';
import 'package:pocket_herdr/ui/home/agent_card.dart';
import 'package:pocket_herdr/ui/home/home_view_model.dart';

import 'support/chat_fakes.dart';
```

Add inside `main()`:

```dart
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
```

Notes: `ask()` is a normal-risk permission with choices `Yes` (primary) and `No`, so `Yes` is a
plain button (no hold). The chat screen does not render toasts itself (checked: after the tap
the toast text was not in the widget tree), so `findsOneWidget` is the card's line.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && dart format --set-exit-if-changed lib/ui/home/answerer.dart lib/ui/home/ask_card.dart lib/ui/home/agent_card.dart lib/ui/home/home_view_model.dart lib/ui/home/home_screen.dart lib/ui/chat/chat_view_model.dart lib/ui/chat/chat_screen.dart test/answerer_test.dart)
(cd app && flutter test test/answerer_test.dart test/home_view_model_test.dart test/agent_card_test.dart test/bulk_test.dart test/chat_screen_test.dart test/chat_view_model_test.dart)
(cd app && flutter analyze)
grep -q 'String? refusalFor(MachineAgent a)' app/lib/ui/home/answerer.dart
grep -q "'Still sending the first answer'" app/lib/ui/home/answerer.dart
grep -q 'final String? refusal;' app/lib/ui/home/ask_card.dart
grep -q "Key('ask-refusal')" app/lib/ui/home/ask_card.dart
grep -q 'refusal: viewModel.refusalFor(item)' app/lib/ui/home/home_screen.dart
grep -q 'refusal: refusal' app/lib/ui/home/agent_card.dart
grep -q 'refusal: vm.refusal' app/lib/ui/chat/chat_screen.dart
grep -q 'String? get refusal => _answerer.refusalFor(_item);' app/lib/ui/chat/chat_view_model.dart
! grep -rn 'ignore:' app/lib/ui/home/answerer.dart app/lib/ui/home/ask_card.dart app/test/answerer_test.dart
echo ALL_OK
```

If `dart format --set-exit-if-changed` fails, run `(cd app && dart format <the same files>)` and
run the Final check again. It must end by printing `ALL_OK`.
