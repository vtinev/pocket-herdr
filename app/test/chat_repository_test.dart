import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/repositories/chat_repository.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/wire/chat_event.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

Future<void> settle() => Future<void>.delayed(Duration.zero);

Map<String, Object?> window(
  List<ChatEvent> events,
  int offset, {
  String sub = 's1',
}) => {
  'sub': sub,
  'events': [for (final e in events) e.toJson()],
  'cursor': cur(offset).toJson(),
  'start': cur(0).toJson(),
  'has_older': false,
};

void main() {
  test('a_photo_goes_to_the_agent_as_base64', () async {
    final feed = FakeFeed()..add('m1');
    final link = feed.fakeLinks['m1']!;
    link.handlers['agent.put'] = (p) => {'path': '/files/t1/${p['name']}'};
    final repo = ChatRepository(feed: feed, cache: MemoryChatCache());
    final path = await repo.put(
      'm1',
      't1',
      'shot.jpg',
      Uint8List.fromList([1, 2, 3]),
    );
    expect(path, '/files/t1/shot.jpg');
    expect(link.calls.single.$2['data'], 'AQID');
  });

  test('the_chat_knows_its_model_and_follows_a_switch', () async {
    final feed = FakeFeed()..add('m1');
    final link = feed.fakeLinks['m1']!;
    link.handlers['chat.subscribe'] = (_) => {
      ...window([agentMsg('m1', 'a')], 20),
      'model': 'claude-opus-5-5',
    };
    final cache = MemoryChatCache();
    final repo = ChatRepository(feed: feed, cache: cache);
    final states = <ChatState>[];
    final sub = repo.open('m1', 't1').listen(states.add);
    await settle();
    await settle();
    expect(states.last.model, 'claude-opus-5-5');
    link.notify('chat.events', {
      'sub': 's1',
      'events': [agentMsg('m2', 'b').toJson()],
      'cursor': cur(30).toJson(),
      'model': 'claude-sonnet-5-5',
    });
    await settle();
    expect(states.last.model, 'claude-sonnet-5-5');
    // The saved copy keeps it, so the header is right before the link is back.
    expect(ChatState.fromJson(states.last.toJson()).model, 'claude-sonnet-5-5');
    await sub.cancel();
  });

  test(
    'what_the_screen_shows_ahead_of_the_log_is_live_and_never_saved',
    () async {
      final feed = FakeFeed()..add('m1');
      final link = feed.fakeLinks['m1']!;
      link.handlers['chat.subscribe'] = (_) =>
          window([agentMsg('m1', 'a')], 20);
      final cache = MemoryChatCache();
      final repo = ChatRepository(feed: feed, cache: cache);
      final states = <ChatState>[];
      final sub = repo.open('m1', 't1').listen(states.add);
      await settle();
      await settle();
      link.notify('chat.live', {'sub': 'other', 'text': 'not ours'});
      link.notify('chat.live', {'sub': 's1', 'text': 'Generating…'});
      await settle();
      expect(states.last.live, 'Generating…');
      link.notify('chat.events', {
        'sub': 's1',
        'events': [agentMsg('m2', 'b').toJson()],
        'cursor': cur(30).toJson(),
      });
      await settle();
      expect(states.last.live, 'Generating…', reason: 'until pocketd says');
      expect(ChatState.fromJson(states.last.toJson()).live, isNull);
      link.notify('chat.live', {'sub': 's1', 'text': null});
      await settle();
      expect(states.last.live, isNull);
      await sub.cancel();
    },
  );

  test('cached_state_shown_stale_first', () async {
    final feed = FakeFeed()..add('m1');
    feed.fakeLinks['m1']!.handlers['chat.subscribe'] = (_) =>
        window([agentMsg('m1', 'live')], 20);
    final cache = MemoryChatCache()
      ..data['m1/t1'] = const ChatState().apply([
        agentMsg('m1', 'cached'),
      ], cur(10));
    final repo = ChatRepository(feed: feed, cache: cache);
    final states = <ChatState>[];
    final sub = repo.open('m1', 't1').listen(states.add);
    await settle();
    await settle();
    expect(states.first.stale, isTrue);
    expect((states.first.events.single as ChatMessage).text, 'cached');
    expect(states.last.stale, isFalse);
    expect((states.last.events.single as ChatMessage).text, 'live');
    await sub.cancel();
  });

  test('subscribes with the cached cursor and applies live deltas', () async {
    final feed = FakeFeed()..add('m1');
    final link = feed.fakeLinks['m1']!;
    link.handlers['chat.subscribe'] = (_) => window([agentMsg('m1', 'a')], 20);
    final cache = MemoryChatCache()
      ..data['m1/t1'] = const ChatState().apply([agentMsg('m1', 'a')], cur(10));
    final repo = ChatRepository(feed: feed, cache: cache);
    final states = <ChatState>[];
    final sub = repo.open('m1', 't1').listen(states.add);
    await settle();
    await settle();
    expect(
      link.calls.firstWhere((c) => c.$1 == 'chat.subscribe').$2['cursor'],
      cur(10).toJson(),
    );
    link.notify('chat.events', {
      'sub': 's1',
      'events': [agentMsg('m2', 'b').toJson()],
      'cursor': cur(30).toJson(),
    });
    await settle();
    expect(states.last.events.map((e) => e.id), ['m1', 'm2']);
    await sub.cancel();
  });

  test('reconnect_resubscribes_from_cursor', () async {
    final feed = FakeFeed()..add('m1');
    final link = feed.fakeLinks['m1']!;
    var n = 0;
    link.handlers['chat.subscribe'] = (_) =>
        window([agentMsg('m1', 'a')], 20, sub: 's${++n}');
    final repo = ChatRepository(feed: feed, cache: MemoryChatCache());
    final states = <ChatState>[];
    final sub = repo.open('m1', 't1').listen(states.add);
    await settle();
    await settle();
    link.notify('chat.events', {
      'sub': 's1',
      'events': [agentMsg('m2', 'b').toJson()],
      'cursor': cur(30).toJson(),
    });
    await settle();
    feed.setState('m1', LinkState.closed);
    await settle();
    expect(states.last.stale, isTrue, reason: 'link loss shows as stale');
    expect(states.last.events.length, 2, reason: 'what was read stays');
    feed.setState('m1', LinkState.ready);
    await settle();
    await settle();
    final subs = link.calls.where((c) => c.$1 == 'chat.subscribe').toList();
    expect(subs, hasLength(2));
    expect(subs.last.$2['cursor'], cur(30).toJson());
    expect(states.last.stale, isFalse);
    await sub.cancel();
  });

  test(
    'a reconnect during the first subscribe is followed, not lost',
    () async {
      // The app uploads a new pocketd on first connect and reconnects: the chat must
      // end up on the new connection, not on the old one that went quiet.
      final feed = FakeFeed()..add('m1');
      final old = feed.fakeLinks['m1']!;
      final gate = Completer<void>();
      old.handlers['chat.subscribe'] = (_) async {
        await gate.future;
        return window([agentMsg('m1', 'a')], 20);
      };
      final repo = ChatRepository(feed: feed, cache: MemoryChatCache());
      final states = <ChatState>[];
      final sub = repo.open('m1', 't1').listen(states.add);
      await settle();
      final fresh = feed.reconnect('m1');
      fresh.handlers['chat.subscribe'] = (_) =>
          window([agentMsg('m1', 'a')], 20, sub: 's9');
      await settle();
      gate.complete();
      for (var i = 0; i < 5; i++) {
        await settle();
      }
      expect(
        fresh.calls.where((c) => c.$1 == 'chat.subscribe'),
        hasLength(1),
        reason: 'subscribed again on the new connection',
      );
      fresh.notify('chat.events', {
        'sub': 's9',
        'events': [agentMsg('m2', 'b').toJson()],
        'cursor': cur(30).toJson(),
      });
      await settle();
      expect(states.last.events.length, 2, reason: 'live updates arrive');
      expect(states.last.stale, isFalse);
      await sub.cancel();
    },
  );

  test('cancelling unsubscribes and saves the last events', () async {
    final feed = FakeFeed()..add('m1');
    final link = feed.fakeLinks['m1']!;
    link.handlers['chat.subscribe'] = (_) => window([agentMsg('m1', 'a')], 20);
    link.handlers['chat.unsubscribe'] = (_) => <String, Object?>{};
    final cache = MemoryChatCache();
    final repo = ChatRepository(feed: feed, cache: cache);
    final sub = repo.open('m1', 't1').listen((_) {});
    await settle();
    await settle();
    await sub.cancel();
    await settle();
    expect(
      link.calls.any((c) => c.$1 == 'chat.unsubscribe' && c.$2['sub'] == 's1'),
      isTrue,
    );
    expect(cache.data['m1/t1']!.events.single.id, 'm1');
  });

  test('a late delta from an old subscription is ignored', () async {
    final feed = FakeFeed()..add('m1');
    final link = feed.fakeLinks['m1']!;
    link.handlers['chat.subscribe'] = (_) => window([agentMsg('m1', 'a')], 20);
    final repo = ChatRepository(feed: feed, cache: MemoryChatCache());
    final states = <ChatState>[];
    final sub = repo.open('m1', 't1').listen(states.add);
    await settle();
    await settle();
    link.notify('chat.events', {
      'sub': 'someone-else',
      'events': [agentMsg('zz', 'no').toJson()],
      'cursor': cur(99).toJson(),
    });
    await settle();
    expect(states.last.events.map((e) => e.id), ['m1']);
    await sub.cancel();
  });

  test('every_chat_write_names_the_run_it_was_given', () async {
    final feed = FakeFeed()..add('m1');
    final link = feed.fakeLinks['m1']!;
    link.handlers['agent.send'] = (_) => {'sent': 'seen'};
    link.handlers['agent.interrupt'] = (_) => <String, Object?>{};
    link.handlers['agent.end'] = (_) => <String, Object?>{};
    link.handlers['agent.keys'] = (_) => <String, Object?>{};
    link.handlers['agent.set_model'] = (_) => {'model': 'Opus'};
    link.handlers['agent.put'] = (p) => {'path': '/files/t1/${p['name']}'};
    final repo = ChatRepository(feed: feed, cache: MemoryChatCache());
    await repo.send('m1', 't1', 'hi', runId: 'p1-1');
    await repo.interrupt('m1', 't1', runId: 'p1-1');
    await repo.end('m1', 't1', runId: 'p1-1');
    await repo.setModel('m1', 't1', 'x', runId: 'p1-1');
    await repo.pressKeys('m1', 't1', ['esc'], runId: 'p1-1');
    await repo.put('m1', 't1', 'a.png', Uint8List.fromList([1]), runId: 'p1-1');
    expect(
      [for (final c in link.calls) (c.$1, c.$2['run_id'])],
      [
        ('agent.send', 'p1-1'),
        ('agent.interrupt', 'p1-1'),
        ('agent.end', 'p1-1'),
        ('agent.set_model', 'p1-1'),
        ('agent.keys', 'p1-1'),
        ('agent.put', 'p1-1'),
      ],
    );
    await repo.send('m1', 't1', 'hi');
    expect(link.calls.last.$2.containsKey('run_id'), isFalse);
  });
}
