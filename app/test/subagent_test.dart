import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/repositories/chat_repository.dart';
import 'package:pocketdevdesk/data/services/link.dart' show RpcException;
import 'package:pocketdevdesk/data/wire/chat_event.dart';
import 'package:pocketdevdesk/ui/chat/chat_screen.dart';
import 'package:pocketdevdesk/ui/chat/subagent_screen.dart';

import 'chat_repository_test.dart' show settle, window;
import 'chat_screen_test.dart' show open;
import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

void main() {
  testWidgets('a_subagent_without_a_log_says_so', (tester) async {
    const sub = ChatSubagent(
      id: 'toolu_1',
      parentToolId: 'toolu_1',
      title: 'Look around',
    );
    final (_, backend) = await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([sub], cur(10)),
    );
    backend.threadError = const RpcException(-32042, 'no log found');
    await tester.tap(find.textContaining('Subagent: Look around'));
    await tester.pumpAndSettle();
    expect(find.text('This subagent has no log yet.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.textContaining('RpcException'), findsNothing);
  });

  testWidgets('an_offline_thread_says_it_is_a_saved_copy', (tester) async {
    const sub = ChatSubagent(
      id: 'toolu_1',
      parentToolId: 'toolu_1',
      title: 'Look around',
    );
    final (_, backend) = await open(
      tester,
      a: agent('t1'),
      stale: true,
      state: const ChatState().apply([sub], cur(10)).copyWith(stale: true),
    );
    backend.threads['toolu_1'] = ChatState(
      events: [agentMsg('s1', 'found three files')],
      cursor: cur(5),
      stale: true,
    );
    await tester.tap(find.textContaining('Subagent: Look around'));
    await tester.pumpAndSettle();
    final thread = find.byType(SubagentScreen);
    expect(
      find.descendant(
        of: thread,
        matching: find.text('Last seen from a saved copy · reconnecting'),
      ),
      findsOneWidget,
    );
    expect(find.text('Connecting…'), findsNothing);
  });

  testWidgets('tapping_a_subagent_opens_its_thread', (tester) async {
    const sub = ChatSubagent(
      id: 'toolu_1',
      parentToolId: 'toolu_1',
      title: 'Look around',
    );
    final (_, backend) = await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([userMsg('u1', 'go'), sub], cur(10)),
    );
    backend.threads['toolu_1'] = ChatState(
      events: [agentMsg('s1', 'found three files')],
      cursor: cur(5),
    );
    await tester.tap(find.textContaining('Subagent: Look around'));
    await tester.pumpAndSettle();
    expect(find.byType(SubagentScreen), findsOneWidget);
    expect(backend.openedThreads, ['toolu_1']);
    expect(find.text('found three files'), findsOneWidget);
    expect(find.text('Look around'), findsOneWidget);
    expect(find.byKey(const Key('composer')), findsNothing);
    expect(find.byType(ChatScreen, skipOffstage: false), findsOneWidget);
  });

  testWidgets('a_thread_drops_its_stream_in_the_background', (tester) async {
    const sub = ChatSubagent(
      id: 'toolu_1',
      parentToolId: 'toolu_1',
      title: 'Look around',
    );
    final (_, backend) = await open(
      tester,
      a: agent('t1'),
      state: const ChatState().apply([userMsg('u1', 'go'), sub], cur(10)),
    );
    backend.threads['toolu_1'] = ChatState(
      events: [agentMsg('s1', 'found three files')],
      cursor: cur(5),
    );
    await tester.tap(find.textContaining('Subagent: Look around'));
    await tester.pumpAndSettle();
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    expect(
      find.text('found three files'),
      findsOneWidget,
      reason: 'the page stays',
    );
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    expect(backend.openedThreads, [
      'toolu_1',
      'toolu_1',
    ], reason: 'opened again on return');
  });

  test('a_thread_is_cached_apart_from_its_parent', () async {
    final feed = FakeFeed()..add('m1');
    final link = feed.fakeLinks['m1']!;
    link.handlers['chat.subscribe'] = (p) => window([
      agentMsg('m1', p['subagent'] == null ? 'parent' : 'child'),
    ], 20);
    final cache = MemoryChatCache();
    final repo = ChatRepository(feed: feed, cache: cache);
    final a = repo.open('m1', 't1').listen((_) {});
    final b = repo.open('m1', 't1', subagent: 'toolu_1').listen((_) {});
    await settle();
    await settle();
    await a.cancel();
    await b.cancel();
    expect(cache.data.keys.toSet(), {'m1/t1', 'm1/t1/sub/toolu_1'});
    expect((cache.data['m1/t1']!.events.single as ChatMessage).text, 'parent');
    expect(
      (cache.data['m1/t1/sub/toolu_1']!.events.single as ChatMessage).text,
      'child',
    );
    expect(
      link.calls
          .where((c) => c.$1 == 'chat.subscribe')
          .map((c) => c.$2['subagent']),
      containsAll([null, 'toolu_1']),
    );
  });

  test('a_threads_older_page_comes_from_the_thread', () async {
    final feed = FakeFeed()..add('m1');
    final link = feed.fakeLinks['m1']!;
    link.handlers['chat.older'] = (p) => {
      'events': [
        agentMsg('o1', p['subagent'] == null ? 'parent' : 'child').toJson(),
      ],
      'start': cur(0).toJson(),
      'has_older': false,
    };
    final repo = ChatRepository(feed: feed, cache: MemoryChatCache());
    final page = await repo.loadOlder('m1', 't1', cur(40), subagent: 'toolu_1');
    expect((page.events.single as ChatMessage).text, 'child');
    final call = link.calls.lastWhere((c) => c.$1 == 'chat.older').$2;
    expect(call['subagent'], 'toolu_1');
    expect(call['terminal'], 't1');
  });
}
