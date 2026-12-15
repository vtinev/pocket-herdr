# 21. Connection checks: background close, lost ping, stale events, fresh snapshot, offline link

Release plan: `../2026-12-14-reliability.md`, "Implementation details and missing polish checks" →
"Connection, navigation and approvals", first paragraph.

**Scope.** You may touch only these files:

- `app/lib/data/repositories/agents_repository.dart`
- `app/test/agents_repository_test.dart`
- `app/test/machines_repository_test.dart`
- `app/test/link_timeouts_test.dart`
- `app/test/open_chat_test.dart`

Do not touch anything else. Do not commit.

## Prerequisites

None. This plan does not depend on any other plan in this folder. Prove the baseline is green
before you start:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/agents_repository_test.dart test/machines_repository_test.dart test/link_timeouts_test.dart test/open_chat_test.dart)
```

If it fails before you change anything, stop and report the failure. Do not fix it.

## What was found (each case was run against the real code on 2026-12-14)

| # | Case | Result today | Where |
|---|---|---|---|
| 1 | Background close after `backgroundGrace`, and reconnect on resume | already passes; existing tests `in_the_background_links_close_after_a_grace_and_come_back_on_return`, `a_short_trip_away_keeps_the_link` | `machines_repository_test.dart` |
| 2 | A second trip away gets the full grace again | already passes: regression test only | `machines_repository_test.dart` |
| 3 | Lost ping declares the link dead | already passes; existing `a_ping_with_no_reply_declares_the_link_dead` | `link_timeouts_test.dart` |
| 4 | A stopped keep-alive never declares the link dead | already passes: regression test only | `link_timeouts_test.dart` |
| 5 | A late answer after a call timed out | already passes; existing `a_late_answer_after_the_timeout_is_ignored` | `link_timeouts_test.dart` |
| 6 | Chat events from an old connection | already passes; existing `a reconnect during the first subscribe is followed, not lost`, `a late delta from an old subscription is ignored` | `chat_repository_test.dart` (not touched) |
| 7 | Agents list across a reconnect (connecting, then ready on a new link) | **fails: fix in `agents_repository.dart`** | `agents_repository_test.dart` |
| 8 | Agents list across a reconnect straight from ready to ready | **fails: same fix** | `agents_repository_test.dart` |
| 9 | Reconnect while the first agents snapshot is in flight | **fails: same fix** | `agents_repository_test.dart` |
| 10 | Back from the background, the list is stale until a fresh snapshot (and refuses answers) | already passes: regression test only | `agents_repository_test.dart` |
| 11 | Same, with the real `MachinesRepository` closing the link after the grace | already passes: regression test only | `agents_repository_test.dart` |
| 12 | A notification opens a saved chat while the machine is offline | already passes: regression test only | `open_chat_test.dart` |

`app/lib/data/services/link_session.dart` only sets a link up and has nothing to test here;
`app/test/link_session_test.dart` is not touched.

### The bug in cases 7 to 9

`MachinesRepository.connect` (app/lib/data/repositories/machines_repository.dart) cancels its
listener on the old link before closing it, so the machine's state goes `ready` → `connecting` →
`ready`, never `closed`. This happens on every profile save while connected: an edit, the
first-use host key pin right after the first connect, and a re-pinned host key. Today
`AgentsRepository._sync` does nothing on `connecting`, and on `ready` it subscribes only when
`_subs` has no entry for the machine. The old subscription (on the dead client) stays in
`_subs`, so the new client is never subscribed: the home list stays marked live (`stale: false`)
but nothing updates it any more.

## Rules

1. A machine whose link state is not `ready` (`connecting`, `attention`, `closed`, or none) has no
   agents subscription and is not live: its agents show `stale: true`.
2. The repository remembers which `PocketdClient` each subscription listens to. When the machine is
   `ready` with a client that is not `identical` to the remembered one, the old subscription is
   cancelled, the machine stops being live, and the new client is subscribed.
3. When a subscribe finishes (snapshot or error) and `feed.clientFor(id)` is no longer the client
   it was started on, the result is dropped (subscription cancelled, nothing applied) and, unless
   paused, `_sync()` runs again so the current client gets subscribed.
4. Nothing else changes: changes that arrive before the snapshot are still dropped; a paused feed
   still subscribes to nothing; a stale agent still refuses `answer` and `answerMany`.

Why rule 1 includes `connecting`: between two connections nothing reaches the machine, so the list
must not look live (an answer then would go to a closed client).

## Steps

- [x] 1. **Regression tests for the grace and the ping (no production change).**

  In `app/test/machines_repository_test.dart`, inside `main()`, directly after the test
  `a_short_trip_away_keeps_the_link` (and before the `}` that closes `main`, above
  `class ClosingLink`), add:

  ```dart
    test('a_second_trip_away_gets_the_full_grace_again', () {
      fakeAsync((async) {
        final links = <ClosingLink>[];
        final r = MachinesRepository(
          store: MachineStore(MemorySecretStore()),
          linkFactory: () => ClosingLink()..also(links),
          backgroundGrace: const Duration(seconds: 30),
        );
        r.save(profile);
        async.flushMicrotasks();
        r.connect('m');
        async.flushMicrotasks();
        r.didChangeAppLifecycleState(AppLifecycleState.paused);
        async.elapse(const Duration(seconds: 20));
        r.didChangeAppLifecycleState(AppLifecycleState.resumed);
        async.elapse(const Duration(seconds: 5));
        r.didChangeAppLifecycleState(AppLifecycleState.paused);
        async.elapse(const Duration(seconds: 29));
        expect(links.single.closed, isFalse, reason: 'the grace starts again');
        async.elapse(const Duration(seconds: 2));
        expect(links.single.closed, isTrue);
      });
    });
  ```

  In `app/test/link_timeouts_test.dart`, inside `main()`, directly after the test
  `a_ping_slowed_by_an_upload_on_a_weak_uplink_keeps_the_link`, add:

  ```dart
    test('a_stopped_keep_alive_never_declares_the_link_dead', () {
      fakeAsync((async) {
        var dead = 0;
        final stop = keepAlive(() => Completer<void>().future, () => dead++);
        async.elapse(keepAliveInterval + const Duration(seconds: 1));
        stop(); // the link closed while a ping waited
        async.elapse(keepAliveTimeout * 2);
        expect(dead, 0);
      });
    });
  ```

  No new imports are needed in either file. Both tests already pass; do not change
  `machines_repository.dart` or `keep_alive.dart`.

  Check (must pass):

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/machines_repository_test.dart test/link_timeouts_test.dart)
  ```

- [x] 2. **Regression test: a notification opens a saved chat while offline (no production change).**

  In `app/test/open_chat_test.dart` add these imports next to the existing ones (keep the existing
  ones):

  ```dart
  import 'package:material_ui/material_ui.dart';
  import 'package:pocket_herdr/data/models/chat_state.dart';
  import 'package:pocket_herdr/data/services/link.dart';
  import 'package:pocket_herdr/ui/home/ask_card.dart';
  ```

  Directly above `void main() {` add:

  ```dart
  class _OfflineLink extends FakeLink {
    @override
    Future<void> connect(MachineProfile profile) async =>
        throw const LinkError(LinkFailure.unreachable, 'no route');
  }

  ```

  Inside `main()`, after the test `tapping_an_agent_in_the_real_app_opens_its_chat`, add:

  ```dart
    testWidgets('a_notification_opens_the_saved_chat_while_offline', (
      tester,
    ) async {
      final links = <_OfflineLink>[];
      final chatCache = MemoryChatCache()
        ..data['m/t1'] = ChatState(
          events: [agentMsg('e1', 'Saved reply')],
          cursor: cur(10),
        );
      final services = AppServices(
        machines: MachinesRepository(
          store: MachineStore(MemorySecretStore()),
          linkFactory: () {
            final l = _OfflineLink();
            links.add(l);
            return l;
          },
          reconnectDelay: (_) => const Duration(hours: 1),
        ),
        cache: MemoryCache({
          'm': [
            agent(
              't1',
              phase: Phase.needsYou,
              title: 'Fix the build',
              ask: ask(),
            ),
          ],
        }),
        chatCache: chatCache,
        prefs: MemoryPrefs(),
        launchLink: 'pocketherdr://agent/m/t1',
      );
      await tester.runAsync(() async {
        await services.machines.save(
          const MachineProfile(
            id: 'm',
            name: 'Desk',
            host: 'h',
            user: 'u',
            auth: PasswordAuth('p'),
          ),
        );
        await services.start();
        for (var i = 0; i < 100; i++) {
          if (services.machines.linkStates['m'] == LinkState.closed) break;
          await Future<void>.delayed(Duration.zero);
        }
      });
      expect(services.machines.linkStates['m'], LinkState.closed);
      await tester.pumpWidget(PocketHerdrApp(services: services));
      // The link opens the chat once the agents list has it.
      for (var i = 0; i < 50; i++) {
        if (find.byType(ChatScreen).evaluate().isNotEmpty) break;
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
      await tester.pump(const Duration(seconds: 1)); // the route slides in
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(find.text('Saved reply'), findsOneWidget);
      expect(
        find.text('Last seen from a saved copy · reconnecting'),
        findsOneWidget,
      );
      final card = tester.widget<AskCard>(
        find.descendant(
          of: find.byType(ChatScreen),
          matching: find.byType(AskCard),
        ),
      );
      expect(card.enabled, isFalse);
      // Typing stays possible offline; a send never reaches the machine and the
      // text stays on screen to take back.
      final composer = find.descendant(
        of: find.byType(ChatScreen),
        matching: find.byKey(const Key('composer')),
      );
      await tester.enterText(composer, 'are you there');
      await tester.pump();
      final send = find.descendant(
        of: find.byType(ChatScreen),
        matching: find.byKey(const Key('send')),
      );
      expect(tester.widget<IconButton>(send).onPressed, isNotNull);
      await tester.tap(send);
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('are you there'), findsWidgets);
      expect(
        links.expand((l) => l.calls).map((c) => c.$1),
        isEmpty,
        reason: 'nothing reaches the machine from a saved copy',
      );
      await tester.runAsync(() => services.machines.dispose());
      await tester.pumpWidget(const SizedBox());
    });
  ```

  Notes: the home list behind the chat has its own `AskCard` and composer, so every finder is
  scoped to `ChatScreen` with `find.descendant`. Keep that. The composer stays enabled offline on
  purpose (typed text is never lost); do not assert that it is disabled. This test already
  passes; do not change any `lib/` file for it.

  Check (must pass):

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/open_chat_test.dart)
  ```

- [x] 3. **Failing tests for the agents list across a reconnect.**

  In `app/test/agents_repository_test.dart` add these imports next to the existing ones (keep the
  existing ones):

  ```dart
  import 'dart:async';

  import 'package:pocket_herdr/data/models/machine_profile.dart';
  import 'package:pocket_herdr/data/repositories/machines_repository.dart';
  import 'package:pocket_herdr/data/services/machine_store.dart';

  import 'support/fakes.dart';
  import 'support/memory_store.dart';
  ```

  Inside `main()`, directly after the last test `a change that predates the snapshot never rolls it
  back` (before the `}` that closes `main`), add these five tests. Copy the style of the existing
  test `stops_subscriptions_when_paused` (same file): `settle()` between steps, no clock.

  ```dart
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
  ```

  Check: run the file. Exactly these three must FAIL today, and every other test in the file must
  pass:
  `a_reconnect_lets_go_of_the_old_connection_and_follows_the_new`,
  `a_reconnect_straight_from_ready_follows_the_new_connection`,
  `a_reconnect_during_the_first_snapshot_ends_on_the_new_connection`.
  If a different set fails, stop and report it. Do not weaken a test to make it pass.

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/agents_repository_test.dart) || true
  ```

- [x] 4. **Fix `AgentsRepository` (rules 1 to 4).** All edits in
  `app/lib/data/repositories/agents_repository.dart`, class `AgentsRepository`.

  4a. After the field `final _subs = <String, StreamSubscription<AgentsChanged>>{};` add:

  ```dart

    /// The client each subscription in [_subs] listens to.
    final _subClients = <String, PocketdClient>{};
  ```

  4b. In `pauseFeed()`, find:

  ```dart
      _subs.clear();
      _live.clear();
      _emit();
  ```

  and make it:

  ```dart
      _subs.clear();
      _subClients.clear();
      _live.clear();
      _emit();
  ```

  4c. In `_sync()`, find:

  ```dart
        _byMachine.remove(gone);
        _live.remove(gone);
        await _subs.remove(gone)?.cancel();
  ```

  and make it:

  ```dart
        _byMachine.remove(gone);
        _live.remove(gone);
        _subClients.remove(gone);
        await _subs.remove(gone)?.cancel();
  ```

  4d. In `_sync()`, replace this block:

  ```dart
        final state = feed.linkStates[id];
        if (state == LinkState.ready) {
          final client = feed.clientFor(id);
          if (client != null &&
              !_subs.containsKey(id) &&
              !_starting.contains(id)) {
            unawaited(_subscribe(id, client));
          }
        } else if (state == LinkState.attention || state == LinkState.closed) {
          await _subs.remove(id)?.cancel();
          _live.remove(id);
        }
  ```

  with:

  ```dart
        final state = feed.linkStates[id];
        final client = state == LinkState.ready ? feed.clientFor(id) : null;
        if (_subs.containsKey(id) && !identical(_subClients[id], client)) {
          // Not ready, or ready on another connection: the old feed is over.
          await _subs.remove(id)?.cancel();
          _subClients.remove(id);
          _live.remove(id);
        }
        if (client != null &&
            !_subs.containsKey(id) &&
            !_starting.contains(id)) {
          unawaited(_subscribe(id, client));
        }
  ```

  4e. In `_subscribe(String id, PocketdClient client)`, replace:

  ```dart
        if (_paused || !feed.machines.any((m) => m.id == id)) {
          await sub.cancel();
          return;
        }
  ```

  with:

  ```dart
        if (_paused ||
            !feed.machines.any((m) => m.id == id) ||
            !identical(feed.clientFor(id), client)) {
          await sub.cancel();
          return;
        }
  ```

  4f. In the same method, after the line `_subs[id] = sub;` add the line:

  ```dart
        _subClients[id] = client;
  ```

  4g. In the same method, replace:

  ```dart
      } finally {
        _starting.remove(id);
      }
  ```

  with:

  ```dart
      } finally {
        _starting.remove(id);
        // The link changed while this subscribe was in flight: follow the new one.
        if (!_paused && !identical(feed.clientFor(id), client)) {
          unawaited(_sync());
        }
      }
  ```

  Do not change anything else in the file. Do not add `// ignore:` comments.

  Check (all must pass, including the three that failed in step 3):

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/agents_repository_test.dart)
  ```

- [x] 5. **Neighbours, format and lint.**

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && dart format lib/data/repositories/agents_repository.dart test/agents_repository_test.dart test/machines_repository_test.dart test/link_timeouts_test.dart test/open_chat_test.dart)
  (cd app && flutter analyze)
  (cd app && flutter test test/agents_repository_test.dart test/machines_repository_test.dart test/link_timeouts_test.dart test/open_chat_test.dart test/chat_repository_test.dart test/home_screen_test.dart test/link_session_test.dart)
  ```

  `dart format` rewrites files in place; that is expected, just run it. If `flutter analyze`
  reports an unused import in a test file you edited, delete that import line (do not add
  `// ignore:`). If a test outside `agents_repository_test.dart` fails after step 4, stop and
  report its name and output; do not edit that test.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && dart format --output=none --set-exit-if-changed lib/data/repositories/agents_repository.dart test/agents_repository_test.dart test/machines_repository_test.dart test/link_timeouts_test.dart test/open_chat_test.dart)
(cd app && flutter analyze)
(cd app && flutter test test/agents_repository_test.dart test/machines_repository_test.dart test/link_timeouts_test.dart test/open_chat_test.dart test/chat_repository_test.dart test/home_screen_test.dart test/link_session_test.dart)
grep -q '_subClients' app/lib/data/repositories/agents_repository.dart
grep -q 'identical(feed.clientFor(id), client)' app/lib/data/repositories/agents_repository.dart
grep -q 'a_reconnect_during_the_first_snapshot_ends_on_the_new_connection' app/test/agents_repository_test.dart
grep -q 'after_the_background_close_the_list_waits_for_a_fresh_snapshot' app/test/agents_repository_test.dart
grep -q 'a_second_trip_away_gets_the_full_grace_again' app/test/machines_repository_test.dart
grep -q 'a_stopped_keep_alive_never_declares_the_link_dead' app/test/link_timeouts_test.dart
grep -q 'a_notification_opens_the_saved_chat_while_offline' app/test/open_chat_test.dart
! grep -rn '// ignore' app/lib/data/repositories/agents_repository.dart
echo OK
```
