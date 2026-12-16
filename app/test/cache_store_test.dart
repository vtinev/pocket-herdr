import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/services/cache_store.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/data/wire/chat_event.dart';

import 'support/home_fakes.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('cache'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('a_cached_chat_comes_back_as_saved', () async {
    final cache = FileChatCache(dir);
    const state = ChatState(
      events: [ChatMessage(id: 'u1', role: Role.user, text: 'run the tests')],
      model: 'opus',
    );
    await cache.save('m1\nt1', state);
    final back = await cache.load('m1\nt1');
    expect((back!.events.single as ChatMessage).text, 'run the tests');
    expect(back.model, 'opus');
    expect(await cache.load('m1\nt2'), isNull);
  });

  test('two_pref_writes_started_together_both_persist', () async {
    final prefs = FilePrefStore(dir);
    await Future.wait([prefs.write('a', '1'), prefs.write('b', '2')]);
    final back = FilePrefStore(dir);
    expect(await back.read('a'), '1');
    expect(await back.read('b'), '2');
  });

  test('cached_agents_come_back_as_saved', () async {
    final cache = FileCacheStore(dir);
    await cache.save({
      'm1': [agent('t1', phase: Phase.idle)],
    });
    final back = await cache.load();
    expect(back['m1']!.single.terminal, 't1');
  });
}
