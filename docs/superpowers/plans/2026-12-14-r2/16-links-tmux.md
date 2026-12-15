# 16. Links to a tmux pane: tests that `tmux-<n>` round-trips and opens

**Scope:** `app/test/notify_policy_test.dart`, `app/test/widget_feed_test.dart`,
`app/test/open_chat_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §B, last checkbox. Release 1 (r1 plan
`10-links-carry-run.md`) made notification and home-widget links carry the run:
`pocketherdr://agent/<machine>/<terminal>?run=<run>`. Nothing in `agentLink`,
`parseAgentLink` or `_openLink` (app.dart) restricts the terminal's shape, so a tmux address
(`tmux-7`) needs no code change. This plan adds the tests that prove it.

**No code change is expected.** These tests were run on 2026-12-15 against the current code and
pass. If one fails, do NOT change any `lib/` file and do NOT weaken the test: stop and report
the failure (the scope line does not cover a fix).

**Prerequisites:** plan 08a is done (not needed for the tests to pass, but it is the order in
README.md). Proof (must print `ok`):

```sh
grep -q 'a_row_link_names_the_run' app/test/widget_feed_test.dart && grep -q 'an_alert_links_to_the_run_it_was_about' app/test/notify_policy_test.dart && grep -q 'a_link_from_before_runs_opens_as_before' app/test/open_chat_test.dart && echo ok
```

## Behaviour (rules)

| Case | Expected |
|---|---|
| `agentLink` of a tmux agent `tmux-7`, run `p42-1700`, on `m1` | `pocketherdr://agent/m1/tmux-7?run=p42-1700` |
| `parseAgentLink` of that | `(machineId: 'm1', terminal: 'tmux-7', runId: 'p42-1700')` |
| the alert for that agent going blocked | the same link |
| the home-widget row for it | the same link |
| tapping `pocketherdr://agent/m/tmux-7?run=p2-2` while pocketd lists `tmux-7` with run `p2-2` | its chat opens (title `Tidy the docs`), no toast |
| tapping `...tmux-7?run=p1-1` while the run is `p2-2` | the current chat opens, toast `A new agent started here since this alert` |

## Steps

- [ ] 1. **Notification links.** In `app/test/notify_policy_test.dart` find the end of the
  last test, `an_alert_links_to_the_run_it_was_about`:

```dart
    expect(s.link, 'pocketherdr://agent/m1/t1?run=p5-6');
  });
```

  and insert right after it (before the file's final `}`):

```dart

  test('a_tmux_address_round_trips_through_a_link', () {
    MachineAgent onTmux(MachineAgent a) => onMachine(
      'm1',
      Agent.fromJson({
        ...a.agent.toJson(),
        'terminal': 'tmux-7',
        'run_id': 'p42-1700',
        'backend': 'tmux',
        'capabilities': ['screen', 'history'],
      }),
    );
    final link = agentLink(onTmux(working('t1')));
    expect(link, 'pocketherdr://agent/m1/tmux-7?run=p42-1700');
    expect(parseAgentLink(link), (
      machineId: 'm1',
      terminal: 'tmux-7',
      runId: 'p42-1700',
    ));
    p.update([onTmux(working('t1'))], t0, foreground: false);
    final s =
        p.update([onTmux(blocked('t1'))], t0, foreground: false).single as Show;
    expect(s.link, 'pocketherdr://agent/m1/tmux-7?run=p42-1700');
  });
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/notify_policy_test.dart)
```

- [ ] 2. **Home-widget rows.** In `app/test/widget_feed_test.dart` find the end of the test
  `a_row_link_names_the_run`:

```dart
      expect(rows.single['link'], 'pocketherdr://agent/m1/t1?run=p5-6');
    });
```

  and insert right after it:

```dart

    test('a_tmux_row_links_to_its_pane_and_run', () {
      final d = agentsData(
        [
          onMachine(
            'm1',
            Agent.fromJson({
              ...agent('tmux-7').toJson(),
              'run_id': 'p42-1700',
              'backend': 'tmux',
              'capabilities': ['screen', 'history'],
            }),
          ),
        ],
        live: true,
        now: _now,
      );
      final rows = (d['rows']! as List).cast<Map<String, Object?>>();
      expect(rows.single['link'], 'pocketherdr://agent/m1/tmux-7?run=p42-1700');
    });
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/widget_feed_test.dart)
```

- [ ] 3. **Opening the link in the real app.** In `app/test/open_chat_test.dart` the file ends
  with the test `a_link_from_before_runs_opens_as_before`:

```dart
    expect(services.toasts.message, isNull);
    await tester.pumpWidget(PocketHerdrApp(services: services));
  });
}
```

  Insert this between that `  });` and the final `}`:

```dart

  group('a tmux pane', () {
    final pane = Agent.fromJson({
      ...agent('tmux-7', phase: Phase.working, title: 'Tidy the docs').toJson(),
      'backend': 'tmux',
      'capabilities': ['screen', 'history'],
    });

    testWidgets('its_link_opens_its_chat', (tester) async {
      final taps = StreamController<String>.broadcast();
      final services = await _appWith(tester, pane, 'p2-2', taps.stream);
      await _tap(tester, taps, 'pocketherdr://agent/m/tmux-7?run=p2-2');
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ChatScreen),
          matching: find.text('Tidy the docs'),
        ),
        findsOneWidget,
      );
      expect(services.toasts.message, isNull);
      await tester.pumpWidget(PocketHerdrApp(services: services));
    });

    testWidgets('a_link_to_a_run_that_is_gone_says_so', (tester) async {
      final taps = StreamController<String>.broadcast();
      final services = await _appWith(tester, pane, 'p2-2', taps.stream);
      await _tap(tester, taps, 'pocketherdr://agent/m/tmux-7?run=p1-1');
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(
        services.toasts.message,
        'A new agent started here since this alert',
      );
      await tester.pumpWidget(PocketHerdrApp(services: services));
    });
  });
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/open_chat_test.dart)
```

- [ ] 4. **Format and analyze.** Run
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format test/notify_policy_test.dart test/widget_feed_test.dart test/open_chat_test.dart)`
  then `(cd app && flutter analyze)`: `No issues found!`. Never add `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/notify_policy_test.dart test/widget_feed_test.dart test/open_chat_test.dart)
(cd app && dart format --output=none --set-exit-if-changed test/notify_policy_test.dart test/widget_feed_test.dart test/open_chat_test.dart)
(cd app && flutter analyze)
grep -q 'a_tmux_address_round_trips_through_a_link' app/test/notify_policy_test.dart
grep -q 'a_tmux_row_links_to_its_pane_and_run' app/test/widget_feed_test.dart
grep -q "group('a tmux pane'" app/test/open_chat_test.dart
echo "plan 16 ok"
```
