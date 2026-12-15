import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/services/drafts.dart';
import 'package:pocketdevdesk/ui/chat/chat_screen.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_model.dart';
import 'package:pocketdevdesk/ui/shell/hold_button.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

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
