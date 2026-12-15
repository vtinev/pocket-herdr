# 09: Drafts in the chat: match by run or conversation, the Restore row

Release plan: `docs/superpowers/plans/2026-12-14-reliability.md` §2 "Drafts keep their key and gain a stamp", chat half. Names from `00-contracts.md` (`Agent.runId`, Draft classes).

**Scope:** `app/lib/ui/chat/chat_view_model.dart`, `app/lib/ui/chat/chat_screen.dart`, `app/test/draft_match_test.dart` (new), and `app/test/support/home_fakes.dart` only if step 1 says so. Do not touch anything else. Do not commit.

The release plan names `chat_view_model_test.dart` for these tests; they go in the new `draft_match_test.dart` instead so this plan never edits the same test file as plan 07. The store tests are already in `drafts_test.dart` (plan 08).

## Prerequisites

Plans 08 (drafts store) and 07 (the chat knows `agent.runId` and detects a replaced or ended agent) are done. This command must print `ready`:

```sh
grep -q 'class DraftEntry' app/lib/data/services/drafts.dart && grep -q 'final String? runId' app/lib/data/wire/agent.dart && grep -rq 'This agent has ended' app/lib/ui/chat && echo ready
```

## Rules

1. Opening a chat (the `ChatViewModel` constructor) looks at the stored current draft of the address (`drafts.entry(key).current`):
   - none: the composer starts empty.
   - the chat starts with a first message (`sendWhenReady != null`): the stored draft is parked (`drafts.park(key)`) and the composer gets the first message, as today.
   - its stamp has no run (`stamp.runId == null`, a legacy draft) or the same run as the agent (`stamp.runId == initial.agent.runId`): it shows at once.
   - another run: FIRST park it in the store, THEN start with an empty composer and remember it in `_matching`. Why park first: text typed before the chat window arrives goes through `setCurrent` and would otherwise overwrite it.
2. The first LIVE chat window (a state from `backend.open` with `stale == false`) decides a draft in `_matching`: if its stamp's `file` is not null, not empty, equals the window's `cursor.file`, and the composer is still empty, take it back with `drafts.restoreNewest(key)` and put its text in the composer (through the `draft` setter, so it is stamped for this run). In every other case it stays in the waiting list. Either way `_matching` becomes null.
   - A saved copy (`stale == true`) decides nothing.
   - An empty `file` is pocketd's "no log found" and matches nothing.
   - An agent with no chat (`!agent.hasChat`) or a chat stream error decides at once, as "no match".
3. Every write of the composer text (`draft` setter) stamps it: `DraftStamp(runId: agent.runId, file: _seenFile, title: agent.title)`, where `_seenFile` is the last non-empty `cursor.file` of a live window. A legacy draft gets its stamp on its next edit this way.
4. `restoreOffer` is the newest waiting draft (`waiting.last`), or null when none waits OR while `_matching` is not null (no Restore row while a draft is being matched). `moreWaiting` is `waiting.length - 1`, never below 0.
5. `restoreDraft()` takes the newest waiting draft out (`restoreNewest`) and puts its text in the composer: alone if the composer is blank, else below the existing text (`'$existing\n$restored'`). It is stamped for the current run (rule 3). The next waiting draft, if any, becomes `restoreOffer`.
6. `discardDraft()` drops the newest waiting draft (`discardNewest`). On screen it is a `HoldButton`: a tap does nothing; there is no Undo.
7. The Restore row in `chat_screen.dart` shows only in the chat view (`_Chat`), above the command suggestions, when `restoreOffer` is not null. Text: `Draft for <title>`, with ` · +N more` when `moreWaiting > 0`; `<title>` is the waiting draft's `stamp.title`, or `an earlier agent` when null. Then a `TextButton` `Restore` and `HoldButton(label: 'Discard', dense: true)`.

## Tests (all in `app/test/draft_match_test.dart`)

| Test | Rule |
|---|---|
| `a_draft_of_the_same_run_shows_at_once` | 1 |
| `a_legacy_draft_shows_at_once_and_is_stamped_on_its_next_edit` | 1, 3 |
| `a_resumed_agent_gets_its_draft_back_at_the_first_live_window` (stale window ignored; run differs, file matches) | 1, 2, 4 |
| `a_draft_of_another_run_and_conversation_waits_for_restore` | 2, 4 |
| `pocketds_empty_file_never_matches` | 2 |
| `text_typed_before_the_window_is_kept_and_the_match_waits_for_restore` | 1 (park first), 2 |
| `a_draft_typed_to_the_new_agent_and_the_old_one_both_survive_a_restart` | 1, 3 |
| `two_waiting_drafts_show_newest_first_then_the_other` | 4, 5, 6 |
| `restore_puts_the_draft_below_text_already_there_stamped_for_this_run` | 5 |
| `a_new_agents_first_message_parks_the_draft_that_was_there` | 1 |
| `an_agent_without_a_chat_offers_the_draft_at_once` | 2 |
| `the_restore_row_names_the_agent_and_how_many_more_wait` (widget) | 7, 5 |
| `discard_needs_the_hold` (widget: a tap keeps both, a 601 ms hold drops the newest) | 6, 7 |

Style copied from `app/test/drafts_test.dart` (view model with `Drafts(MemoryPrefs())`) and `app/test/hold_button_test.dart` `fires_only_after_600ms_hold` (holding with `startGesture` and `tester.pump(duration)`, which is fake time, not the clock).

## Steps

- [x] 1. The tests call `agent('t1', runId: ...)` from `app/test/support/home_fakes.dart`. Check whether that helper already takes `runId` (plan 07 or the wire plan may have added it):

  ```sh
  grep -n 'String? runId' app/test/support/home_fakes.dart
  ```

  If it prints a line, skip to step 2. If it prints nothing, edit `app/test/support/home_fakes.dart`, function `Agent agent(...)`: after the parameter line `  bool hasChat = true,` add `  String? runId,`, and after the argument line `  activity: activity,` (inside `=> Agent(`) add `  runId: runId,`. Then check: `grep -c 'runId' app/test/support/home_fakes.dart` prints `2` or more.

- [x] 2. Create `app/test/draft_match_test.dart` with the content in "Test file" below. Run it; it must FAIL to compile (`restoreOffer` is not defined yet):

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/draft_match_test.dart) && echo 'UNEXPECTED PASS' || echo 'fails as expected'
  ```

- [x] 3. In `app/lib/ui/chat/chat_view_model.dart`, constructor body. Find:

  ```dart
      _draft =
          sendWhenReady ??
          drafts
              ?.entry(Drafts.keyOf(initial.machineId, initial.agent.terminal))
              .current
              ?.text ??
          '';
  ```

  Replace with:

  ```dart
      final kept = _takeDraft(drafts, initial, sendWhenReady);
      _draft = sendWhenReady ?? kept;
  ```

  `_takeDraft` must run even when `sendWhenReady` is set (it parks the old draft), so do not write `sendWhenReady ?? _takeDraft(...)`.

- [x] 4. Same file, the `draft` getter and setter. Find:

  ```dart
    /// The text in the box; kept in [Drafts] so it outlives the app.
    String get draft => _draft;
    set draft(String text) {
      _draft = text;
      _drafts?.setCurrent(
        Drafts.keyOf(machineId, terminal),
        text,
        const DraftStamp(),
      );
    }
  ```

  Replace with (the setter now stamps; the new members follow it):

  ```dart
    /// The text in the box; kept in [Drafts] so it outlives the app, stamped with the
    /// run, conversation and title of the agent it is typed to.
    String get draft => _draft;
    set draft(String text) {
      _draft = text;
      _drafts?.setCurrent(
        Drafts.keyOf(machineId, terminal),
        text,
        DraftStamp(runId: agent.runId, file: _seenFile, title: agent.title),
      );
    }

    /// The conversation (log file) the last live chat window showed.
    String? _seenFile;

    /// A draft of another run, parked until the first live chat window says whether it
    /// is still this conversation.
    Draft? _matching;

    /// The draft the composer starts with. A draft of another run is parked FIRST, so
    /// text typed meanwhile never overwrites it.
    String _takeDraft(Drafts? drafts, MachineAgent initial, String? sendWhenReady) {
      if (drafts == null) return '';
      final key = Drafts.keyOf(initial.machineId, initial.agent.terminal);
      final current = drafts.entry(key).current;
      if (current == null) return '';
      if (sendWhenReady != null) {
        drafts.park(key);
        return '';
      }
      final run = current.stamp.runId;
      if (run == null || run == initial.agent.runId) return current.text;
      drafts.park(key);
      _matching = current;
      return '';
    }

    /// The first live chat window (or none to be had) decides a parked draft: the same
    /// conversation fills a still empty composer; anything else leaves it to the
    /// Restore row.
    void _settleMatching(String? file) {
      final waiting = _matching;
      if (waiting == null) return;
      _matching = null;
      final was = waiting.stamp.file;
      // An empty file is pocketd's "no log found": it matches nothing.
      if (was != null && was.isNotEmpty && was == file && _draft.trim().isEmpty) {
        final back = _drafts?.restoreNewest(Drafts.keyOf(machineId, terminal));
        if (back != null) draft = back.text;
      }
      notifyListeners();
    }

    /// The newest draft waiting to be restored here, for the Restore row; null when none
    /// waits or a parked draft is still being matched.
    Draft? get restoreOffer {
      if (_matching != null) return null;
      final waiting = _drafts?.entry(Drafts.keyOf(machineId, terminal)).waiting;
      return waiting == null || waiting.isEmpty ? null : waiting.last;
    }

    /// How many more drafts wait behind [restoreOffer].
    int get moreWaiting {
      final n = _drafts?.entry(Drafts.keyOf(machineId, terminal)).waiting.length;
      return n == null || n < 2 ? 0 : n - 1;
    }

    /// Puts the newest waiting draft in the composer, below any text already there,
    /// stamped for this agent.
    void restoreDraft() {
      final back = _drafts?.restoreNewest(Drafts.keyOf(machineId, terminal));
      if (back == null) return;
      draft = _draft.trim().isEmpty ? back.text : '$_draft\n${back.text}';
      notifyListeners();
    }

    /// Drops the newest waiting draft for good (behind a hold on screen).
    void discardDraft() {
      _drafts?.discardNewest(Drafts.keyOf(machineId, terminal));
      notifyListeners();
    }
  ```

- [x] 5. Same file, method `_open`. Find:

  ```dart
    void _open() {
      if (!agent.hasChat) return;
      _chat = backend
          .open(machineId, terminal)
          .listen(
            (s) {
              _settleOutbox(s);
              state = _older.over(s, wasFile: state.cursor?.file);
              error = null;
              notifyListeners();
            },
            onError: (Object e) {
              error = e;
              notifyListeners();
            },
          );
    }
  ```

  Replace with:

  ```dart
    void _open() {
      if (!agent.hasChat) {
        _settleMatching(null);
        return;
      }
      _chat = backend
          .open(machineId, terminal)
          .listen(
            (s) {
              _settleOutbox(s);
              state = _older.over(s, wasFile: state.cursor?.file);
              error = null;
              if (!s.stale) {
                final file = s.cursor?.file;
                if (file != null && file.isNotEmpty) _seenFile = file;
                _settleMatching(s.cursor?.file);
              }
              notifyListeners();
            },
            onError: (Object e) {
              error = e;
              _settleMatching(null);
              notifyListeners();
            },
          );
    }
  ```

  If plan 07 changed `_open` so the Find text differs, keep 07's lines and make the same three insertions: the `!agent.hasChat` branch calls `_settleMatching(null)` before `return`; in the data callback, after `error = null;`, the `if (!s.stale) { ... }` block; in `onError`, `_settleMatching(null);` after `error = e;`.

- [x] 6. Analyze the view model and run the new tests. The view-model tests must pass now; only the two widget tests (`the_restore_row_names_the_agent_and_how_many_more_wait`, `discard_needs_the_hold`) still fail because the row is not on screen yet:

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter analyze lib/ui/chat/chat_view_model.dart && flutter test test/draft_match_test.dart)
  ```

  Expected: `+11 -2`. If a view-model test fails, compare your edits with steps 3–5; do not edit the test.

- [x] 7. In `app/lib/ui/chat/chat_screen.dart`, imports. Find:

  ```dart
  import 'chat_view_model.dart';
  ```

  Replace with:

  ```dart
  import 'chat_view_model.dart';
  import '../../data/services/drafts.dart' show Draft;
  ```

- [x] 8. Same file, in `_Chat.build`, the column children above the composer. Find:

  ```dart
          if (vm.suggestions case final list when list.isNotEmpty)
            CommandSuggestions(commands: list, onPick: vm.pick),
  ```

  Replace with:

  ```dart
          if (vm.restoreOffer case final waiting?)
            _RestoreDraftRow(viewModel: vm, waiting: waiting),
          if (vm.suggestions case final list when list.isNotEmpty)
            CommandSuggestions(commands: list, onPick: vm.pick),
  ```

- [x] 9. Same file: add this class directly ABOVE the line `/// What the agent is doing now, under the chat: the first line its screen shows ahead of` (the doc comment of `class _WorkingLine`):

  ```dart
  /// The newest draft typed to another agent at this address: Restore puts it in the
  /// composer, Discard drops it for good, behind a hold (there is no Undo).
  class _RestoreDraftRow extends StatelessWidget {
    const _RestoreDraftRow({required this.viewModel, required this.waiting});

    final ChatViewModel viewModel;
    final Draft waiting;

    @override
    Widget build(BuildContext context) {
      final more = viewModel.moreWaiting;
      return Container(
        width: double.infinity,
        color: Tk.raised,
        padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s4, Tk.s8, Tk.s4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Draft for ${waiting.stamp.title ?? 'an earlier agent'}'
                '${more > 0 ? ' · +$more more' : ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Tk.textSoft, fontSize: 13),
              ),
            ),
            TextButton(
              onPressed: viewModel.restoreDraft,
              child: const Text('Restore'),
            ),
            HoldButton(
              label: 'Discard',
              dense: true,
              onFire: viewModel.discardDraft,
            ),
          ],
        ),
      );
    }
  }
  ```

- [x] 10. Run the new tests, the chat tests and the analyzer:

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/draft_match_test.dart test/drafts_test.dart test/chat_view_model_test.dart test/chat_view_models_test.dart test/chat_screen_test.dart && flutter analyze)
  ```

  All pass and `No issues found!`. Format: run `dart format test/draft_match_test.dart lib/ui/chat/chat_screen.dart` (both are format-clean). Never run `dart format` on `chat_view_model.dart`: it is not format-clean today and would change unrelated lines. Never add `// ignore:`. If the analyzer says `_matching` or `_seenFile` is unused, an edit of step 4 or 5 is missing.

## Test file

The whole of `app/test/draft_match_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/data/models/chat_state.dart';
import 'package:pocket_herdr/data/services/drafts.dart';
import 'package:pocket_herdr/ui/chat/chat_screen.dart';
import 'package:pocket_herdr/ui/chat/chat_view_model.dart';
import 'package:pocket_herdr/ui/shell/hold_button.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

void main() {
  final key = Drafts.keyOf('m1', 't1');
  const oldStamp = DraftStamp(
    runId: 'p1-100',
    file: 'a.jsonl',
    title: 'Old agent',
  );

  Future<(ChatViewModel, FakeBackend)> openChat(
    Drafts drafts, {
    String? runId = 'p2-200',
    String? sendWhenReady,
  }) async {
    final backend = FakeBackend();
    final item = onMachine('m1', agent('t1', runId: runId, title: 'New agent'));
    final vm = ChatViewModel(
      backend: backend,
      source: FakeSource([item]),
      initial: item,
      toasts: Toasts(),
      drafts: drafts,
      sendWhenReady: sendWhenReady,
    )..start();
    await pumpEventQueue();
    return (vm, backend);
  }

  Future<void> window(FakeBackend b, String file, {bool stale = false}) async {
    b.controller.add(ChatState(cursor: cur(10, file), stale: stale));
    await pumpEventQueue();
  }

  test('a_draft_of_the_same_run_shows_at_once', () async {
    final drafts = Drafts(MemoryPrefs())
      ..setCurrent(key, 'mine', const DraftStamp(runId: 'p2-200'));
    final (vm, _) = await openChat(drafts);
    expect(vm.draft, 'mine');
    expect(vm.restoreOffer, isNull);
  });

  test(
    'a_legacy_draft_shows_at_once_and_is_stamped_on_its_next_edit',
    () async {
      final drafts = Drafts(MemoryPrefs())
        ..setCurrent(key, 'old', const DraftStamp());
      final (vm, b) = await openChat(drafts);
      expect(vm.draft, 'old');
      await window(b, 'a.jsonl');
      vm.edit('old!');
      final stamp = drafts.entry(key).current!.stamp;
      expect(stamp.runId, 'p2-200');
      expect(stamp.file, 'a.jsonl');
      expect(stamp.title, 'New agent');
    },
  );

  test(
    'a_resumed_agent_gets_its_draft_back_at_the_first_live_window',
    () async {
      final drafts = Drafts(MemoryPrefs())
        ..setCurrent(key, 'old words', oldStamp);
      final (vm, b) = await openChat(drafts);
      expect(vm.draft, '', reason: 'not yet known to be this conversation');
      expect(
        vm.restoreOffer,
        isNull,
        reason: 'no row while it is being matched',
      );
      await window(b, 'a.jsonl', stale: true); // a saved copy decides nothing
      expect(vm.draft, '');
      await window(b, 'a.jsonl');
      expect(vm.draft, 'old words');
      expect(vm.restoreOffer, isNull);
      expect(drafts.entry(key).waiting, isEmpty);
      expect(drafts.entry(key).current!.stamp.runId, 'p2-200');
    },
  );

  test('a_draft_of_another_run_and_conversation_waits_for_restore', () async {
    final drafts = Drafts(MemoryPrefs())
      ..setCurrent(key, 'old words', oldStamp);
    final (vm, b) = await openChat(drafts);
    await window(b, 'b.jsonl');
    expect(vm.draft, '');
    expect(vm.restoreOffer!.text, 'old words');
    expect(vm.restoreOffer!.stamp.title, 'Old agent');
    expect(vm.moreWaiting, 0);
  });

  test('pocketds_empty_file_never_matches', () async {
    final drafts = Drafts(MemoryPrefs())
      ..setCurrent(key, 'old', const DraftStamp(runId: 'p1-100', file: ''));
    final (vm, b) = await openChat(drafts);
    await window(b, '');
    expect(vm.draft, '');
    expect(vm.restoreOffer!.text, 'old');
  });

  test(
    'text_typed_before_the_window_is_kept_and_the_match_waits_for_restore',
    () async {
      final drafts = Drafts(MemoryPrefs())
        ..setCurrent(key, 'old words', oldStamp);
      final (vm, b) = await openChat(drafts);
      vm.edit('new words');
      await window(b, 'a.jsonl');
      expect(vm.draft, 'new words');
      expect(vm.restoreOffer!.text, 'old words');
    },
  );

  test(
    'a_draft_typed_to_the_new_agent_and_the_old_one_both_survive_a_restart',
    () async {
      final prefs = MemoryPrefs();
      final drafts = Drafts(prefs)..setCurrent(key, 'old words', oldStamp);
      final (vm, b) = await openChat(drafts);
      await window(b, 'b.jsonl');
      vm.edit('new words');
      vm.pause();
      await drafts.saved;
      final after = Drafts(prefs);
      await after.load();
      final (again, _) = await openChat(after);
      expect(again.draft, 'new words');
      expect(again.restoreOffer!.text, 'old words');
    },
  );

  test('two_waiting_drafts_show_newest_first_then_the_other', () async {
    final drafts = Drafts(MemoryPrefs())
      ..setCurrent(key, 'first', oldStamp)
      ..park(key)
      ..setCurrent(
        key,
        'second',
        const DraftStamp(runId: 'p3-300', file: 'c.jsonl'),
      );
    final (vm, b) = await openChat(drafts);
    await window(b, 'b.jsonl');
    expect(vm.restoreOffer!.text, 'second');
    expect(vm.moreWaiting, 1);
    vm.discardDraft();
    expect(vm.restoreOffer!.text, 'first');
    expect(vm.moreWaiting, 0);
    vm.restoreDraft();
    expect(vm.restoreOffer, isNull);
    expect(vm.draft, 'first');
  });

  test(
    'restore_puts_the_draft_below_text_already_there_stamped_for_this_run',
    () async {
      final drafts = Drafts(MemoryPrefs())
        ..setCurrent(key, 'old words', oldStamp);
      final (vm, b) = await openChat(drafts);
      await window(b, 'b.jsonl');
      vm.edit('mine');
      vm.restoreDraft();
      expect(vm.draft, 'mine\nold words');
      expect(drafts.entry(key).current!.text, 'mine\nold words');
      expect(drafts.entry(key).current!.stamp.runId, 'p2-200');
      expect(drafts.entry(key).waiting, isEmpty);
    },
  );

  test('a_new_agents_first_message_parks_the_draft_that_was_there', () async {
    final drafts = Drafts(MemoryPrefs())
      ..setCurrent(key, 'old words', const DraftStamp());
    final (vm, b) = await openChat(drafts, sendWhenReady: 'fix the build');
    expect(b.sent, ['fix the build'], reason: 'the agent was idle');
    expect(vm.restoreOffer!.text, 'old words');
  });

  test('an_agent_without_a_chat_offers_the_draft_at_once', () async {
    final drafts = Drafts(MemoryPrefs())
      ..setCurrent(key, 'old words', oldStamp);
    final backend = FakeBackend();
    final item = onMachine('m1', agent('t1', runId: 'p2-200', hasChat: false));
    final vm = ChatViewModel(
      backend: backend,
      source: FakeSource([item]),
      initial: item,
      toasts: Toasts(),
      drafts: drafts,
    )..start();
    await pumpEventQueue();
    expect(vm.restoreOffer!.text, 'old words');
  });

  Future<(ChatViewModel, Drafts)> openRow(WidgetTester tester) async {
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final drafts = Drafts(MemoryPrefs())
      ..setCurrent(
        key,
        'first words',
        const DraftStamp(runId: 'p1-1', title: 'Old agent'),
      )
      ..park(key)
      ..setCurrent(
        key,
        'second words',
        const DraftStamp(runId: 'p3-3', title: 'Other agent'),
      );
    final backend = FakeBackend();
    final item = onMachine('m1', agent('t1', runId: 'p2-2'));
    final vm = ChatViewModel(
      backend: backend,
      source: FakeSource([item]),
      initial: item,
      toasts: Toasts(),
      drafts: drafts,
    )..start();
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: ChatScreen(viewModel: vm),
      ),
    );
    backend.controller.add(ChatState(cursor: cur(10, 'b.jsonl')));
    await tester.pump();
    await tester.pump();
    return (vm, drafts);
  }

  testWidgets('the_restore_row_names_the_agent_and_how_many_more_wait', (
    tester,
  ) async {
    await openRow(tester);
    expect(find.text('Draft for Other agent · +1 more'), findsOneWidget);
    await tester.tap(find.text('Restore'));
    await tester.pump();
    expect(
      find.text('second words'),
      findsOneWidget,
      reason: 'in the composer',
    );
    expect(find.text('Draft for Old agent'), findsOneWidget);
  });

  testWidgets('discard_needs_the_hold', (tester) async {
    final (vm, drafts) = await openRow(tester);
    final discard = find.byType(HoldButton);
    await tester.tap(discard);
    await tester.pump();
    expect(
      drafts.entry(key).waiting.length,
      2,
      reason: 'a tap discards nothing',
    );
    final hold = await tester.startGesture(tester.getCenter(discard));
    await tester.pump();
    await tester.pump(HoldButton.holdTime + const Duration(milliseconds: 1));
    await hold.up();
    await tester.pump();
    expect(drafts.entry(key).waiting.single.text, 'first words');
    expect(find.text('Draft for Old agent'), findsOneWidget);
    expect(vm.draft, '');
    await tester.pump(const Duration(seconds: 3)); // the tap's hint timer
  });
}
```

## Final check

Run from the repo root. It must print `09 OK` and exit 0.

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && dart format --output=none --set-exit-if-changed test/draft_match_test.dart lib/ui/chat/chat_screen.dart)
(cd app && flutter analyze)
(cd app && flutter test test/draft_match_test.dart test/drafts_test.dart test/chat_view_model_test.dart test/chat_view_models_test.dart test/chat_screen_test.dart)
grep -q 'Draft? get restoreOffer' app/lib/ui/chat/chat_view_model.dart
grep -q 'void restoreDraft()' app/lib/ui/chat/chat_view_model.dart
grep -q 'void discardDraft()' app/lib/ui/chat/chat_view_model.dart
grep -q 'DraftStamp(runId: agent.runId, file: _seenFile, title: agent.title)' app/lib/ui/chat/chat_view_model.dart
grep -q 'class _RestoreDraftRow' app/lib/ui/chat/chat_screen.dart
grep -q "HoldButton(" app/lib/ui/chat/chat_screen.dart
if grep -q 'const DraftStamp()' app/lib/ui/chat/chat_view_model.dart; then echo 'draft setter still writes an empty stamp'; exit 1; fi
echo '09 OK'
```
