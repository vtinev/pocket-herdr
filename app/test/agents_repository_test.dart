import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/models/machine_profile.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/repositories/machines_repository.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/services/machine_store.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';

import 'support/fakes.dart';
import 'support/home_fakes.dart';
import 'support/memory_store.dart';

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

  test(
    'a_change_on_one_machine_keeps_an_offline_machines_saved_agents',
    () async {
      final feed = FakeFeed();
      final l1 = feed.add('m1', agents: [agent('t1')]);
      feed.add('m2', agents: [agent('t9')]);
      final cache = MemoryCache();
      final repo = AgentsRepository(feed: feed, cache: cache);
      await repo.start();
      await settle();
      feed.setState('m2', LinkState.closed);
      await settle();
      l1.notify('agents.changed', {
        'upsert': [agent('t2').toJson()],
        'removed': <String>[],
      });
      await settle();
      await settle();
      expect(cache.data['m2']!.map((a) => a.terminal), ['t9']);
      expect(cache.data['m1']!.map((a) => a.terminal).toSet(), {'t1', 't2'});
    },
  );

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

  test('a_link_that_just_dropped_answers_nothing', () async {
    final feed = FakeFeed()
      ..add(
        'm1',
        agents: [agent('t1', phase: Phase.needsYou, ask: ask())],
      );
    final repo = AgentsRepository(feed: feed, cache: MemoryCache());
    await repo.start();
    await settle();
    final live = (await repo.agents.first).single;
    final link = feed.fakeLinks['m1']!;
    link.handlers['ask.answer'] = (_) => <String, Object?>{};
    // The row on screen is still the live copy; the link under it is gone.
    feed.setState('m1', LinkState.closed);
    await expectLater(repo.answer(live, '1'), throwsStateError);
    await expectLater(repo.answerMany(live, ['1']), throwsStateError);
    expect(link.calls.where((c) => c.$1.startsWith('ask.')), isEmpty);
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

  test(
    'a_reconnect_lets_go_of_the_old_connection_and_follows_the_new',
    () async {
      final feed = FakeFeed();
      final old = feed.add('m1', agents: [agent('t1', title: 'first')]);
      final repo = AgentsRepository(feed: feed, cache: MemoryCache());
      await repo.start();
      await settle();
      // What MachinesRepository.connect does: connecting, then ready on a new link.
      feed.setState('m1', LinkState.connecting);
      await settle();
      expect(
        (await repo.agents.first).single.stale,
        isTrue,
        reason: 'nothing is live between two connections',
      );
      final fresh = feed.reconnect('m1');
      fresh.handlers['agents.subscribe'] = (_) => {
        'agents': [agent('t1', title: 'second').toJson()],
      };
      await settle();
      await settle();
      expect(
        fresh.calls.where((c) => c.$1 == 'agents.subscribe'),
        hasLength(1),
      );
      expect(old.hasListeners, isFalse, reason: 'the old connection is let go');
      old.notify('agents.changed', {
        'upsert': [agent('t1', title: 'from the old link').toJson()],
        'removed': <String>[],
      });
      await settle();
      final now = (await repo.agents.first).single;
      expect(now.agent.title, 'second');
      expect(now.stale, isFalse);
    },
  );

  test('a_reconnect_straight_from_ready_follows_the_new_connection', () async {
    final feed = FakeFeed();
    final old = feed.add('m1', agents: [agent('t1', title: 'first')]);
    final repo = AgentsRepository(feed: feed, cache: MemoryCache());
    await repo.start();
    await settle();
    final fresh = feed.reconnect('m1'); // ready -> ready, another client
    fresh.handlers['agents.subscribe'] = (_) => {
      'agents': [agent('t1', title: 'second').toJson()],
    };
    await settle();
    await settle();
    expect(old.hasListeners, isFalse);
    expect((await repo.agents.first).single.agent.title, 'second');
  });

  test(
    'a_reconnect_during_the_first_snapshot_ends_on_the_new_connection',
    () async {
      final feed = FakeFeed();
      final old = feed.add('m1');
      final gate = Completer<void>();
      old.handlers['agents.subscribe'] = (_) async {
        await gate.future;
        return {
          'agents': [agent('t1', title: 'first').toJson()],
        };
      };
      final repo = AgentsRepository(feed: feed, cache: MemoryCache());
      await repo.start();
      await settle();
      feed.setState('m1', LinkState.connecting);
      await settle();
      final fresh = feed.reconnect('m1');
      fresh.handlers['agents.subscribe'] = (_) => {
        'agents': [agent('t1', title: 'second').toJson()],
      };
      await settle();
      gate.complete();
      for (var i = 0; i < 5; i++) {
        await settle();
      }
      expect(
        fresh.calls.where((c) => c.$1 == 'agents.subscribe'),
        hasLength(1),
      );
      expect(old.hasListeners, isFalse);
      final now = (await repo.agents.first).single;
      expect(now.agent.title, 'second');
      expect(now.stale, isFalse);
    },
  );

  test(
    'back_from_the_background_the_list_is_stale_until_a_fresh_snapshot',
    () async {
      final feed = FakeFeed();
      final link = feed.add(
        'm1',
        agents: [
          agent('t1', title: 'before', phase: Phase.needsYou, ask: ask()),
        ],
      );
      final repo = AgentsRepository(feed: feed, cache: MemoryCache());
      await repo.start();
      await settle();
      repo.didChangeAppLifecycleState(AppLifecycleState.paused);
      await settle();
      final gate = Completer<void>();
      link.handlers['agents.subscribe'] = (_) async {
        await gate.future;
        return {
          'agents': [agent('t1', title: 'after').toJson()],
        };
      };
      repo.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settle();
      // A change sent before the snapshot is older than it: dropped.
      link.notify('agents.changed', {
        'upsert': [agent('t1', title: 'older').toJson()],
        'removed': <String>[],
      });
      await settle();
      final waiting = (await repo.agents.first).single;
      expect(waiting.stale, isTrue, reason: 'no fresh snapshot yet');
      expect(waiting.agent.title, 'before');
      await expectLater(repo.answer(waiting, '1'), throwsStateError);
      gate.complete();
      await settle();
      await settle();
      final now = (await repo.agents.first).single;
      expect(now.stale, isFalse);
      expect(now.agent.title, 'after');
    },
  );

  test(
    'after_the_background_close_the_list_waits_for_a_fresh_snapshot',
    () async {
      Future<void> until(bool Function() ok) async {
        for (var i = 0; i < 100 && !ok(); i++) {
          await Future<void>.delayed(Duration.zero);
        }
        expect(ok(), isTrue);
      }

      final links = <FakeLink>[];
      final gate = Completer<void>();
      final machines = MachinesRepository(
        store: MachineStore(MemorySecretStore()),
        linkFactory: () {
          final second = links.isNotEmpty;
          final l = FakeLink();
          l.handlers['agents.subscribe'] = (_) async {
            if (second) await gate.future;
            return {
              'agents': [
                agent(
                  't1',
                  title: second ? 'after' : 'before',
                  phase: Phase.needsYou,
                  ask: ask(),
                ).toJson(),
              ],
            };
          };
          links.add(l);
          return l;
        },
        backgroundGrace: Duration.zero,
        reconnectDelay: (_) => const Duration(hours: 1),
      );
      await machines.save(
        const MachineProfile(
          id: 'm',
          name: 'm',
          host: 'h',
          user: 'u',
          auth: PasswordAuth('p'),
        ),
      );
      final agents = AgentsRepository(feed: machines, cache: MemoryCache());
      var last = const <MachineAgent>[];
      agents.agents.listen((l) => last = l);
      await machines.connect('m');
      await agents.start();
      await until(() => last.length == 1 && !last.single.stale);
      machines.pause();
      agents.pauseFeed();
      await until(() => machines.linkStates['m'] == LinkState.closed);
      machines.resume();
      agents.resumeFeed();
      await until(
        () =>
            links.length == 2 &&
            links.last.calls.any((c) => c.$1 == 'agents.subscribe'),
      );
      expect(last.single.stale, isTrue, reason: 'no fresh snapshot yet');
      expect(last.single.agent.title, 'before');
      await expectLater(agents.answer(last.single, '1'), throwsStateError);
      gate.complete();
      await until(() => !last.single.stale);
      expect(last.single.agent.title, 'after');
      await machines.dispose();
    },
  );
}
