# 12. A mistyped path in the folder browser keeps the text and the folder

**Scope:** `app/lib/ui/files/files_screen.dart`, `app/test/files_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-reliability.md` §4, first bullet.

**Prerequisites:** none. This plan is independent of every other plan in this folder.
Proof the starting point is as expected (must print `ok`):

```sh
grep -q "if (_isPath) _push(v.trim(), FsKind.dir);" app/lib/ui/files/files_screen.dart && echo ok
```

## What happens today (measured, 2026-12-14)

In `FilesScreen`, typing `/etc/ngnix` in the field and pressing Go pushes a new
`FilesScreen` for that path at once. That new screen shows `Not found on WSL.`, has no
text field (the field is only built when a listing loaded) and no "Try again" (the error
view offers it only for `offline` and `other`). The typed text is gone; the person must
press back and type it all again.

## Behaviour (rules)

1. Pressing Go with a path (text starting with `/` or `~`) does NOT push a screen at once.
   FIRST it calls `widget.files.list(machineId, path)` from the current screen; THEN, only
   if that returns a listing, it pushes the new `FilesScreen` and hands it that listing, so
   the new screen does not list the folder a second time.
   Why: a path that does not list must never replace the folder the person is in.
2. While that check runs, a thin `LinearProgressIndicator(minHeight: 2)` shows under the
   field. A second Go (or Try again) while one check runs does nothing.
3. If the check throws `FsException`: no screen is pushed, the current folder's list stays,
   the field keeps the typed text (editable), and a line under the field shows the error
   text (same words as `FsErrorView`: `Not found on <machine>.` etc.) in `Tk.danger`, with a
   `TextButton` "Try again" that checks the same path again. Try again is shown for every
   error kind, including not found.
4. Editing the field clears that error line.
5. If the screen is gone when the check returns (`!mounted`), do nothing.
6. A screen built with a listing given does not call `_load()` in `initState`. All other
   callers (they pass no listing) behave as today.
7. Filtering (text that does not start with `/` or `~`) is unchanged.

Words and keys (tests rely on them): error line `Key('go-error')`, retry button
`Key('go-retry')` with text `Try again`.

## Steps

- [x] 1. **Add the failing tests.** In `app/test/files_test.dart`, append these three tests
  inside `main()`, after the existing test `a_typed_path_opens_that_folder` (copy its style).
  Also add `import 'dart:async';` — it is already the first import; check it is there.

```dart
  testWidgets('a_mistyped_path_stays_in_the_folder_with_its_text', (
    tester,
  ) async {
    files.dirs['/w'] = [dir('src')];
    files.dirs['/etc/nginx'] = [file('nginx.conf', 10)];
    await show(
      tester,
      FilesScreen(files: files, machineId: 'm', machineName: 'WSL', path: '/w'),
    );
    await tester.enterText(find.byKey(const Key('go-or-filter')), '/etc/ngnix');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(
      find.byType(FilesScreen, skipOffstage: false),
      findsOneWidget,
      reason: 'no screen is opened for a path that does not list',
    );
    expect(find.text('src'), findsOneWidget, reason: 'the last good folder stays');
    expect(
      find.text('/etc/ngnix'),
      findsOneWidget,
      reason: 'the text stays editable',
    );
    expect(find.text('Not found on WSL.'), findsOneWidget);
    expect(find.byKey(const Key('go-retry')), findsOneWidget);

    // Fixing the text clears the error; Go then opens the folder.
    await tester.enterText(find.byKey(const Key('go-or-filter')), '/etc/nginx');
    await tester.pump();
    expect(find.byKey(const Key('go-error')), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(find.text('nginx.conf'), findsOneWidget);
  });

  testWidgets('try_again_opens_the_path_once_it_lists', (tester) async {
    files.dirs['/w'] = [dir('src')];
    await show(
      tester,
      FilesScreen(files: files, machineId: 'm', machineName: 'WSL', path: '/w'),
    );
    await tester.enterText(find.byKey(const Key('go-or-filter')), '/mnt/usb');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(find.text('Not found on WSL.'), findsOneWidget);
    files.dirs['/mnt/usb'] = [file('photo.jpg', 10)];
    await tester.tap(find.byKey(const Key('go-retry')));
    await tester.pumpAndSettle();
    expect(find.text('photo.jpg'), findsOneWidget);
  });

  testWidgets('a_second_go_while_checking_opens_one_screen', (tester) async {
    files.dirs['/w'] = [dir('src')];
    files.dirs['/etc/nginx'] = [file('nginx.conf', 10)];
    await show(
      tester,
      FilesScreen(files: files, machineId: 'm', machineName: 'WSL', path: '/w'),
    );
    files.listGate = Completer<void>();
    await tester.enterText(find.byKey(const Key('go-or-filter')), '/etc/nginx');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();
    files.listGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(FilesScreen, skipOffstage: false), findsNWidgets(2));
    expect(find.text('nginx.conf'), findsOneWidget);
  });
```

  Check: these three fail and every older test passes. Measured on today's code:
  `a_mistyped_path_stays_in_the_folder_with_its_text` fails with "Found 2 widgets with type
  FilesScreen", `try_again_opens_the_path_once_it_lists` fails (no `go-retry`),
  `a_second_go_while_checking_opens_one_screen` fails (0 `LinearProgressIndicator`).

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/files_test.dart) ; echo "exit=$?  (expected: non-zero, 3 failures)"
```

- [x] 2. **Move the error words into a function.** In `app/lib/ui/files/files_screen.dart`,
  just above the doc comment `/// What went wrong reading a file or folder, and what to do.`
  (before `class FsErrorView`), add:

```dart
/// What went wrong reading a file or folder, in words.
String fsErrorText(FsException error, String machineName) =>
    switch (error.kind) {
      FsErrorKind.notFound => 'Not found on $machineName.',
      FsErrorKind.denied => "$machineName doesn't let you read this.",
      FsErrorKind.offline => '$machineName is not reachable right now.',
      _ => "Couldn't read it: ${error.message}",
    };
```

  and in `FsErrorView.build` replace

```dart
    final text = switch (error.kind) {
      FsErrorKind.notFound => 'Not found on $machineName.',
      FsErrorKind.denied => "$machineName doesn't let you read this.",
      FsErrorKind.offline => '$machineName is not reachable right now.',
      _ => "Couldn't read it: ${error.message}",
    };
```

  with

```dart
    final text = fsErrorText(error, machineName);
```

  Check: `(cd app && flutter test test/files_test.dart)` still has exactly the same 3 failures
  as step 1 and no new ones.

- [x] 3. **Let a screen start from a given listing.** In `FilesScreen`:
  - constructor: after `this.onPick,` add `this.listing,`
  - after the field `final void Function(String path)? onPick;` add:

```dart
  /// The listing of [path] when the caller already has it (a typed path checked before opening).
  final FsListing? listing;
```

  - in `_FilesScreenState.initState` replace `_load();` with:

```dart
    final given = widget.listing;
    if (given != null) {
      _listing = given;
    } else {
      _load();
    }
```

  - change `void _push(String path, FsKind kind) {` to
    `void _push(String path, FsKind kind, {FsListing? listing}) {` and inside it, in the
    `FilesScreen(` branch, after `onPick: widget.onPick,` add `listing: listing,`.
    Leave the `FileViewer(` branch and `_up` unchanged.

  Check: `(cd app && flutter analyze lib/ui/files/files_screen.dart)` reports no issues.

- [x] 4. **Check a typed path before opening it.** In `_FilesScreenState`, after the line
  `bool get _isPath => _typed.startsWith('/') || _typed.startsWith('~');` add:

```dart
  /// A typed path being checked before it opens.
  bool _going = false;

  /// The typed path that did not open, and why. This folder stays on screen.
  ({String path, FsException error})? _goFailed;
```

  After `initState` (before `Future<void> _load()`), add:

```dart
  /// Opens a typed path only after it lists; a failure stays here with the text.
  Future<void> _go(String typed) async {
    final path = typed.trim();
    if (_going || path.isEmpty) return;
    setState(() {
      _going = true;
      _goFailed = null;
    });
    try {
      final l = await widget.files.list(widget.machineId, path);
      if (!mounted) return;
      setState(() => _going = false);
      _push(path, FsKind.dir, listing: l);
    } on FsException catch (e) {
      if (!mounted) return;
      setState(() {
        _going = false;
        _goFailed = (path: path, error: e);
      });
    }
  }
```

  In `build`, in the `TextField(key: const Key('go-or-filter'), ...)`, replace

```dart
                onChanged: (v) => setState(() => _typed = v),
                textInputAction: TextInputAction.go,
                onSubmitted: (v) {
                  if (_isPath) _push(v.trim(), FsKind.dir);
                },
```

  with

```dart
                onChanged: (v) => setState(() {
                  _typed = v;
                  _goFailed = null;
                }),
                textInputAction: TextInputAction.go,
                onSubmitted: (v) {
                  if (_isPath) _go(v);
                },
```

  and directly before `Expanded(child: _body(listing, entries, hiddenCount, pick)),` add:

```dart
          if (_going) const LinearProgressIndicator(minHeight: 2),
          if (_goFailed case final failed?)
            Padding(
              padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      fsErrorText(failed.error, widget.machineName),
                      key: const Key('go-error'),
                      style: TextStyle(color: Tk.danger),
                    ),
                  ),
                  TextButton(
                    key: const Key('go-retry'),
                    onPressed: () => _go(failed.path),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
```

  Check: all tests in the file pass.

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/files_test.dart)
```

- [x] 5. **Format and lint.** Run `(cd app && dart format lib/ui/files/files_screen.dart test/files_test.dart)`
  (it rewrites the files; that is expected), then the final check. If `flutter analyze`
  reports something unused, delete the unused code; never add `// ignore:` comments.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && dart format --output=none --set-exit-if-changed lib/ui/files/files_screen.dart test/files_test.dart)
(cd app && flutter analyze)
(cd app && flutter test test/files_test.dart)
grep -q "Future<void> _go(String typed)" app/lib/ui/files/files_screen.dart
grep -q "String fsErrorText(FsException error, String machineName)" app/lib/ui/files/files_screen.dart
grep -q "Key('go-retry')" app/lib/ui/files/files_screen.dart
grep -q "a_mistyped_path_stays_in_the_folder_with_its_text" app/test/files_test.dart
grep -q "a_second_go_while_checking_opens_one_screen" app/test/files_test.dart
! grep -q "_push(v.trim(), FsKind.dir)" app/lib/ui/files/files_screen.dart
! grep -q "// ignore" app/lib/ui/files/files_screen.dart
echo "plan 12 ok"
```
