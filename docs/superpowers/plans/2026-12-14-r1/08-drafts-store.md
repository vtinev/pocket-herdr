# 08: Drafts store with stamps and a waiting list

Release plan: `docs/superpowers/plans/2026-12-14-reliability.md` §2 "Drafts keep their key and gain a stamp" (store half) and the save rules ("serialize saves through saved ..."). Names from `00-contracts.md` (Draft value, Draft classes).

**Scope:** `app/lib/data/services/drafts.dart` (replaced whole), `app/test/drafts_test.dart` (replaced whole), `app/lib/ui/chat/chat_view_model.dart` (two small edits: the only callers of `Drafts[]` and `Drafts[]=`), `app/lib/app.dart` (one inserted statement: the save-failure toast). Do not touch anything else. Do not commit.

## Prerequisites

None. This plan can run first. Proof that it has not run yet (prints `not yet`):

```sh
grep -q 'class DraftEntry' app/lib/data/services/drafts.dart && echo 'already done' || echo 'not yet'
```

## What changes

Today `Drafts` keeps one plain string per address and `save()` clears its dirty flag before the write. A failed write is never retried and leaves `saved` failed, so every later write chained on it is skipped too.

After this plan:

- The stored value per address is the contract's form: `{"t": text, "r": runId, "f": cursorFile, "n": agentTitle, "w": [ {"t","r","f","n"}, ... ]}`. `r`, `f`, `n` are left out when null, `w` when empty. With no current draft (only waiting ones), `"t"` is `""`.
- The storage key `Drafts.keyOf(machineId, terminal)` and the prefs key `chat.drafts` do not change.
- The chat still behaves exactly as today: it reads `entry(key).current?.text` and writes with an empty stamp. Plan 09 adds the stamping and matching.

## API (exact signatures, all in `app/lib/data/services/drafts.dart`)

```dart
class DraftStamp { const DraftStamp({this.runId, this.file, this.title}); final String? runId; final String? file; final String? title; }
class Draft { const Draft({required this.text, this.stamp = const DraftStamp()}); final String text; final DraftStamp stamp; }
class DraftEntry { const DraftEntry({this.current, this.waiting = const []}); final Draft? current; final List<Draft> waiting; bool get isEmpty; }

class Drafts {
  Drafts(PrefStore prefs);
  Future<void> saved;                              // the last write; never fails
  void Function(Object error)? onSaveFailed;       // the app wires a toast
  bool get dirty;                                  // a change not on disk yet
  Future<void> load();
  static String keyOf(String machineId, String terminal);   // unchanged
  DraftEntry entry(String key);                    // empty entry when none
  void setCurrent(String key, String text, DraftStamp stamp);
  void park(String key);
  Draft? restoreNewest(String key);
  void discardNewest(String key);
  void save();
}
```

`operator []` and `operator []=` are removed.

## Rules

1. A stored value that is a plain JSON string is a legacy draft: it loads as the current draft with an empty stamp (`runId`, `file`, `title` all null) and no waiting drafts.
2. `setCurrent(key, text, stamp)` with blank text (`text.trim().isEmpty`) clears the current draft and keeps the waiting ones.
3. `park(key)` moves the current draft to the END of `waiting`. No current draft: nothing changes (not even `dirty`).
4. `restoreNewest(key)` removes the LAST waiting draft and returns it; `discardNewest(key)` removes it and returns nothing. Both leave the current draft alone. Nothing else ever removes a waiting draft.
5. An address is removed from the store only when its current draft is null AND its waiting list is empty. So an empty store saves as `{}`.
6. Every change that alters what would be written bumps a revision number. Setting the same text with the same stamp is no change.
7. `save()` does nothing when the newest revision was already handed to a write. Otherwise it encodes the store NOW and chains the write on `saved` (`saved = saved.then(...)`), so writes run one after another, never two at once.
8. `dirty` is true until the revision that was actually written is the newest. An edit made while a write is out stays dirty after that write finishes.
9. A failed write: `saved` still completes normally (never with an error), `onSaveFailed` is called with the error, and the next `save()` writes again even if nothing new was typed. Why: today one failed write silently stops all later writes.
10. `load()` never throws: a broken file starts empty, as today.

## Steps

- [x] 1. Replace the whole of `app/test/drafts_test.dart` with the file in "Test file" below. It keeps the three existing tests unchanged and adds the new ones. Then run it; it must FAIL to compile (`setCurrent` / `DraftStamp` do not exist yet):

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/drafts_test.dart) && echo 'UNEXPECTED PASS' || echo 'fails as expected'
  ```

- [x] 2. Replace the whole of `app/lib/data/services/drafts.dart` with the file in "Store file" below. Do not change it.

- [x] 3. In `app/lib/ui/chat/chat_view_model.dart`, constructor body. Find:

  ```dart
      _draft =
          sendWhenReady ??
          drafts?[Drafts.keyOf(initial.machineId, initial.agent.terminal)] ??
          '';
  ```

  Replace with:

  ```dart
      _draft =
          sendWhenReady ??
          drafts
              ?.entry(Drafts.keyOf(initial.machineId, initial.agent.terminal))
              .current
              ?.text ??
          '';
  ```

- [x] 4. Same file, the `draft` setter. Find:

  ```dart
    set draft(String text) {
      _draft = text;
      _drafts?[Drafts.keyOf(machineId, terminal)] = text;
    }
  ```

  Replace with:

  ```dart
    set draft(String text) {
      _draft = text;
      _drafts?.setCurrent(
        Drafts.keyOf(machineId, terminal),
        text,
        const DraftStamp(),
      );
    }
  ```

  These are the only two callers of the old `[]` / `[]=` (checked with `grep -rn 'drafts?\[\|_drafts?\[' app/lib`). Check:

  ```sh
  grep -rn '_drafts?\[\|drafts?\[' app/lib && echo 'OLD CALLER LEFT' || echo ok
  ```

- [x] 5. Run the store tests and the chat tests; all must pass:

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/drafts_test.dart test/chat_view_model_test.dart test/chat_view_models_test.dart)
  ```

  Expected: `All tests passed!` (14 tests in drafts_test.dart). If a store test fails, compare `drafts.dart` with the Store file character by character; do not edit the test.

- [x] 6. In `app/lib/app.dart`, constructor of `AppServices`. Find:

  ```dart
      toasts = Toasts();
      answerer = Answerer(source: agents, toasts: toasts);
  ```

  Replace with:

  ```dart
      toasts = Toasts();
      drafts.onSaveFailed = (_) => toasts.show(
        "Couldn't save your drafts. Trying again when you leave a chat.",
      );
      answerer = Answerer(source: agents, toasts: toasts);
  ```

- [x] 7. Format and analyze. Run `dart format` ONLY on these three files (they are format-clean today). Never run it on `chat_view_model.dart`: that file is not format-clean today and formatting it would change unrelated lines.

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && dart format lib/data/services/drafts.dart test/drafts_test.dart lib/app.dart && flutter analyze)
  ```

  `flutter analyze` must say `No issues found!`. If it reports something in a file you changed, fix the code. Never add `// ignore:` or `// ignore_for_file:`. If it reports an unused import in `chat_view_model.dart`, the edits of steps 3–4 are wrong: redo them.

## Tests and the rule each covers

| Test (in `app/test/drafts_test.dart`) | Rule |
|---|---|
| `a_legacy_plain_string_loads_as_the_current_draft_with_an_empty_stamp` | 1 |
| `the_stored_value_keeps_the_stamp_and_the_waiting_list` (exact JSON) | contract form, 3 |
| `null_stamp_fields_and_an_empty_waiting_list_are_left_out` (exact JSON) | contract form |
| `waiting_drafts_come_back_newest_first` | 3, 4 |
| `park_with_no_current_draft_changes_nothing` | 3, 6 |
| `an_entry_goes_only_when_current_and_waiting_are_both_empty` | 2, 5 |
| `drafts_of_two_machines_with_the_same_terminal_stay_apart` | key unchanged |
| `saves_run_one_after_another` (GatedPrefs: 2nd write starts only after the 1st finishes) | 7 |
| `an_edit_during_a_write_stays_dirty_until_it_is_written` | 8 |
| `a_failed_write_is_reported_and_tried_again_by_the_next_save` | 9 |
| `a_save_with_nothing_new_writes_nothing` | 6, 7 |
| the three existing tests, unchanged | today's behaviour, 10 |

`GatedPrefs` is the controllable PrefStore (interface in `app/lib/data/services/cache_store.dart`): each write waits on its own `Completer` that the test completes or fails. `MemoryPrefs` (in `app/test/support/home_fakes.dart`) is the plain one. No clock, no sleeps: `pumpEventQueue()` only.

## Store file

The whole of `app/lib/data/services/drafts.dart`:

```dart
import 'dart:convert';

import 'cache_store.dart';

/// Which agent a draft was typed for: its run, its conversation (log file) and its
/// title, as the chat knew them at the last edit. All null for a legacy draft.
class DraftStamp {
  const DraftStamp({this.runId, this.file, this.title});

  final String? runId;
  final String? file;
  final String? title;
}

/// Text typed to an agent and not sent.
class Draft {
  const Draft({required this.text, this.stamp = const DraftStamp()});

  final String text;
  final DraftStamp stamp;
}

/// What is kept at one address: the draft in the composer and the drafts waiting to
/// be restored, oldest first.
class DraftEntry {
  const DraftEntry({this.current, this.waiting = const []});

  final Draft? current;
  final List<Draft> waiting;

  bool get isEmpty => current == null && waiting.isEmpty;
}

/// What the person typed to each agent and has not sent, kept across app runs.
/// Typing changes memory only; [save] writes it down, on leaving a chat or the app.
class Drafts {
  Drafts(this._prefs);

  static const _key = 'chat.drafts';
  final PrefStore _prefs;
  final _entries = <String, DraftEntry>{};

  /// Bumped on every change. [_written] is the last revision on disk, [_queued] the
  /// last one handed to a write.
  int _revision = 0;
  int _written = 0;
  int _queued = 0;

  /// The last write, for tests and for a caller that must wait on it. Never fails.
  Future<void> saved = Future.value();

  /// Told when a write fails; the app shows a toast. The next [save] tries again.
  void Function(Object error)? onSaveFailed;

  /// Something changed that is not on disk yet.
  bool get dirty => _revision != _written;

  Future<void> load() async {
    try {
      final raw = await _prefs.read(_key);
      if (raw == null) return;
      final all = jsonDecode(raw) as Map<String, Object?>;
      for (final e in all.entries) {
        final entry = _decodeEntry(e.value);
        if (entry != null && !entry.isEmpty) _entries[e.key] = entry;
      }
    } on Object {
      // A broken file costs drafts, never the app.
    }
  }

  static String keyOf(String machineId, String terminal) =>
      '$machineId\n$terminal';

  /// The drafts kept at [key]; an empty entry when there are none.
  DraftEntry entry(String key) => _entries[key] ?? const DraftEntry();

  /// The composer's text at [key], stamped for the agent it is typed to. Blank text
  /// clears the current draft; the waiting ones stay.
  void setCurrent(String key, String text, DraftStamp stamp) {
    _put(
      key,
      DraftEntry(
        current: text.trim().isEmpty ? null : Draft(text: text, stamp: stamp),
        waiting: entry(key).waiting,
      ),
    );
  }

  /// Moves the current draft to the end of the waiting list. Nothing when there is none.
  void park(String key) {
    final old = entry(key);
    final current = old.current;
    if (current == null) return;
    _put(key, DraftEntry(waiting: [...old.waiting, current]));
  }

  /// Takes the newest waiting draft out of the list and returns it; null when none
  /// waits. The current draft is left as it is: the caller decides where the text goes.
  Draft? restoreNewest(String key) {
    final waiting = entry(key).waiting;
    if (waiting.isEmpty) return null;
    discardNewest(key);
    return waiting.last;
  }

  /// Drops the newest waiting draft for good. Nothing when none waits.
  void discardNewest(String key) {
    final old = entry(key);
    if (old.waiting.isEmpty) return;
    _put(
      key,
      DraftEntry(
        current: old.current,
        waiting: old.waiting.sublist(0, old.waiting.length - 1),
      ),
    );
  }

  void _put(String key, DraftEntry next) {
    final before = jsonEncode(_encodeEntry(entry(key)));
    if (next.isEmpty) {
      _entries.remove(key);
    } else {
      _entries[key] = DraftEntry(
        current: next.current,
        waiting: List.unmodifiable(next.waiting),
      );
    }
    if (jsonEncode(_encodeEntry(entry(key))) != before) _revision++;
  }

  /// Writes the drafts down when something changed since the last write handed out.
  /// Writes run one after another; a failed one is tried again by the next call.
  void save() {
    if (_revision == _queued) return;
    final revision = _revision;
    _queued = revision;
    final text = jsonEncode({
      for (final e in _entries.entries) e.key: _encodeEntry(e.value),
    });
    saved = saved.then((_) async {
      try {
        await _prefs.write(_key, text);
        _written = revision;
      } on Object catch (e) {
        // A newer write already queued carries this one's changes too.
        if (_queued == revision) _queued = _written;
        onSaveFailed?.call(e);
      }
    });
  }

  static Map<String, Object?> _encodeDraft(Draft d) => {
    't': d.text,
    if (d.stamp.runId != null) 'r': d.stamp.runId,
    if (d.stamp.file != null) 'f': d.stamp.file,
    if (d.stamp.title != null) 'n': d.stamp.title,
  };

  static Map<String, Object?> _encodeEntry(DraftEntry e) => {
    ...(e.current == null ? const {'t': ''} : _encodeDraft(e.current!)),
    if (e.waiting.isNotEmpty) 'w': [for (final d in e.waiting) _encodeDraft(d)],
  };

  static Draft? _decodeDraft(Object? v) {
    if (v is! Map) return null;
    final text = v['t'];
    if (text is! String || text.trim().isEmpty) return null;
    return Draft(
      text: text,
      stamp: DraftStamp(
        runId: v['r'] as String?,
        file: v['f'] as String?,
        title: v['n'] as String?,
      ),
    );
  }

  /// A plain string is a legacy draft: the current one, with an empty stamp.
  static DraftEntry? _decodeEntry(Object? v) {
    if (v is String) {
      return v.trim().isEmpty ? null : DraftEntry(current: Draft(text: v));
    }
    if (v is! Map) return null;
    final w = v['w'];
    return DraftEntry(
      current: _decodeDraft(v),
      waiting: List.unmodifiable([
        if (w is List)
          for (final d in w) ?_decodeDraft(d),
      ]),
    );
  }
}
```

## Test file

The whole of `app/test/drafts_test.dart`:

```dart
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/repositories/agents_repository.dart';
import 'package:pocket_herdr/data/services/cache_store.dart';
import 'package:pocket_herdr/data/services/drafts.dart';
import 'package:pocket_herdr/ui/chat/chat_view_model.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';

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

  test('waiting_drafts_come_back_newest_first', () async {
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
    expect(drafts.restoreNewest(k)!.text, 'second');
    expect([for (final d in drafts.entry(k).waiting) d.text], ['first']);
    drafts.discardNewest(k);
    expect(drafts.entry(k).waiting, isEmpty);
    expect(drafts.restoreNewest(k), isNull);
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
    drafts.discardNewest(k);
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
```

## Final check

Run from the repo root. It must print `08 OK` and exit 0.

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && dart format --output=none --set-exit-if-changed lib/data/services/drafts.dart test/drafts_test.dart lib/app.dart)
(cd app && flutter analyze)
(cd app && flutter test test/drafts_test.dart test/chat_view_model_test.dart test/chat_view_models_test.dart)
grep -q 'class DraftStamp' app/lib/data/services/drafts.dart
grep -q 'class DraftEntry' app/lib/data/services/drafts.dart
grep -q 'Draft? restoreNewest(String key)' app/lib/data/services/drafts.dart
grep -q 'drafts.onSaveFailed' app/lib/app.dart
if grep -rn '_drafts?\[\|drafts?\[' app/lib; then echo 'old [] caller left'; exit 1; fi
echo '08 OK'
```
