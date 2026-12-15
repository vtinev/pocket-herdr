# 13 — The chat menu follows the link while it is open

**Scope:** `app/lib/ui/chat/chat_screen.dart`, `app/test/chat_screen_test.dart`.
Do not touch anything else. Do not commit.

Release plan: `../2026-12-14-reliability.md` §4, second bullet ("disconnect with menu open").

## Prerequisites

None. This plan is independent of every other plan in this folder. Proof that the starting
code is the expected one (must print `ok`):

```sh
grep -q "Widget? _menuReason(ChatViewModel vm) =>" app/lib/ui/chat/chat_screen.dart && grep -q "group('the chat menu'" app/test/chat_screen_test.dart && echo ok
```

## What is wrong today (reproduced 2026-12-14 with a scratch test)

`_showMenu` and `_confirmEnd` in `app/lib/ui/chat/chat_screen.dart` build their bottom sheets
once. The sheets do not listen to the `ChatViewModel`, so when the link drops while a sheet is
open:

- the menu's "End agent" and "Model" rows stay enabled, with no reason shown;
- the "End agent" confirm sheet keeps its `HoldButton` enabled, and a full hold while offline
  really calls `backend.end` (the scratch test recorded `ends == [(m1, t1)]`);
- after the link comes back the sheets keep showing the agent as it was when they opened.

Both new tests below fail on today's code (`Expected: false, Actual: <true>`) and pass with the
change in step 2. This was checked by running them against a patched copy.

## Rules

1. The menu sheet rebuilds whenever the `ChatViewModel` notifies (wrap its content in
   `ListenableBuilder(listenable: vm, ...)`). The same for the End confirm sheet.
2. While `vm.item.stale` is true: the "Model" row and the "End agent"/"End terminal" row are
   disabled, and each shows the reason `vm.item.offlineReason ?? 'Offline'` as its subtitle
   (the Model row shows the reason instead of the model name).
3. While `vm.item.stale` is true the End confirm sheet stays open, its `HoldButton` has
   `enabled: false` (a full hold ends nothing), and a muted line under it with
   `key: Key('end-reason')` shows `vm.item.offlineReason ?? 'Offline'`.
4. When a non-stale list arrives again, both sheets re-enable their actions, drop the reason,
   and show the agent from that new list (for example its new title). Nothing is re-enabled
   by a timer or by the sheet being reopened; only the agent feed's fresh list does it.
5. The "Files" row is unchanged (out of scope; its own screen reports failures).
6. Keep the existing hold: End still needs a `HoldButton` hold, never a tap.

Why rule 1 matters: a sheet route does not rebuild when the screen under it rebuilds, so a
"simpler" fix that only changes the `enabled:` expressions does nothing while the sheet is open.

## Steps

- [x] 1. **Add the two failing tests.** In `app/test/chat_screen_test.dart`, inside
  `group('the chat menu', () {`, insert the code below directly after the end of the test
  `end_is_dimmed_when_offline` (the line `    });` that follows `expect(backend.ends, isEmpty);`
  in that test) and before `testWidgets('ending_needs_a_hold'`. It uses the file's existing
  `open(...)` helper (it already takes `source:`), the top-level class `_Live`, and the group's
  `agent` and `openMenu`. No new imports are needed (`BottomSheet` comes from
  `package:material_ui/material_ui.dart`, already imported).

  ```dart
    testWidgets('the_open_menu_follows_the_link', (tester) async {
      final live = _Live([onMachine('m1', agent)]);
      final (_, backend) = await open(tester, a: agent, source: live);
      await openMenu(tester);
      final end = find.widgetWithText(ListTile, 'End agent');
      final model = find.byKey(const Key('menu-model'));
      expect(tester.widget<ListTile>(end).enabled, isTrue);
      expect(tester.widget<ListTile>(model).enabled, isTrue);

      live.ctrl.add([onMachine('m1', agent, stale: true, reason: 'Offline')]);
      await tester.pump();
      await tester.pump();
      expect(tester.widget<ListTile>(end).enabled, isFalse);
      expect(tester.widget<ListTile>(model).enabled, isFalse);
      expect(
        find.descendant(of: end, matching: find.text('Offline')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: model, matching: find.text('Offline')),
        findsOneWidget,
      );
      await tester.tap(end);
      await tester.pumpAndSettle();
      expect(find.byType(HoldButton), findsNothing);
      expect(backend.ends, isEmpty);

      live.ctrl.add([onMachine('m1', agent)]);
      await tester.pump();
      await tester.pump();
      expect(tester.widget<ListTile>(end).enabled, isTrue);
      expect(tester.widget<ListTile>(model).enabled, isTrue);
      expect(
        find.descendant(of: end, matching: find.text('Offline')),
        findsNothing,
      );
    });

    testWidgets('the_end_hold_follows_the_link', (tester) async {
      final live = _Live([onMachine('m1', agent)]);
      final (_, backend) = await open(tester, a: agent, source: live);
      await openMenu(tester);
      await tester.tap(find.text('End agent'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<HoldButton>(find.byType(HoldButton)).enabled,
        isTrue,
      );

      live.ctrl.add([onMachine('m1', agent, stale: true, reason: 'Offline')]);
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<HoldButton>(find.byType(HoldButton)).enabled,
        isFalse,
      );
      expect(find.byKey(const Key('end-reason')), findsOneWidget);
      final hold = await tester.startGesture(
        tester.getCenter(find.byType(HoldButton)),
      );
      await tester.pump();
      await tester.pump(HoldButton.holdTime + const Duration(milliseconds: 50));
      await hold.up();
      await tester.pumpAndSettle();
      expect(backend.ends, isEmpty, reason: 'an offline hold ends nothing');

      final resumed = Agent(
        terminal: 't1',
        kind: AgentKind.claude,
        title: 'Refactor auth, resumed',
        cwd: '/w/app',
        phase: Phase.idle,
        phaseSinceMs: 2,
        hasChat: true,
      );
      live.ctrl.add([onMachine('m1', resumed)]);
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<HoldButton>(find.byType(HoldButton)).enabled,
        isTrue,
      );
      expect(find.byKey(const Key('end-reason')), findsNothing);
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Refactor auth, resumed'),
        ),
        findsOneWidget,
        reason: 'the sheet shows the agent from the fresh list',
      );
    });
  ```

  Check that both new tests FAIL (each with `Expected: false` / `Actual: <true>`) and that the
  output says `-2`:

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/chat_screen_test.dart --plain-name 'follows_the_link') ; echo "exit $?"
  ```

  Expected: `Some tests failed.` and `exit 1`. If they pass already, stop and report it: the
  production change is then not needed.

- [x] 2. **Make the sheets live.** In `app/lib/ui/chat/chat_screen.dart`, replace everything from
  the line

  ```dart
  /// Why End is dimmed: the agent's machine is not reachable.
  ```

  down to, but NOT including, the line

  ```dart
  /// A round, quiet button for the header: 44 dp to see, 48 dp to hit.
  ```

  (that is: `_menuReason`, `_showMenu` and `_confirmEnd`) with exactly this code:

  ```dart
  /// Why a menu row is dimmed: the agent's machine is not reachable.
  Widget? _menuReason(ChatViewModel vm) =>
      vm.item.stale ? Text(vm.item.offlineReason ?? 'Offline') : null;

  Future<void> _showMenu(BuildContext context, ChatViewModel vm) =>
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: Tk.sheet,
        showDragHandle: true,
        builder: (_) => ListenableBuilder(
          listenable: vm,
          builder: (sheet, _) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (vm.files case final files?)
                  ListTile(
                    leading: const Icon(Icons.folder_outlined),
                    title: const Text('Files'),
                    onTap: () {
                      Navigator.of(sheet).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => FilesScreen(
                            files: files,
                            machineId: vm.machineId,
                            machineName: vm.item.machineName,
                            path: vm.agent.cwd,
                          ),
                        ),
                      );
                    },
                  ),
                if (vm.canSwitchModel)
                  ListTile(
                    key: const Key('menu-model'),
                    enabled: !vm.item.stale,
                    leading: const Icon(Icons.tune),
                    title: const Text('Model'),
                    subtitle:
                        _menuReason(vm) ??
                        (vm.shownModel == null ? null : Text(vm.shownModel!)),
                    onTap: () {
                      Navigator.of(sheet).pop();
                      showModelSheet(context, vm);
                    },
                  ),
                ListTile(
                  enabled: !vm.item.stale,
                  leading: Icon(Icons.stop_circle_outlined, color: Tk.danger),
                  title: Text(
                    vm.item.agent.kind == AgentKind.shell
                        ? 'End terminal'
                        : 'End agent',
                    style: TextStyle(color: Tk.danger),
                  ),
                  subtitle: _menuReason(vm),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _confirmEnd(context, vm);
                  },
                ),
              ],
            ),
          ),
        ),
      );

  Future<void> _confirmEnd(BuildContext context, ChatViewModel vm) =>
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: Tk.sheet,
        showDragHandle: true,
        builder: (_) => ListenableBuilder(
          listenable: vm,
          builder: (sheet, _) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(Tk.s16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    vm.item.agent.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: Tk.s8),
                  Text(
                    "Ends the program in its terminal. This can't be undone.",
                    style: TextStyle(color: Tk.muted),
                  ),
                  const SizedBox(height: Tk.s16),
                  HoldButton(
                    label: vm.item.agent.kind == AgentKind.shell
                        ? 'End terminal'
                        : 'End agent',
                    onFire: () async {
                      Navigator.of(sheet).pop();
                      // This chat's own route: never whatever is on top by now (a
                      // subagent thread opened meanwhile). Covered, it is removed
                      // from underneath.
                      final route = ModalRoute.of(context);
                      if (await vm.end() && context.mounted && route != null) {
                        if (route.isCurrent) {
                          Navigator.of(context).pop();
                        } else {
                          Navigator.of(context).removeRoute(route);
                        }
                      }
                    },
                    enabled: !vm.item.stale,
                  ),
                  if (vm.item.stale) ...[
                    const SizedBox(height: Tk.s8),
                    Text(
                      vm.item.offlineReason ?? 'Offline',
                      key: const Key('end-reason'),
                      style: TextStyle(color: Tk.muted),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
  ```

  Notes for this step:
  - `ModalRoute.of(context)` and `Navigator.of(context)` inside `onFire` must keep using the
    outer `context` (the chat screen's), not `sheet`. Only `Navigator.of(sheet).pop()` uses
    `sheet`. Do not change that.
  - The `(_)` and `(sheet, _)` parameter names are intentional; do not rename `sheet`.

  Check that the two new tests pass and the whole file still passes:

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && flutter test test/chat_screen_test.dart --plain-name 'follows_the_link')
  (cd app && flutter test test/chat_screen_test.dart)
  ```

  Expected: `All tests passed!` both times. If an older test in the chat menu group fails
  (`end_is_dimmed_when_offline`, `ending_needs_a_hold`, `ending_a_gone_agent_says_so_and_leaves`,
  `ending_closes_its_own_chat_even_if_covered`), compare your step-2 code to the block above
  character by character; do not edit or delete the older test.

- [x] 3. **Format and analyze.**

  ```sh
  export PATH="$HOME/development/flutter/bin:$PATH"
  (cd app && dart format lib/ui/chat/chat_screen.dart test/chat_screen_test.dart)
  (cd app && flutter analyze lib/ui/chat/chat_screen.dart test/chat_screen_test.dart)
  ```

  `dart format` rewrites the files itself; just run it. `flutter analyze` must say
  `No issues found!`. If it reports something, fix the code; never add `// ignore:` or
  `// ignore_for_file:` comments, and do not change `analysis_options.yaml`.

## Not in this plan

- Whether the agent feed delivers a non-stale list only after a fresh snapshot following a
  reconnect lives in the link/repository code (release plan "Connection, navigation and
  approvals", first bullet). This plan only makes the sheets obey `vm.item.stale` live.
- The model sheet opened from the Model row (`widgets/model_sheet.dart`) is unchanged;
  `ChatViewModel.setModel` already refuses while stale.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/chat_screen_test.dart)
(cd app && dart format --output=none --set-exit-if-changed lib/ui/chat/chat_screen.dart test/chat_screen_test.dart)
(cd app && flutter analyze)
grep -q "builder: (sheet, _) => SafeArea(" app/lib/ui/chat/chat_screen.dart
test "$(grep -c 'listenable: vm,' app/lib/ui/chat/chat_screen.dart)" -ge 4
grep -q "key: const Key('end-reason')" app/lib/ui/chat/chat_screen.dart
grep -q "enabled: !vm.item.stale,\s*$" app/lib/ui/chat/chat_screen.dart
grep -q "the_open_menu_follows_the_link" app/test/chat_screen_test.dart
grep -q "the_end_hold_follows_the_link" app/test/chat_screen_test.dart
! grep -n "// ignore" app/lib/ui/chat/chat_screen.dart
echo "plan 13 ok"
```
