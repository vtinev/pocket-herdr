import 'dart:io';
import 'dart:typed_data';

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

  group('logos', () {
    var tick = 0;
    DateTime clock() => DateTime(2026, 1, 1).add(Duration(seconds: tick++));
    final small = Uint8List.fromList([1, 2, 3]);

    test('a_stored_logo_comes_back_by_key', () async {
      final store = FileLogoStore(dir, clock: clock);
      await store.save('m1\u0000/w/app', small, 'favicon.png');
      final back = await FileLogoStore(dir).loadAll();
      expect(back['m1\u0000/w/app']!.logo, small);
      expect(back['m1\u0000/w/app']!.name, 'favicon.png');
      await store.remove('m1\u0000/w/app');
      expect(await FileLogoStore(dir).loadAll(), isEmpty);
    });

    test('a_logo_over_the_cap_is_not_kept', () async {
      final store = FileLogoStore(dir, clock: clock);
      await store.save('k', small, 'a.png');
      await store.save('k', Uint8List(FileLogoStore.maxBytes + 1), 'big.png');
      expect(await store.loadAll(), isEmpty);
    });

    test('the_least_recently_fetched_logo_goes_past_the_cap', () async {
      final store = FileLogoStore(dir, clock: clock);
      for (var i = 0; i < FileLogoStore.maxLogos; i++) {
        await store.save('k$i', small, 'a.png');
      }
      // Fetched again: k0 is now the newest, so k1 is the oldest.
      await store.save('k0', small, 'a.png');
      await store.save('new', small, 'a.png');
      final keys = (await store.loadAll()).keys.toSet();
      expect(keys.length, FileLogoStore.maxLogos);
      expect(keys, containsAll(['k0', 'new', 'k2']));
      expect(keys, isNot(contains('k1')));
    });
  });
}
