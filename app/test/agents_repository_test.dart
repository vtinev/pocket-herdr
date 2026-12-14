import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/repositories/agents_repository.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/wire/agent.dart';

import 'support/home_fakes.dart';

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('emits_cached_list_as_stale_then_live', () async {
    final feed = FakeFeed()..add('m1', agents: [agent('t1', title: 'live')]);
    final cache = MemoryCache({
      'm1': [agent('t1', title: 'cached')],
    });
    final repo = AgentsRepository(feed: feed, cache: cache);
    final seen = <List<MachineAgent>>[];
    repo.agents.listen(seen.add);
    await repo.start();
    await settle();
    final firstWithAgents = seen.firstWhere((l) => l.isNotEmpty);
    expect(firstWithAgents.single.agent.title, 'cached');
    expect(firstWithAgents.single.stale, isTrue);
    expect(seen.last.single.agent.title, 'live');
    expect(seen.last.single.stale, isFalse);
    await settle();
    expect(
      cache.data['m1']!.single.title,
      'live',
      reason: 'the live list is saved for the next start',
    );
  });

  test('live changes upsert and remove agents, including ones that arrive with the snapshot', () async {
    final feed = FakeFeed();
    final link = feed.add('m1', agents: [agent('t1'), agent('t2')]);
    final repo = AgentsRepository(feed: feed, cache: MemoryCache());
    await repo.start();
    await settle();
    link.notify('agents.changed', {
      'upsert': [
        agent('t1', phase: Phase.working, title: 'busy').toJson(),
        agent('t3').toJson(),
      ],
      'removed': ['t2'],
    });
    await settle();
    final now = await repo.agents.first;
    expect(now.map((a) => a.agent.terminal).toSet(), {'t1', 't3'});
    expect(
      now.firstWhere((a) => a.agent.terminal == 't1').agent.phase,
      Phase.working,
    );
  });

  test('offline_machine_keeps_agents_with_reason', () async {
    final feed = FakeFeed()
      ..add('m1', agents: [agent('t1')])
      ..add('m2', agents: [agent('t9')]);
    final repo = AgentsRepository(feed: feed, cache: MemoryCache());
    await repo.start();
    await settle();
    feed.setState('m2', LinkState.closed);
    await settle();
    final list = await repo.agents.first;
    final m2 = list.singleWhere((a) => a.machineId == 'm2');
    expect(m2.stale, isTrue);
    expect(m2.offlineReason, 'Offline');
    final m1 = list.singleWhere((a) => a.machineId == 'm1');
    expect(
      m1.stale,
      isFalse,
      reason: 'one machine failing never touches another',
    );
    feed.setState('m2', LinkState.attention);
    await settle();
    expect(
      (await repo.agents.first)
          .singleWhere((a) => a.machineId == 'm2')
          .offlineReason,
      'Needs your attention',
    );
  });

  test('a_machine_that_drops_says_when_it_was_last_seen', () async {
    var now = DateTime(2026, 12, 9, 10);
    final feed = FakeFeed()..add('m1', agents: [agent('t1')]);
    final repo = AgentsRepository(
      feed: feed,
      cache: MemoryCache(),
      clock: () => now,
    );
    await repo.start();
    await settle();
    expect((await repo.agents.first).single.seenAt, isNull, reason: 'live');
    now = DateTime(2026, 12, 9, 10, 5);
    feed.setState('m1', LinkState.closed);
    await settle();
    expect(
      (await repo.agents.first).single.seenAt,
      DateTime(2026, 12, 9, 10, 5),
      reason: 'when it stopped being live (a quiet live feed still counts)',
    );
  });

  test('the_app_hanging_up_in_the_background_is_no_last_seen', () async {
    final feed = FakeFeed()..add('m1', agents: [agent('t1')]);
    final repo = AgentsRepository(
      feed: feed,
      cache: MemoryCache(),
      clock: () => DateTime(2026, 12, 9, 10),
    );
    await repo.start();
    await settle();
    repo.pauseFeed();
    feed.setState(
      'm1',
      LinkState.closed,
    ); // the background grace closes the link
    await settle();
    expect(
      (await repo.agents.first).single.seenAt,
      isNull,
      reason: 'the phone hung up, not the machine',
    );
  });

  test('stops_subscriptions_when_paused', () async {
    final feed = FakeFeed();
    final link = feed.add('m1', agents: [agent('t1')]);
    final repo = AgentsRepository(feed: feed, cache: MemoryCache());
    await repo.start();
    await settle();
    expect(link.hasListeners, isTrue);
    repo.didChangeAppLifecycleState(AppLifecycleState.paused);
    await settle();
    expect(link.hasListeners, isFalse);
    expect(
      (await repo.agents.first).single.stale,
      isTrue,
      reason: 'not live while paused',
    );
    repo.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await settle();
    expect(link.hasListeners, isTrue);
    expect((await repo.agents.first).single.stale, isFalse);
    expect(link.calls.where((c) => c.$1 == 'agents.subscribe'), hasLength(2));
  });

  test(
    'a_refresh_in_the_background_looks_once_and_waits_for_every_machine',
    () async {
      final feed = FakeFeed()
        ..add('m1', agents: [agent('t1')])
        ..add('m2', agents: [agent('t9')]);
      final repo = AgentsRepository(feed: feed, cache: MemoryCache());
      await repo.start();
      await settle();
      repo.pauseFeed();
      await settle();
      feed.setState('m2', LinkState.connecting);
      repo.resumeFeed();
      var done = false;
      final waiting = repo.settled().then((_) => done = true);
      await settle();
      await settle();
      expect(done, isFalse, reason: 'm2 is still connecting');
      feed.setState('m2', LinkState.closed);
      await waiting;
      final list = await repo.agents.first;
      expect(list.singleWhere((a) => a.machineId == 'm1').stale, isFalse);
      expect(repo.paused, isFalse);
    },
  );

  test('a_watched_app_keeps_its_feed_in_the_background', () async {
    final feed = FakeFeed();
    final link = feed.add('m1', agents: [agent('t1')]);
    final repo = AgentsRepository(feed: feed, cache: MemoryCache())
      ..keepAlive = () => true;
    await repo.start();
    await settle();
    repo.didChangeAppLifecycleState(AppLifecycleState.paused);
    await settle();
    expect(link.hasListeners, isTrue, reason: 'notifications need it');
    repo.pauseFeed();
    await settle();
    expect(link.hasListeners, isFalse, reason: 'nothing left to watch');
  });

  test('a saved copy never answers anything', () async {
    final feed = FakeFeed()
      ..add(
        'm1',
        agents: [agent('t1', phase: Phase.needsYou, ask: ask())],
      );
    final repo = AgentsRepository(feed: feed, cache: MemoryCache());
    await repo.start();
    await settle();
    final live = (await repo.agents.first).single;
    feed.fakeLinks['m1']!.handlers['ask.answer'] = (_) => <String, Object?>{};
    await repo.answer(live, '1');
    expect(feed.fakeLinks['m1']!.calls.last.$2, {
      'terminal': 't1',
      'ask_id': 'a1',
      'choice_id': '1',
    });
    await expectLater(
      repo.answer(onMachine('m1', live.agent, stale: true), '1'),
      throwsStateError,
    );
  });

  test('an_answer_names_the_run_it_was_shown_with', () async {
    final feed = FakeFeed();
    final link = feed.add('m1');
    link.handlers['agents.subscribe'] = (_) => {
      'agents': [
        {
          ...agent('t1', phase: Phase.needsYou, ask: ask()).toJson(),
          'run_id': 'p1-1',
        },
      ],
    };
    link.handlers['ask.answer'] = (_) => <String, Object?>{};
    final repo = AgentsRepository(feed: feed, cache: MemoryCache());
    await repo.start();
    await settle();
    final live = (await repo.agents.first).single;
    expect(live.agent.runId, 'p1-1');
    await repo.answer(live, '1');
    expect(link.calls.last.$2, {
      'terminal': 't1',
      'ask_id': 'a1',
      'choice_id': '1',
      'run_id': 'p1-1',
    });
    await repo.answerMany(live, ['1']);
    expect(link.calls.last.$2['run_id'], 'p1-1');
  });

  test('a change that predates the snapshot never rolls it back', () async {
    final feed = FakeFeed();
    final link = feed.add('m1');
    link.handlers['agents.subscribe'] = (_) {
      link.notify('agents.changed', {
        'upsert': [agent('t1', phase: Phase.working).toJson()],
        'removed': <String>[],
      });
      return {
        'agents': [agent('t1', phase: Phase.needsYou).toJson()],
      };
    };
    final repo = AgentsRepository(feed: feed, cache: MemoryCache());
    await repo.start();
    await settle();
    expect((await repo.agents.first).single.agent.phase, Phase.needsYou);
  });
}
