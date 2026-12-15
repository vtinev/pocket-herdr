# 23b. New agent follows hello's `launch`: tmux has no templates, nowhere keeps Start dimmed

**Scope:** `app/lib/ui/new_agent/new_agent_view_model.dart`,
`app/lib/ui/new_agent/new_agent_screen.dart`, `app/test/launch_via_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §C, third checkbox, app part, second half.
Plan 23a gave `LaunchBackend.via(machineId)` (`hc`, `tmux` or `none`).

**Prerequisites:** plan 23a is done. Proof (must print `ok`):

```sh
grep -q 'LaunchVia via(String machineId);' app/lib/data/repositories/launch_repository.dart && test -f app/test/launch_via_test.dart && echo ok
```

## Behaviour (rules)

1. `NewAgentViewModel.load()` FIRST sets `via = launch.via(id)`, THEN loads the kinds as today
   (so the screen never shows a tmux machine's templates while its kinds load).
2. `templates` is `kinds.templates` for `hc` and `none`, and empty for `tmux` (tmux has none).
   The screen's chips and its "No known agents are installed there." check use `vm.templates`.
3. `none`: `startOff` is `This machine can't start agents from the phone.`; `canStart` is false
   whatever is picked, and `start()` returns null. The Start button stays visible and dimmed,
   with that reason above it (`Key('start-off')`). The agent chips still show (never a dead end:
   the person sees what is there and why it can't start).
4. `hc`: everything as before.

The tests below were run against exactly this code on 2026-12-15 and pass, with the whole suite.

## Steps

- [ ] 1. **Add the failing tests.** In `app/test/launch_via_test.dart`:
  - replace the import block (the first lines of the file, up to and including
    `import 'support/home_fakes.dart';`) with

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/data/repositories/launch_repository.dart';
import 'package:pocket_herdr/data/wire/launch.dart';
import 'package:pocket_herdr/ui/new_agent/new_agent_screen.dart';
import 'package:pocket_herdr/ui/new_agent/new_agent_view_model.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';

import 'support/home_fakes.dart';

/// A machine whose pocketd starts agents [launchVia], with one agent and one template.
class _Launch implements LaunchBackend {
  _Launch(this.launchVia);
  final LaunchVia launchVia;
  final starts = <StartRequest>[];

  @override
  LaunchVia via(String machineId) => launchVia;

  @override
  Future<Kinds> kinds(String machineId) async => const Kinds(
    agents: [AgentChoice(kind: 'claude', label: 'Claude Code')],
    templates: [TemplateChoice(name: 'reviewer', description: 'Review')],
  );

  @override
  Future<String> start(String machineId, StartRequest r) async {
    starts.add(r);
    return 'tmux-3';
  }
}
```

  - the file ends with the test `the_launch_repository_reads_it_from_the_machines_link`
    (`    expect(launch.via('nowhere'), LaunchVia.hc);\n  });\n}`). Insert this between its
    `  });` and the final `}`:

```dart

  group('new agent', () {
    NewAgentViewModel newAgent(LaunchVia via) => NewAgentViewModel(
      launch: _Launch(via),
      machines: const [('m1', 'WSL')],
      agents: [onMachine('m1', agent('t1', cwd: '/w/app'))],
    );

    Future<NewAgentViewModel> show(WidgetTester tester, LaunchVia via) async {
      final v = newAgent(via);
      await tester.pumpWidget(
        MaterialApp(
          theme: PocketTheme.current(),
          home: NewAgentScreen(viewModel: v, onStarted: (_) {}),
        ),
      );
      await tester.pumpAndSettle();
      return v;
    }

    test('herdr_core_offers_its_templates', () async {
      final v = newAgent(LaunchVia.hc);
      await v.load();
      expect(v.templates.map((t) => t.name), ['reviewer']);
      expect(v.startOff, isNull);
    });

    test('tmux_has_no_templates_and_starts', () async {
      final v = newAgent(LaunchVia.tmux);
      await v.load();
      expect(v.via, LaunchVia.tmux);
      expect(v.kinds!.agents, isNotEmpty);
      expect(v.templates, isEmpty);
      v
        ..folder = '/w/app'
        ..choice = const LaunchChoice.agent('claude');
      expect(v.canStart, isTrue);
    });

    test('nowhere_to_start_keeps_start_off_with_the_reason', () async {
      final v = newAgent(LaunchVia.none);
      await v.load();
      v
        ..folder = '/w/app'
        ..choice = const LaunchChoice.agent('claude');
      expect(v.canStart, isFalse);
      expect(v.startOff, "This machine can't start agents from the phone.");
      expect(await v.start(), isNull);
    });

    testWidgets('the_screen_hides_templates_for_tmux', (tester) async {
      await show(tester, LaunchVia.tmux);
      expect(find.text('Claude Code'), findsOneWidget);
      expect(find.text('reviewer'), findsNothing);
      expect(find.byKey(const Key('start-off')), findsNothing);
    });

    testWidgets('the_start_button_stays_dimmed_with_the_reason', (
      tester,
    ) async {
      await show(tester, LaunchVia.none);
      await tester.tap(find.text('/w/app'));
      await tester.tap(find.text('Claude Code'));
      await tester.pump();
      final start = find.byKey(const Key('start-agent'));
      expect(start, findsOneWidget);
      expect(tester.widget<FilledButton>(start).onPressed, isNull);
      expect(
        tester.widget<Text>(find.byKey(const Key('start-off'))).data,
        "This machine can't start agents from the phone.",
      );
      expect(find.text('reviewer'), findsOneWidget);
    });
  });
```

  Check: it fails to compile (`templates` is not defined on the view model):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/launch_via_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **The view model.** In `app/lib/ui/new_agent/new_agent_view_model.dart`:
  - replace `  String? machineId;\n  Kinds? kinds;` with

```dart
  String? machineId;

  /// Where the chosen machine starts agents, read when its kinds are.
  LaunchVia via = LaunchVia.hc;
  Kinds? kinds;
```

  - replace

```dart
  bool get canStart =>
      !starting && machineId != null && _folder != null && _choice != null;
```

    with

```dart
  static const noLaunchText = "This machine can't start agents from the phone.";

  /// Why Start is off on this machine whatever is picked; `null` when it can start.
  String? get startOff => via == LaunchVia.none ? noLaunchText : null;

  /// Templates are herdr-core's: none when agents start in tmux.
  List<TemplateChoice> get templates =>
      via == LaunchVia.tmux ? const [] : kinds?.templates ?? const [];

  bool get canStart =>
      !starting &&
      startOff == null &&
      machineId != null &&
      _folder != null &&
      _choice != null;
```

  - in `load()` replace `    kinds = null;\n    kindsError = null;` (its first two assignments)
    with

```dart
    via = launch.via(id);
    kinds = null;
    kindsError = null;
```

  Check: `grep -c 'startOff == null &&' app/lib/ui/new_agent/new_agent_view_model.dart` prints
  `1` (the two widget tests pass only after step 3; all are run there).

- [ ] 3. **The screen.** In `app/lib/ui/new_agent/new_agent_screen.dart`:
  - replace the bottom bar's button, i.e.

```dart
            child: Padding(
              padding: const EdgeInsets.all(Tk.s12),
              child: FilledButton(
                key: const Key('start-agent'),
                onPressed: vm.canStart
                    ? () async {
                        final s = await vm.start();
                        if (s != null) widget.onStarted(s);
                      }
                    : null,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(Tk.minTouch + 4),
                ),
                child: Text(vm.starting ? 'Starting…' : 'Start'),
              ),
            ),
```

    with

```dart
            child: Padding(
              padding: const EdgeInsets.all(Tk.s12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (vm.startOff case final why?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Tk.s8),
                      child: Text(
                        why,
                        key: const Key('start-off'),
                        style: TextStyle(color: Tk.muted),
                      ),
                    ),
                  FilledButton(
                    key: const Key('start-agent'),
                    onPressed: vm.canStart
                        ? () async {
                            final s = await vm.start();
                            if (s != null) widget.onStarted(s);
                          }
                        : null,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(Tk.minTouch + 4),
                    ),
                    child: Text(vm.starting ? 'Starting…' : 'Start'),
                  ),
                ],
              ),
            ),
```

  - replace `                    for (final t in kinds.templates)` with
    `                    for (final t in vm.templates)`
  - replace

```dart
              if (kinds != null &&
                  kinds.agents.isEmpty &&
                  kinds.templates.isEmpty)
```

    with

```dart
              if (kinds != null && kinds.agents.isEmpty && vm.templates.isEmpty)
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/launch_via_test.dart test/new_agent_test.dart)
```

- [ ] 4. **Format and analyze.** Run
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/ui/new_agent/new_agent_view_model.dart lib/ui/new_agent/new_agent_screen.dart test/launch_via_test.dart)`
  then `(cd app && flutter analyze)`: `No issues found!`. Never add `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/launch_via_test.dart test/new_agent_test.dart)
(cd app && flutter test)
(cd app && dart format --output=none --set-exit-if-changed lib/ui/new_agent/new_agent_view_model.dart lib/ui/new_agent/new_agent_screen.dart test/launch_via_test.dart)
(cd app && flutter analyze)
grep -q 'via = launch.via(id);' app/lib/ui/new_agent/new_agent_view_model.dart
grep -q 'String? get startOff' app/lib/ui/new_agent/new_agent_view_model.dart
grep -q "Key('start-off')" app/lib/ui/new_agent/new_agent_screen.dart
grep -q 'for (final t in vm.templates)' app/lib/ui/new_agent/new_agent_screen.dart
! grep -q 'kinds.templates' app/lib/ui/new_agent/new_agent_screen.dart
! grep -rn 'ignore:' app/lib/ui/new_agent/
echo "plan 23b ok"
```
