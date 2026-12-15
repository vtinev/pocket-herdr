# 14. Whole trust paths, partial diff counts, a changed prompt in the bulk sheet

Release plan: `../2026-12-14-reliability.md` §4 third bullet, and the ask_card / diff_view /
bulk_test sentences of "Connection, navigation and approvals".

**Scope:** `app/lib/ui/chat/chat_screen.dart`, `app/lib/ui/chat/widgets/tool_row.dart`,
`app/test/chat_screen_test.dart`, `app/test/bulk_test.dart`.
Do not touch anything else. Do not commit.

## Prerequisites

None. This plan is independent of the other plans in this folder. Plans 13 and 15 also edit
`chat_screen.dart`; find the code below by the quoted text, not by line number. Proof the
files are where this plan expects:

```sh
grep -q "'−\${counts.removed}'" app/lib/ui/chat/widgets/tool_row.dart && grep -q 'child: AskCard(' app/lib/ui/chat/chat_screen.dart && echo ok
```

## What was found (measured on 2b49f85, not guessed)

| Case | Today | This plan |
|---|---|---|
| Home card (`AskCard` in a scrolling list), 167-char folder path, 320×640, text ×2 | Path wraps, nothing cut, no overflow | Regression test only |
| Chat (`AskCard` under the message list), same path, 360×640, text ×1.15 × chat "Larger" 1.3 | `RenderFlex overflowed by 232 pixels`; the hold button is pushed below the screen | Fix in `chat_screen.dart` |
| Cut diff (`truncated: true` with a `diff`) | Row shows `+2 −1` with nothing saying it is partial | Fix in `tool_row.dart` |
| Bulk sheet: a prompt turns risky after the sheet opened | Left out (`Allow 1`, only t1 answered) | Regression test only |
| Bulk sheet: a prompt changes to another normal command after the sheet opened | New command shown, old one gone, Confirm waits `BulkSheet.settle` again, then answers the new ask id | Regression test only |
| Bulk sheet: a prompt changes after Confirm, while answers are going | The ask id confirmed is sent (pocketd refuses it if the screen moved on) | Regression test only |

**No pocketd change.** pocketd already says when a diff was cut: in
`pocketd/crates/agents/src/toolcall.rs`, `tool_event` cuts a diff over 4096 bytes
(`TOOL_OUTPUT_TAIL`) and sets
```rust
    // The phone shows a diff in place of the output: only its own cut counts then.
    let truncated = if diff.is_some() { diff_cut } else { truncated };
```
Every agent (Claude, Codex, agy, OpenCode) builds tool events through `tool_event`. Existing
Rust tests `a_huge_write_shows_the_start_of_its_diff_marked_cut` and
`a_long_result_beside_a_whole_diff_does_not_mark_it_cut` (in `claude/map.rs`) pin it. So on
the phone, `ChatTool.truncated == true` with a non-null `diff` means the diff was cut.

The counts are drawn in `tool_row.dart` (`diffCounts` lives in `diff_view.dart` but is only
called from `tool_row.dart`). Do not change `diff_view.dart`.

## Rules

1. A tool row whose `diff` is not null and whose `truncated` is true shows the muted word
   `partial` right after its `+a −r` counts. A whole diff (`truncated` false) shows no
   `partial`. A row without a diff never shows `partial` (it shows no counts at all).
2. In the chat, the prompt card (`AskCard`) is inside a box at most 45 % of the screen
   height (`MediaQuery.sizeOf(context).height * 0.45`) that scrolls vertically. Nothing in
   the card is cut or ellipsised; a tall card scrolls inside that box, the message list and
   composer stay on screen, and nothing overflows. **Why:** without the box a long folder
   path at large text pushes the hold button and the composer off the screen.
3. Keep the card's `key: ValueKey('ask/${ask.id}')`, `enabled`, `onChoose` and `onSubmit`
   exactly as they are. Do not change `ask_card.dart` or `hold_button.dart`.
4. Bulk sheet behaviour is unchanged; the new tests pin it.

## Test cases

All tests go in existing files. Style to copy: `a_question_shows_in_full_with_whole_descriptions`
in `app/test/bulk_test.dart` (RenderParagraph checks) and `a_cut_diff_says_it_shows_the_start`
in `app/test/chat_screen_test.dart`.

| Test | File | Today | After |
|---|---|---|---|
| `a_long_trust_path_wraps_whole_at_narrow_width_and_large_text` | bulk_test | passes | passes |
| `a_prompt_turned_risky_after_the_sheet_opened_is_left_out` | bulk_test | passes | passes |
| `a_prompt_changed_after_the_sheet_opened_shows_and_rearms` | bulk_test | passes | passes |
| `a_prompt_changed_while_sending_is_answered_as_confirmed` | bulk_test | passes | passes |
| `a_long_trust_path_fits_the_chat_at_narrow_width_and_large_text` | chat_screen_test | FAILS (overflow 232 px) | passes |
| `a_cut_diff_marks_its_counts_partial` | chat_screen_test | FAILS (no `partial`) | passes |
| `a_whole_diff_has_no_partial_mark` | chat_screen_test | passes | passes |

## Steps

Every `sh` block is run from the repo root.

- [x] 1. **bulk_test helpers.** In `app/test/bulk_test.dart`, class `LiveSource`, replace

```dart
  final answers = <(String, String)>[];
  final refuse = <String, Object>{};
```
with
```dart
  final answers = <(String, String)>[];

  /// The ask id each answer carried, in order.
  final askIds = <String?>[];
  final refuse = <String, Object>{};
```
and in its `answer` method replace
```dart
    answers.add((a.agent.terminal, choiceId));
    await gate?.future;
```
with
```dart
    answers.add((a.agent.terminal, choiceId));
    askIds.add(a.agent.ask?.id);
    await gate?.future;
```
Then give the top-level `waiting` function an optional ask id. Replace
```dart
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
```
with
```dart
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
```
Check (all existing tests still pass):
```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/bulk_test.dart)
```

- [x] 2. **bulk_test regression tests.** Paste these four tests inside `main()` of
`app/test/bulk_test.dart`, just before its final closing `}`. They pass today: no production
change for them. The file already imports `flutter/rendering.dart`, `ask.dart`,
`ask_card.dart`, `bulk_sheet.dart` and `dart:async`; `open` and `setUp` are the file's own helpers.

```dart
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
```
Check (all pass, including the four new ones):
```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/bulk_test.dart)
```
If one of the four fails, stop and report it: it means behaviour changed since this plan was
written. Do not edit `bulk_sheet.dart` or `home_view_model.dart` to make it pass.

- [x] 3. **chat_screen_test failing tests.** In `app/test/chat_screen_test.dart` replace the line
```dart
import 'package:flutter_test/flutter_test.dart';
```
with
```dart
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/wire/ask.dart';
```
Then paste these three tests inside `main()`, just before the file's final closing `}`
(`open`, `agent`, `tool`, `cur` and `HoldButton` are already available in this file):

```dart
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
```
Note the minus sign in `'−1'` is U+2212, copied from the existing test
`an edit shows its added and removed counts and the diff`. Keep each test to ONE tool event:
two tool events in a row are folded into a collapsed group and their counts are not found.

Check: the first two FAIL, the third passes.
```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && ! flutter test test/chat_screen_test.dart --plain-name 'a_long_trust_path_fits_the_chat')
(cd app && ! flutter test test/chat_screen_test.dart --plain-name 'a_cut_diff_marks_its_counts_partial')
(cd app && flutter test test/chat_screen_test.dart --plain-name 'a_whole_diff_has_no_partial_mark')
```
The first must fail with `A RenderFlex overflowed`, the second with
`Found 0 widgets with text "partial"`. If either fails for another reason (a compile error,
a missing name), fix the test code, not production code.

- [x] 4. **Mark partial counts.** In `app/lib/ui/chat/widgets/tool_row.dart` replace
```dart
                  Text(
                    '−${counts.removed}',
                    style: TextStyle(color: Tk.danger, fontSize: 13),
                  ),
                ],
```
with
```dart
                  Text(
                    '−${counts.removed}',
                    style: TextStyle(color: Tk.danger, fontSize: 13),
                  ),
                  // Counted from the first 4 KB only: the real numbers are larger.
                  if (t.truncated) ...[
                    const SizedBox(width: Tk.s4),
                    Text(
                      'partial',
                      style: TextStyle(color: Tk.muted, fontSize: 12),
                    ),
                  ],
                ],
```
`counts` is only non-null when `t.diff` is non-null, so this block never shows for an output.
Do not change `diffCounts` or `DiffView`. Leave the "Showing the first 4 KB" line as it is.
Check:
```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/chat_screen_test.dart --plain-name 'partial')
(cd app && flutter test test/chat_screen_test.dart --plain-name 'truncated_output_says_so')
```

- [x] 5. **Let a tall prompt scroll in the chat.** In `app/lib/ui/chat/chat_screen.dart` replace
```dart
        if (ask != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Tk.s12),
            child: AskCard(
              key: ValueKey('ask/${ask.id}'),
              ask: ask,
              enabled: !vm.item.stale && !vm.answering,
              onChoose: vm.answer,
              onSubmit: vm.answerMany,
            ),
          ),
```
with
```dart
        if (ask != null)
          // A tall prompt (a deep folder path at large text) scrolls inside this box
          // instead of pushing the composer off the screen. Nothing in it is cut.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.45,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: Tk.s12),
              child: AskCard(
                key: ValueKey('ask/${ask.id}'),
                ask: ask,
                enabled: !vm.item.stale && !vm.answering,
                onChoose: vm.answer,
                onSubmit: vm.answerMany,
              ),
            ),
          ),
```
If plan 15 already ran, the `AskCard(...)` call has more arguments (for example a refusal
line): keep every argument it has; only the wrapper changes from `Padding` to
`ConstrainedBox` + `SingleChildScrollView`. Do NOT use `Flexible` or `Expanded` here: next to
the message list's `Expanded` it would take half the screen even for a short prompt.
Check:
```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/chat_screen_test.dart)
```
The whole file must pass (it did with this exact change: 49 tests at the time of writing).

- [x] 6. **Format and lint.**
```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && dart format lib/ui/chat/chat_screen.dart lib/ui/chat/widgets/tool_row.dart test/chat_screen_test.dart test/bulk_test.dart)
(cd app && flutter analyze)
(cd app && flutter test test/chat_screen_test.dart test/bulk_test.dart test/open_chat_test.dart test/subagent_test.dart test/model_sheet_test.dart)
```
If `dart format` changes a file, that is expected; re-run the tests after it. If
`flutter analyze` reports something in a file this plan touched, fix the code (for an unused
import, delete the import). Never add `// ignore:` comments. If it reports something in a
file outside the scope line, leave it and mention it in your summary.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/chat_screen_test.dart test/bulk_test.dart test/open_chat_test.dart test/subagent_test.dart)
(cd app && dart format --output=none --set-exit-if-changed lib/ui/chat/chat_screen.dart lib/ui/chat/widgets/tool_row.dart test/chat_screen_test.dart test/bulk_test.dart)
(cd app && flutter analyze)
(cd pocketd && cargo test -p agents a_huge_write_shows_the_start_of_its_diff_marked_cut)
grep -q "'partial'" app/lib/ui/chat/widgets/tool_row.dart
grep -q 'MediaQuery.sizeOf(context).height \* 0.45' app/lib/ui/chat/chat_screen.dart
grep -q 'a_long_trust_path_fits_the_chat_at_narrow_width_and_large_text' app/test/chat_screen_test.dart
grep -q 'a_cut_diff_marks_its_counts_partial' app/test/chat_screen_test.dart
grep -q 'a_whole_diff_has_no_partial_mark' app/test/chat_screen_test.dart
grep -q 'a_long_trust_path_wraps_whole_at_narrow_width_and_large_text' app/test/bulk_test.dart
grep -q 'a_prompt_turned_risky_after_the_sheet_opened_is_left_out' app/test/bulk_test.dart
grep -q 'a_prompt_changed_after_the_sheet_opened_shows_and_rearms' app/test/bulk_test.dart
grep -q 'a_prompt_changed_while_sending_is_answered_as_confirmed' app/test/bulk_test.dart
! grep -n '// ignore' app/lib/ui/chat/chat_screen.dart app/lib/ui/chat/widgets/tool_row.dart
echo "plan 14 ok"
```
