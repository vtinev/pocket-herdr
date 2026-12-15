# 10 · Links carry the run

Release plan §2 "Links". Names from `00-contracts.md`. Keying notification phases by run is
not part of this plan (it belongs to the outcome alerts plan).

**Scope:**
- `app/lib/ui/notify/notify_policy.dart`
- `app/lib/app.dart`
- `app/test/notify_policy_test.dart`
- `app/test/widget_feed_test.dart`
- `app/test/open_chat_test.dart`

Do not touch anything else. Do not commit. `app/lib/ui/widgets/widget_feed.dart` needs no
change: its rows already call `agentLink(m)`, which now adds the run; only its test is extended.

## Prerequisites

Plan 02 (Dart `Agent.runId`) must be done:

```sh
grep -q "json\['run_id'\]" app/lib/data/wire/agent.dart && grep -q 'String? runId' app/lib/data/wire/agent.dart && echo ready
```

It must print `ready`; otherwise stop.

In tests, an agent with a run is made with `Agent.fromJson({...a.toJson(), 'run_id': 'p1-1'})`,
and a fake pocketd sends `{...a.toJson(), 'run_id': 'p2-2'}`. Do not rely on a `runId`
parameter of the test helper `agent(...)` or on `Agent.toJson` writing `run_id`.

## Rules

1. `agentLink(a)` is `pocketherdr://agent/<machineId>/<terminal>` (each part
   `Uri.encodeComponent`ed, as today), plus `?run=<runId>` (`Uri.encodeQueryComponent`) when
   `a.agent.runId` is not null. No run: exactly today's link.
2. `parseAgentLink(link)` returns the record
   `({String machineId, String terminal, String? runId})?`. `runId` is the `run` query
   parameter, or null when it is absent or empty. Anything that is not a two-part
   `pocketherdr://agent/...` link is null, as today.
3. In `app.dart` `_openLink`, the agent is found exactly as today (by machine and terminal). If
   it is found and the link's `runId` and the found agent's `runId` are both non-null and
   differ, the current chat opens as usual and THEN the toast
   `A new agent started here since this alert` shows. Equal runs, a link without `run` (a
   legacy link from an older version) or an agent without a run: as today, no toast.
4. Not found: as today ("That agent isn't there any more.").

## Code

### notify_policy.dart

Replace the two functions at the end of the file:

```dart
/// Opens that agent's chat: a notification's or a home-screen widget's target. Names the
/// agent's run when it has one, so opening it later can tell a replaced agent.
String agentLink(MachineAgent a) {
  final base =
      'pocketherdr://agent/${Uri.encodeComponent(a.machineId)}/${Uri.encodeComponent(a.agent.terminal)}';
  final run = a.agent.runId;
  return run == null ? base : '$base?run=${Uri.encodeQueryComponent(run)}';
}

/// The machine, terminal and run a notification's link opens; null for anything else. A
/// link from before runs has no `run`.
({String machineId, String terminal, String? runId})? parseAgentLink(
  String link,
) {
  final u = Uri.tryParse(link);
  if (u == null || u.scheme != 'pocketherdr' || u.host != 'agent') return null;
  final parts = u.pathSegments;
  if (parts.length != 2 || parts.any((p) => p.isEmpty)) return null;
  final run = u.queryParameters['run'];
  return (
    machineId: parts[0],
    terminal: parts[1],
    runId: run == null || run.isEmpty ? null : run,
  );
}
```

Also update the doc comment of `Show.link` to
`/// Opens that agent's chat (`pocketherdr://agent/<machine>/<terminal>[?run=<run>]`).`

### app.dart (`_openLink`, around line 278)

Today:

```dart
    final target = parseAgentLink(link);
    if (target == null) return;
    final (machine, terminal) = target;
    final item = await services.agents.agents
        .map(
          (all) => all.where(
            (a) => a.machineId == machine && a.agent.terminal == terminal,
          ),
        )
```

becomes:

```dart
    final target = parseAgentLink(link);
    if (target == null) return;
    final (:machineId, :terminal, :runId) = target;
    final item = await services.agents.agents
        .map(
          (all) => all.where(
            (a) => a.machineId == machineId && a.agent.terminal == terminal,
          ),
        )
```

and at the end of `_openLink`, after the existing `unawaited(nav.push(...));`, add:

```dart
    // The alert was about an agent that is no longer the one at this address.
    final now = item.agent.runId;
    if (runId != null && now != null && now != runId) {
      services.toasts.show('A new agent started here since this alert');
    }
```

## Tests

### app/test/notify_policy_test.dart

In `a_notification_link_names_its_agent`, the two record expectations become named records:

```dart
    expect(parseAgentLink(l), (machineId: 'm1', terminal: 't1', runId: null));
    expect(
      parseAgentLink('pocketherdr://agent/m%201/t2'),
      (machineId: 'm 1', terminal: 't2', runId: null),
    );
```

(the two `isNull` lines stay). Then add after it:

```dart
  test('a_link_carries_the_run_when_the_agent_has_one', () {
    final ran = onMachine(
      'm1',
      Agent.fromJson({...agent('t1').toJson(), 'run_id': 'p12-34'}),
    );
    expect(agentLink(ran), 'pocketherdr://agent/m1/t1?run=p12-34');
    expect(agentLink(onMachine('m1', agent('t1'))), 'pocketherdr://agent/m1/t1');
    expect(
      parseAgentLink(agentLink(ran)),
      (machineId: 'm1', terminal: 't1', runId: 'p12-34'),
    );
    expect(
      parseAgentLink('pocketherdr://agent/m1/t1?run='),
      (machineId: 'm1', terminal: 't1', runId: null),
      reason: 'an empty run is no run',
    );
    expect(parseAgentLink('pocketherdr://agent/m1?run=p1-1'), isNull);
  });

  test('an_alert_links_to_the_run_it_was_about', () {
    MachineAgent run(MachineAgent a) => onMachine(
      'm1',
      Agent.fromJson({...a.agent.toJson(), 'run_id': 'p5-6'}),
    );
    p.update([run(working('t1'))], t0, foreground: false);
    final s = p.update([run(blocked('t1'))], t0, foreground: false).single as Show;
    expect(s.link, 'pocketherdr://agent/m1/t1?run=p5-6');
  });
```

Values checked against the real `Uri` class: `Uri.parse('pocketherdr://agent/m%201/t1?run=p12-34')`
gives `pathSegments` `['m 1', 't1']` and `queryParameters['run']` `'p12-34'`; `?run=` gives
`''`; no query gives null; `Uri.encodeQueryComponent('p12-34')` is `'p12-34'`.

### app/test/widget_feed_test.dart

Inside `group('agentsData', ...)`, add:

```dart
    test('a_row_link_names_the_run', () {
      final d = agentsData(
        [
          onMachine(
            'm1',
            Agent.fromJson({...agent('t1').toJson(), 'run_id': 'p5-6'}),
          ),
        ],
        live: true,
        now: _now,
      );
      final rows = (d['rows']! as List).cast<Map<String, Object?>>();
      expect(rows.single['link'], 'pocketherdr://agent/m1/t1?run=p5-6');
    });
```

The existing expectation `rows[0]['link'], 'pocketherdr://agent/m1/t2'` (an agent with no run)
must keep passing unchanged.

### app/test/open_chat_test.dart

Add `import 'dart:async';` at the top (for `StreamController`). Add these top-level helpers
above `void main()`:

```dart
/// The real app with one machine `m` whose pocketd lists [a] with [run], and a stream of
/// tapped links.
Future<AppServices> _appWith(
  WidgetTester tester,
  Agent a,
  String run,
  Stream<String> taps,
) async {
  final services = AppServices(
    notifyTaps: taps,
    machines: MachinesRepository(
      store: MachineStore(MemorySecretStore()),
      linkFactory: () {
        final link = FakeLink();
        link.handlers['agents.subscribe'] = (_) => {
          'agents': [
            {...a.toJson(), 'run_id': run},
          ],
        };
        link.handlers['chat.subscribe'] = (_) => {
          'sub': 's1',
          'events': [agentMsg('m1', 'Hello from the agent').toJson()],
          'cursor': cur(10).toJson(),
          'start': cur(0).toJson(),
          'has_older': false,
        };
        link.handlers['chat.unsubscribe'] = (_) => <String, Object?>{};
        return link;
      },
    ),
    cache: MemoryCache(),
    chatCache: MemoryChatCache(),
    prefs: MemoryPrefs(),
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
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  await tester.pumpWidget(PocketHerdrApp(services: services));
  await tester.pump();
  return services;
}

/// Taps [link] and lets the app open it. The agent feed lives outside the test's fake
/// time, so a short real wait is needed as well as pumps (found by trying: pumps alone
/// never open the chat).
Future<void> _tap(
  WidgetTester tester,
  StreamController<String> taps,
  String link,
) async {
  taps.add(link);
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}
```

Then add these tests inside `main()`:

```dart
  testWidgets('a_link_to_a_run_that_is_gone_opens_the_current_chat_and_says_so', (
    tester,
  ) async {
    final taps = StreamController<String>.broadcast();
    final a = agent('t1', phase: Phase.working, title: 'Fix the build');
    final services = await _appWith(tester, a, 'p2-2', taps.stream);
    await _tap(tester, taps, 'pocketherdr://agent/m/t1?run=p1-1');
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(services.toasts.message, 'A new agent started here since this alert');
    await tester.pumpWidget(PocketHerdrApp(services: services));
  });

  testWidgets('a_link_to_the_run_still_there_opens_quietly', (tester) async {
    final taps = StreamController<String>.broadcast();
    final a = agent('t1', phase: Phase.working, title: 'Fix the build');
    final services = await _appWith(tester, a, 'p2-2', taps.stream);
    await _tap(tester, taps, 'pocketherdr://agent/m/t1?run=p2-2');
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(services.toasts.message, isNull);
    await tester.pumpWidget(PocketHerdrApp(services: services));
  });

  testWidgets('a_link_from_before_runs_opens_as_before', (tester) async {
    final taps = StreamController<String>.broadcast();
    final a = agent('t1', phase: Phase.working, title: 'Fix the build');
    final services = await _appWith(tester, a, 'p2-2', taps.stream);
    await _tap(tester, taps, 'pocketherdr://agent/m/t1');
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(services.toasts.message, isNull);
    await tester.pumpWidget(PocketHerdrApp(services: services));
  });
```

Checked on the current code with a scratch copy of this harness: a link
`pocketherdr://agent/m/t1?run=p1-1` already opens the chat today (the query is ignored) with no
toast. So before the change, the second and third tests pass and the first fails only on the
toast words. Without the `runAsync` wait in `_tap` the chat never opens: keep it.

## Steps

- [x] 1. Update the two record expectations and add the two new tests in
  `notify_policy_test.dart`; add the widget feed test. Run; they must fail (the record type
  does not match, the link has no `?run=`).
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/notify_policy_test.dart test/widget_feed_test.dart) || echo "fails as expected"
  ```
- [x] 2. Change `agentLink` and `parseAgentLink` in `notify_policy.dart`. This breaks
  `app.dart` (it destructures a positional record): fix it in the next step before running
  anything else that imports `app.dart`.
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/notify_policy_test.dart test/widget_feed_test.dart)
  ```
- [x] 3. Add the helpers and three tests to `open_chat_test.dart`. Change `_openLink` in
  `app.dart` as shown. Run; all must pass.
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/open_chat_test.dart test/notify_controller_test.dart test/smoke_test.dart)
  ```
- [x] 4. Format, then analyze. Fix analyzer issues in the code; never add `// ignore:`.
  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && dart format lib/ui/notify/notify_policy.dart lib/app.dart test/notify_policy_test.dart test/widget_feed_test.dart test/open_chat_test.dart)
  (cd app && flutter analyze lib/ui/notify/notify_policy.dart lib/app.dart lib/ui/widgets/widget_feed.dart test/notify_policy_test.dart test/widget_feed_test.dart test/open_chat_test.dart)
  ```

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
grep -qF '?run=${Uri.encodeQueryComponent(run)}' app/lib/ui/notify/notify_policy.dart
grep -qF '({String machineId, String terminal, String? runId})? parseAgentLink' app/lib/ui/notify/notify_policy.dart
grep -qF 'final (:machineId, :terminal, :runId) = target;' app/lib/app.dart
grep -q "'A new agent started here since this alert'" app/lib/app.dart
! grep -n '// ignore' app/lib/ui/notify/notify_policy.dart app/lib/app.dart
FILES="lib/ui/notify/notify_policy.dart lib/app.dart test/notify_policy_test.dart test/widget_feed_test.dart test/open_chat_test.dart"
(cd app && dart format --output=none --set-exit-if-changed $FILES)
(cd app && flutter analyze $FILES lib/ui/widgets/widget_feed.dart)
(cd app && flutter test test/notify_policy_test.dart test/widget_feed_test.dart test/open_chat_test.dart test/notify_controller_test.dart test/smoke_test.dart)
echo "plan 10 done"
```
