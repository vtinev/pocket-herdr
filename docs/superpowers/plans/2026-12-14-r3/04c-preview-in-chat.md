# 04c. Preview in the chat menu, the bar in the chat, wired in the app

**Scope:** `app/lib/ui/chat/chat_screen.dart`, `app/lib/app.dart`, `app/test/preview_sheet_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §A, fourth checkbox ("Screen"),
last part: "Preview" in the chat menu (dimmed with its reason on a stale or offline machine),
the "Preview open" bar in the chat, and `AppServices` handing both to every chat.

**Prerequisites:** plans 03b and 04b are done. Proof (must print `ok`):

```sh
grep -q 'late final PreviewController preview' app/lib/app.dart && grep -q 'class PreviewBar' app/lib/ui/chat/widgets/preview_sheet.dart && echo ok
```

## Behaviour (rules)

1. `ChatScreen` takes an optional `ChatPreview? preview` (null in tests that do not need it:
   then no menu item and no bar, so every existing test is unchanged).
2. With a preview: the chat menu has `ListTile` `Key('menu-preview')` "Preview" (icon
   `Icons.language`) right after "Files"; on a stale machine it stays, disabled, with the same
   reason line as End (`_menuReason(vm)`, e.g. "Offline"). A tap closes the menu and opens
   `showPreviewSheet` for the chat's machine (`vm.machineId`, `vm.item.machineName`).
3. With a preview: `PreviewBar` sits between the header row and the conversation sheet; it
   shows only while a preview is open.
4. `AppServices.chatPreview` is built once: `ChatPreview(backend: PreviewRepository(feed:
   machines, prefs: prefs), controller: preview)`; the chat route passes it to `ChatScreen`.

`dart format` re-indents the whole `_showMenu` function once its signature wraps onto several
lines; that whitespace change is expected. The 3 new tests were run against exactly this code
on 2026-12-14 and pass, as do smoke_test.dart, open_chat_test.dart, model_sheet_test.dart and
chat_screen_test.dart.

## Steps

- [ ] 1. **Add the failing tests.** In `app/test/preview_sheet_test.dart`:
  - add these imports in the import block (keep it sorted as shown):

```dart
import 'package:pocket_herdr/ui/chat/chat_screen.dart';
import 'package:pocket_herdr/ui/chat/chat_view_model.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';
```

  The import block must end up exactly as:

```dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/data/repositories/preview_repository.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/wire/preview.dart';
import 'package:pocket_herdr/ui/chat/chat_screen.dart';
import 'package:pocket_herdr/ui/chat/chat_view_model.dart';
import 'package:pocket_herdr/ui/chat/preview_controller.dart';
import 'package:pocket_herdr/ui/chat/widgets/preview_sheet.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

```

  - inside `main()`, after the last test `the_bar_opens_again_and_closes` (its `  });`) and
    before the final `}`, add:

```dart

  group('in the chat', () {
    Future<void> openChat(WidgetTester tester, {bool stale = false}) async {
      tester.view.physicalSize = const Size(411, 891);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final item = onMachine(
        'm1',
        agent('t1'),
        stale: stale,
        reason: stale ? 'Offline' : null,
      );
      final vm = ChatViewModel(
        backend: FakeBackend(),
        source: FakeSource([item]),
        initial: item,
        toasts: Toasts(),
      )..start();
      await tester.pumpWidget(
        MaterialApp(
          theme: PocketTheme.current(),
          home: ChatScreen(viewModel: vm, preview: preview),
        ),
      );
      await tester.pump();
    }

    previewTest('the_menu_opens_preview_for_the_agents_machine', (
      tester,
    ) async {
      await openChat(tester);
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('menu-preview')));
      await tester.pumpAndSettle();
      expect(find.text('Preview on machine m1'), findsOneWidget);
    });

    previewTest('a_stale_machine_keeps_preview_dimmed_with_its_reason', (
      tester,
    ) async {
      await openChat(tester, stale: true);
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      final tile = tester.widget<ListTile>(
        find.byKey(const Key('menu-preview')),
      );
      expect(tile.enabled, isFalse);
      expect(
        find.descendant(
          of: find.byKey(const Key('menu-preview')),
          matching: find.text('Offline'),
        ),
        findsOneWidget,
      );
    });

    previewTest('the_chat_shows_the_bar_while_a_preview_is_open', (
      tester,
    ) async {
      await openChat(tester);
      expect(find.byKey(const Key('preview-bar')), findsNothing);
      await controller.open(
        machineId: 'm1',
        machineName: 'machine m1',
        port: 5173,
        address: PreviewAddress.v4,
      );
      await tester.pump();
      expect(find.text('Preview open: machine m1, port 5173'), findsOneWidget);
    });
  });
```

  Check: it fails to compile (`ChatScreen` has no `preview` parameter):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/preview_sheet_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **The chat screen.** In `app/lib/ui/chat/chat_screen.dart`:
  - after `import 'widgets/pending_message.dart';` add `import 'widgets/preview_sheet.dart';`
  - replace

```dart
  const ChatScreen({super.key, required this.viewModel});

  final ChatViewModel viewModel;
```

  with

```dart
  const ChatScreen({super.key, required this.viewModel, this.preview});

  final ChatViewModel viewModel;

  /// Web preview of the agent's machine; none in tests that do not need it.
  final ChatPreview? preview;
```

  - replace `onPressed: () => _showMenu(context, vm),` with
    `onPressed: () => _showMenu(context, vm, preview),`
  - find

```dart
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(Tk.radiusSheet),
                      ),
```

  and insert this line just before that `Expanded(`:

```dart
                  if (preview case final p?) PreviewBar(preview: p),
```

  - replace `Future<void> _showMenu(BuildContext context, ChatViewModel vm) =>` with

```dart
Future<void> _showMenu(
  BuildContext context,
  ChatViewModel vm,
  ChatPreview? preview,
) =>
```

  - in `_showMenu`, insert just before `            if (vm.canSwitchModel)`:

```dart
            if (preview case final p?)
              ListTile(
                key: const Key('menu-preview'),
                enabled: !vm.item.stale,
                leading: const Icon(Icons.language),
                title: const Text('Preview'),
                subtitle: _menuReason(vm),
                onTap: () {
                  Navigator.of(sheet).pop();
                  showPreviewSheet(
                    context,
                    p,
                    machineId: vm.machineId,
                    machineName: vm.item.machineName,
                  );
                },
              ),
```

  Check: the 12 tests pass.

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/preview_sheet_test.dart)
```

- [ ] 3. **The app.** In `app/lib/app.dart`:
  - after `import 'data/repositories/mods_repository.dart';` add
    `import 'data/repositories/preview_repository.dart';`
  - after `import 'ui/chat/preview_controller.dart';` add
    `import 'ui/chat/widgets/preview_sheet.dart';`
  - after the `preview` field added by plan 03b, i.e. after

```dart
  late final PreviewController preview = PreviewController(
    transportFor: machines.previewFor,
  );
```

  add

```dart

  /// What a chat's Preview needs: the machine's ports, the recent ones, the one preview.
  late final ChatPreview chatPreview = ChatPreview(
    backend: PreviewRepository(feed: machines, prefs: prefs),
    controller: preview,
  );
```

  - replace `  Widget build(BuildContext context) => ChatScreen(viewModel: _vm);` with

```dart
  Widget build(BuildContext context) =>
      ChatScreen(viewModel: _vm, preview: widget.services.chatPreview);
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/smoke_test.dart test/open_chat_test.dart test/chat_screen_test.dart test/model_sheet_test.dart)
```

- [ ] 4. **Format and analyze.** Run
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/ui/chat/chat_screen.dart lib/app.dart test/preview_sheet_test.dart)`
  then `(cd app && flutter analyze)`: `No issues found!`. Fix issues in the code; never add
  `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/preview_sheet_test.dart test/chat_screen_test.dart test/model_sheet_test.dart test/smoke_test.dart test/open_chat_test.dart)
(cd app && dart format --output=none --set-exit-if-changed lib/ui/chat/chat_screen.dart lib/app.dart test/preview_sheet_test.dart)
(cd app && flutter analyze)
grep -q "Key('menu-preview')" app/lib/ui/chat/chat_screen.dart
grep -q 'PreviewBar(preview: p)' app/lib/ui/chat/chat_screen.dart
grep -q 'late final ChatPreview chatPreview' app/lib/app.dart
grep -q 'preview: widget.services.chatPreview' app/lib/app.dart
! grep -rn 'ignore:' app/lib/ui/chat/chat_screen.dart app/lib/app.dart
echo "plan 04c ok"
```
