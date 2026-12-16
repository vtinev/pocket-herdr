import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/services/cache_store.dart';
import 'package:pocketdevdesk/data/services/drafts.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_model.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

/// A PrefStore whose writes wait until the test finishes them, one gate per write.
class GatedPrefs implements PrefStore {
  final values = <String, String>{};

  /// The text of every write, in the order they started.
  final started = <String>[];
  final gates = <Completer<void>>[];

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    started.add(value);
    final gate = Completer<void>();
    gates.add(gate);
    await gate.future;
    values[key] = value;
  }
}

void main() {
  MachineAgent item([String t = 't1']) => onMachine('m1', agent(t));

  ChatViewModel chat(Drafts drafts, [String t = 't1']) => ChatViewModel(
    backend: FakeBackend(),
    source: FakeSource([item(t)]),
    initial: item(t),
    toasts: Toasts(),
    drafts: drafts,
  );

  test('a_draft_outlives_the_app_being_closed', () async {
    final prefs = MemoryPrefs();
    final before = Drafts(prefs);
    await before.load();
    final vm = chat(before);
    vm.edit('half typed');
    chat(before, 't2').edit('other agent');
    vm.pause(); // leaving the chat writes it down
    await before.saved;

    // A new app run: the store is read again from disk.
    final after = Drafts(prefs);
    await after.load();
    expect(chat(after).draft, 'half typed');
    expect(chat(after, 't2').draft, 'other agent');
  });

  test('sending_or_emptying_forgets_the_draft', () async {
    final prefs = MemoryPrefs();
    final drafts = Drafts(prefs);
    await drafts.load();
    final vm = chat(drafts);
    vm.edit('run the tests');
    await vm.send();
    vm.suspend(); // the app going to the background writes too
    await drafts.saved;
    final after = Drafts(prefs);
    await after.load();
    expect(chat(after).draft, '');
    expect(prefs.values['chat.drafts'], '{}', reason: 'nothing left behind');
  });

  test('a_broken_store_starts_empty', () async {
    final prefs = MemoryPrefs()..values['chat.drafts'] = 'not json';
    final drafts = Drafts(prefs);
    await drafts.load();
    expect(chat(drafts).draft, '');
  });

  final k = Drafts.keyOf('m1', 't1');
  const run1 = DraftStamp(runId: 'p10-100', file: 'a.jsonl', title: 'Fix it');
  const run2 = DraftStamp(runId: 'p20-200', file: 'b.jsonl', title: 'New one');

  test(
    'a_legacy_plain_string_loads_as_the_current_draft_with_an_empty_stamp',
    () async {
      final prefs = MemoryPrefs()
        ..values['chat.drafts'] = jsonEncode({k: 'half typed'});
      final drafts = Drafts(prefs);
      await drafts.load();
      final e = drafts.entry(k);
      expect(e.current!.text, 'half typed');
      expect(e.current!.stamp.runId, isNull);
      expect(e.current!.stamp.file, isNull);
      expect(e.current!.stamp.title, isNull);
      expect(e.waiting, isEmpty);
    },
  );

  test('the_stored_value_keeps_the_stamp_and_the_waiting_list', () async {
    final prefs = MemoryPrefs();
    final drafts = Drafts(prefs);
    await drafts.load();
    drafts.setCurrent(k, 'old words', run1);
    drafts.park(k);
    drafts.setCurrent(k, 'new words', run2);
    drafts.save();
    await drafts.saved;
    expect(
      prefs.values['chat.drafts'],
      jsonEncode({
        k: {
          't': 'new words',
          'r': 'p20-200',
          'f': 'b.jsonl',
          'n': 'New one',
          'w': [
            {'t': 'old words', 'r': 'p10-100', 'f': 'a.jsonl', 'n': 'Fix it'},
          ],
        },
      }),
    );
    final after = Drafts(prefs);
    await after.load();
    expect(after.entry(k).current!.text, 'new words');
    expect(after.entry(k).current!.stamp.runId, 'p20-200');
    expect(after.entry(k).waiting.single.text, 'old words');
    expect(after.entry(k).waiting.single.stamp.title, 'Fix it');
  });

  test('null_stamp_fields_and_an_empty_waiting_list_are_left_out', () async {
    final prefs = MemoryPrefs();
    final drafts = Drafts(prefs);
    drafts.setCurrent(k, 'hi', const DraftStamp(runId: 'p1-1'));
    drafts.save();
    await drafts.saved;
    expect(prefs.values['chat.drafts'], '{"m1\\nt1":{"t":"hi","r":"p1-1"}}');
  });

  test('waiting_drafts_keep_their_order_and_leave_one_by_one', () async {
    final drafts = Drafts(MemoryPrefs());
    drafts.setCurrent(k, 'first', run1);
    drafts.park(k);
    drafts.setCurrent(k, 'second', run1);
    drafts.park(k);
    expect(drafts.entry(k).current, isNull);
    expect(
      [for (final d in drafts.entry(k).waiting) d.text],
      ['first', 'second'],
    );
    final second = drafts.entry(k).waiting.last;
    drafts.removeWaiting(k, second);
    expect([for (final d in drafts.entry(k).waiting) d.text], ['first']);
    drafts.removeWaiting(k, second);
    expect([for (final d in drafts.entry(k).waiting) d.text], ['first']);
  });

  test('park_with_no_current_draft_changes_nothing', () async {
    final drafts = Drafts(MemoryPrefs());
    drafts.park(k);
    expect(drafts.entry(k).isEmpty, isTrue);
    expect(drafts.dirty, isFalse);
  });

  test('an_entry_goes_only_when_current_and_waiting_are_both_empty', () async {
    final prefs = MemoryPrefs();
    final drafts = Drafts(prefs);
    drafts.setCurrent(k, 'old', run1);
    drafts.park(k);
    // Blank text: no current draft; the waiting one stays.
    drafts.setCurrent(k, '   ', run2);
    drafts.save();
    await drafts.saved;
    expect(
      prefs.values['chat.drafts'],
      jsonEncode({
        k: {
          't': '',
          'w': [
            {'t': 'old', 'r': 'p10-100', 'f': 'a.jsonl', 'n': 'Fix it'},
          ],
        },
      }),
    );
    drafts.removeWaiting(k, drafts.entry(k).waiting.single);
    drafts.save();
    await drafts.saved;
    expect(prefs.values['chat.drafts'], '{}');
  });

  test('drafts_of_two_machines_with_the_same_terminal_stay_apart', () async {
    final prefs = MemoryPrefs();
    final drafts = Drafts(prefs);
    drafts.setCurrent(Drafts.keyOf('m1', 't1'), 'to m1', run1);
    drafts.setCurrent(Drafts.keyOf('m2', 't1'), 'to m2', run2);
    drafts.save();
    await drafts.saved;
    final after = Drafts(prefs);
    await after.load();
    expect(after.entry(Drafts.keyOf('m1', 't1')).current!.text, 'to m1');
    expect(after.entry(Drafts.keyOf('m2', 't1')).current!.text, 'to m2');
  });

  test('saves_run_one_after_another', () async {
    final prefs = GatedPrefs();
    final drafts = Drafts(prefs);
    drafts.setCurrent(k, 'a', run1);
    drafts.save();
    drafts.setCurrent(k, 'ab', run1);
    drafts.save();
    await pumpEventQueue();
    expect(prefs.started.length, 1, reason: 'the second waits for the first');
    prefs.gates[0].complete();
    await pumpEventQueue();
    expect(prefs.started.length, 2);
    prefs.gates[1].complete();
    await drafts.saved;
    expect(jsonDecode(prefs.values['chat.drafts']!)[k]['t'], 'ab');
  });

  test('an_edit_during_a_write_stays_dirty_until_it_is_written', () async {
    final prefs = GatedPrefs();
    final drafts = Drafts(prefs);
    drafts.setCurrent(k, 'a', run1);
    drafts.save();
    await pumpEventQueue();
    drafts.setCurrent(k, 'ab', run1); // typed while the write is out
    prefs.gates[0].complete();
    await drafts.saved;
    expect(drafts.dirty, isTrue, reason: 'only "a" is on disk');
    drafts.save();
    await pumpEventQueue();
    expect(prefs.started.length, 2);
    prefs.gates[1].complete();
    await drafts.saved;
    expect(drafts.dirty, isFalse);
    expect(jsonDecode(prefs.values['chat.drafts']!)[k]['t'], 'ab');
  });

  test('a_failed_write_is_reported_and_tried_again_by_the_next_save', () async {
    final prefs = GatedPrefs();
    final failures = <Object>[];
    final drafts = Drafts(prefs)..onSaveFailed = failures.add;
    drafts.setCurrent(k, 'a', run1);
    drafts.save();
    await pumpEventQueue();
    prefs.gates[0].completeError(const FileSystemLikeError());
    await drafts.saved; // never throws
    expect(failures, [isA<FileSystemLikeError>()]);
    expect(drafts.dirty, isTrue);
    expect(prefs.values, isEmpty);
    drafts.save(); // nothing new typed: still written again
    await pumpEventQueue();
    expect(prefs.started.length, 2);
    prefs.gates[1].complete();
    await drafts.saved;
    expect(drafts.dirty, isFalse);
    expect(jsonDecode(prefs.values['chat.drafts']!)[k]['t'], 'a');
    expect(failures.length, 1);
  });

  test('a_save_with_nothing_new_writes_nothing', () async {
    final prefs = GatedPrefs();
    final drafts = Drafts(prefs);
    drafts.save();
    drafts.setCurrent(k, 'a', run1);
    drafts.save();
    drafts.save(); // already handed to a write
    drafts.setCurrent(k, 'a', run1); // same text, same stamp: no change
    drafts.save();
    await pumpEventQueue();
    expect(prefs.started.length, 1);
    prefs.gates[0].complete();
    await drafts.saved;
  });
}

class FileSystemLikeError implements Exception {
  const FileSystemLikeError();
}
