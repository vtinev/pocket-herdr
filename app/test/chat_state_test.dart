import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/wire/chat_event.dart';

import 'support/chat_fakes.dart';

void main() {
  test('replaces_event_with_same_type_and_id', () {
    var s = const ChatState().apply([
      tool('t1', status: ToolStatus.running),
      agentMsg('m1', 'hi'),
    ], cur(10));
    s = s.apply([tool('t1', status: ToolStatus.ok)], cur(20));
    expect(s.events.length, 2);
    expect(
      (s.events.first as ChatTool).status,
      ToolStatus.ok,
      reason: 'replaced in place, order kept',
    );
    s = s.apply([userMsg('t1', 'same id, other type')], cur(30));
    expect(s.events.length, 3, reason: 'type is part of the key');
  });

  test('reducer_ignores_events_at_or_before_cursor', () {
    final s = const ChatState().apply([agentMsg('a', 'one')], cur(100));
    expect(identical(s.apply([agentMsg('b', 'x')], cur(100)), s), isTrue);
    expect(s.apply([agentMsg('b', 'x')], cur(90)).events.length, 1);
    expect(s.apply([agentMsg('b', 'x')], cur(150)).events.length, 2);
    expect(
      s.apply([agentMsg('b', 'x')], cur(5, 'other.jsonl')).events.length,
      1,
      reason: 'a new file starts over',
    );
  });

  test('newLogFileReplacesEvents', () {
    final s = const ChatState()
        .apply([userMsg('u1', 'old')], cur(10, 'a.jsonl'))
        .apply([userMsg('u2', 'new')], cur(10, 'b.jsonl'));
    expect(s.events.map((e) => (e as ChatMessage).text), ['new']);
    expect(s.cursor, cur(10, 'b.jsonl'));
  });

  test('prepend_keeps_order_without_duplicates', () {
    final s = const ChatState()
        .apply([agentMsg('b', 'newer b'), agentMsg('c', 'c')], cur(50))
        .prepend(
          [agentMsg('a', 'a'), agentMsg('b', 'older b')],
          false,
          start: cur(0),
        );
    expect(s.events.map((e) => e.id), ['a', 'b', 'c']);
    expect(
      (s.events[1] as ChatMessage).text,
      'newer b',
      reason: 'the newer copy wins',
    );
    expect(s.hasOlder, isFalse);
    expect(s.start, cur(0));
  });

  test('roundtrips through json for the cache', () {
    final s = const ChatState(hasOlder: true)
        .apply([userMsg('u', 'hi'), tool('t')], cur(9));
    final back = ChatState.fromJson(s.toJson());
    expect(back.events.map((e) => e.key), s.events.map((e) => e.key));
    expect(back.cursor, cur(9));
    expect(back.hasOlder, isTrue);
  });

  test('trimmed keeps the newest events and forgets the older start', () {
    var s = const ChatState();
    s = s
        .apply([for (var i = 0; i < 10; i++) agentMsg('m$i', '$i')], cur(1))
        .copyWith(start: cur(0), hasOlder: false);
    final t = s.trimmed(4);
    expect(t.events.map((e) => e.id), ['m6', 'm7', 'm8', 'm9']);
    expect(t.start, isNull);
    expect(
      t.cursor,
      isNull,
      reason: 'the next open takes a fresh window instead of resuming past what was dropped',
    );
  });

  test('a snapshot from another log file replaces the conversation instead of merging', () {
    final old = const ChatState().apply([
      agentMsg('x', 'old session'),
    ], cur(10, 'old.jsonl'));
    final s = old.snapshot(
      events: [agentMsg('y', 'new session')],
      cursor: cur(5, 'new.jsonl'),
      start: cur(0, 'new.jsonl'),
      hasOlder: false,
    );
    expect(s.events.map((e) => e.id), ['y']);
  });

  // Seen on the owner's phone: a saved copy out of order (an old message under the newest)
  // stayed that way on every open, since a fresh window was merged into it.
  test('a_fresh_window_replaces_a_saved_copy_without_a_cursor', () {
    final saved = ChatState(
      events: [
        agentMsg('m1', 'one'),
        agentMsg('m3', 'newest'),
        agentMsg('m2', 'old'),
      ],
    ).trimmed(2);
    expect(saved.cursor, isNull, reason: 'a trimmed copy resumes from nothing');
    final s = saved.snapshot(
      events: [agentMsg('m2', 'old'), agentMsg('m3', 'newest')],
      cursor: cur(30),
      start: cur(10),
      hasOlder: true,
    );
    expect(s.events.map((e) => e.id), ['m2', 'm3']);
    expect(s.start, cur(10));
    expect(s.hasOlder, isTrue);
  });

  test('a_snapshot_after_the_saved_cursor_still_merges', () {
    final saved = const ChatState().apply([agentMsg('m1', 'one')], cur(10));
    final s = saved.snapshot(
      events: [agentMsg('m2', 'two')],
      cursor: cur(20),
      start: cur(10),
      hasOlder: false,
    );
    expect(s.events.map((e) => e.id), ['m1', 'm2']);
  });
}
