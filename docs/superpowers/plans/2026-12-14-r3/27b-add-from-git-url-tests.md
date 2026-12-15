# 27b. "Add from a git URL" on the Add mods page (the tests)

**Scope:** `app/test/mods_test.dart` only. Do not touch anything else (never `lib/`: plan 27a
wrote the page). Do not commit.

Plan 27a wrote the git section of the page; this plan adds the tests that prove the rules in
`27a-add-from-git-url-code.md` (section "Behaviour (rules)").

**Prerequisites:** plan 27a done. Proof (must print `ok`):

```sh
grep -q "key: const Key('git-install')" app/lib/ui/mods/gallery_page.dart && ! grep -q "a_git_url_shows_what_it_fetched" app/test/mods_test.dart && echo ok
```

## Steps

Copy the block exactly: every test, in this order, nothing added.

- [x] 1. **Add the tests.** At the end of `main()` in `app/test/mods_test.dart` (before
  its last closing `}`, after the tests plan 26 added) add:

```dart
  final diskFetch = ModFetch.fromJson({
    'stage': '0123456789abcdef',
    'name': 'disk',
    'title': 'Disk',
    'version': '1.0.0',
    'commit': 'c' * 40,
    'argv': ['python3', './collect.py'],
    'files': [
      {'path': 'collect.py', 'size': 120},
      {'path': 'mod.json', 'size': 80},
    ],
  });

  Future<ModsController> gitOn(
    WidgetTester tester,
    FakeInstaller installer, {
    List<(String, String)> Function()? machines,
  }) async {
    final c = ModsController(
      backend: FakeMods(),
      prefs: MemoryPrefs(),
      machines: machines ?? () => const [('m1', 'WSL')],
      installer: installer,
    );
    await c.load();
    await show(
      tester,
      GalleryPage(
        controller: c,
        installer: installer,
        machineId: 'm1',
        machineName: 'WSL',
        gallery: () async => const [],
      ),
    );
    return c;
  }

  Future<void> fetchUrl(WidgetTester tester, String url) async {
    await tester.enterText(find.byKey(const Key('git-url')), url);
    await tester.tap(find.byKey(const Key('git-fetch')));
    await tester.pumpAndSettle();
  }

  Future<void> hold(WidgetTester tester, Finder button) async {
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(tester.getCenter(button));
    await tester.pump();
    await tester.pump(HoldButton.holdTime + const Duration(milliseconds: 50));
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('a_git_url_shows_what_it_fetched_and_installs_only_by_a_hold', (
    tester,
  ) async {
    final installer = FakeInstaller()..fetched = diskFetch;
    final c = await gitOn(tester, installer);
    await c.setEnabled('m1', 'disk', true);
    await fetchUrl(tester, 'https://example.com/me/disk');
    expect(installer.calls, ['fetch https://example.com/me/disk']);
    expect(find.text('Disk 1.0.0 (disk)'), findsOneWidget);
    expect(find.text('Source: https://example.com/me/disk'), findsOneWidget);
    expect(find.text('Commit: ${'c' * 40}'), findsOneWidget);
    expect(find.text('python3 ./collect.py'), findsOneWidget);
    expect(find.text('collect.py  120 B'), findsOneWidget);
    expect(find.text('Hold: Install on WSL'), findsOneWidget);

    final install = find.byKey(const Key('git-install'));
    await tester.ensureVisible(install);
    await tester.tap(install);
    await tester.pump(const Duration(seconds: 3));
    expect(installer.calls, hasLength(1), reason: 'a tap installs nothing');

    await hold(tester, install);
    expect(installer.calls.last, 'mod-install 0123456789abcdef ${'c' * 40}');
    expect(find.byKey(const Key('git-done')), findsOneWidget);
    expect(find.byKey(const Key('git-facts')), findsNothing);
    expect(c.isEnabled('m1', 'disk'), isFalse, reason: 'it arrives off');
  });

  testWidgets('a_failed_fetch_says_why_and_keeps_the_url', (tester) async {
    final installer = FakeInstaller()
      ..error = const ModException(
        ModErrorKind.other,
        'not a URL pocketd accepts: it must start with https://',
      );
    await gitOn(tester, installer);
    await fetchUrl(tester, 'git://example.com/me/disk');
    expect(
      find.text('not a URL pocketd accepts: it must start with https://'),
      findsOneWidget,
    );
    expect(find.text('git://example.com/me/disk'), findsOneWidget);
    expect(find.byKey(const Key('git-install')), findsNothing);
  });

  testWidgets('a_refused_install_says_why_and_asks_for_a_new_fetch', (
    tester,
  ) async {
    final installer = FakeInstaller()..fetched = diskFetch;
    await gitOn(tester, installer);
    await fetchUrl(tester, 'https://example.com/me/disk');
    installer.error = const ModException(
      ModErrorKind.other,
      'the repository is not at the commit you saw; fetch it again',
    );
    await hold(tester, find.byKey(const Key('git-install')));
    expect(
      find.text('the repository is not at the commit you saw; fetch it again'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('git-install')), findsNothing);
    expect(find.text('https://example.com/me/disk'), findsOneWidget);
  });

  testWidgets('an_update_shows_the_old_commit_and_the_changed_files', (
    tester,
  ) async {
    final installer = FakeInstaller()
      ..fetched = ModFetch.fromJson({
        'stage': '0123456789abcdef',
        'name': 'disk',
        'title': 'Disk',
        'version': '1.1.0',
        'commit': 'c' * 40,
        'argv': ['python3', './collect.py'],
        'files': const [],
        'replaces': {
          'commit': 'b' * 40,
          'changed': ['collect.py', 'extra.txt'],
        },
      });
    await gitOn(tester, installer);
    await fetchUrl(tester, 'https://example.com/me/disk');
    expect(find.text('Replaces commit: ${'b' * 40}'), findsOneWidget);
    expect(find.text('Changed: collect.py, extra.txt'), findsOneWidget);
  });

  testWidgets('editing_the_url_drops_what_was_fetched', (tester) async {
    final installer = FakeInstaller()..fetched = diskFetch;
    await gitOn(tester, installer);
    await fetchUrl(tester, 'https://example.com/me/disk');
    expect(find.byKey(const Key('git-facts')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('git-url')),
      'https://example.com/me/other',
    );
    await tester.pump();
    expect(find.byKey(const Key('git-facts')), findsNothing);
  });

  testWidgets('nothing_installs_while_the_machine_is_unreachable', (
    tester,
  ) async {
    var reachable = true;
    final installer = FakeInstaller()..fetched = diskFetch;
    await gitOn(
      tester,
      installer,
      machines: () => reachable ? const [('m1', 'WSL')] : const [],
    );
    await fetchUrl(tester, 'https://example.com/me/disk');
    reachable = false;
    await hold(tester, find.byKey(const Key('git-install')));
    expect(
      find.text('WSL is not reachable now; nothing was installed.'),
      findsOneWidget,
    );
    expect(
      find.text('WSL is not reachable now; nothing installs.'),
      findsOneWidget,
    );
    expect(installer.calls, ['fetch https://example.com/me/disk']);
  });
```

- [x] 2. **Run them.** All must pass:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/mods_test.dart)
```

  The page is already right (plan 27a). If a test fails, compare it with the block above
  character by character. Never change `lib/`, never loosen an expectation. If it still fails,
  stop and say which test and why.

- [x] 3. **Format and analyze.** `(cd app && dart format test/mods_test.dart)`, then
  `(cd app && flutter analyze)` must say `No issues found!`; never add `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
cd app
flutter test test/mods_test.dart test/mods_repository_test.dart test/widget_feed_test.dart test/hold_button_test.dart
flutter analyze
dart format --output=none --set-exit-if-changed lib/ui/mods/gallery_page.dart test/mods_test.dart
grep -q "key: const Key('git-install')" lib/ui/mods/gallery_page.dart
grep -q "label: 'Install on \${widget.machineName}'" lib/ui/mods/gallery_page.dart
grep -q "widget.installer.install(widget.machineId, f)" lib/ui/mods/gallery_page.dart
grep -q "a_git_url_shows_what_it_fetched_and_installs_only_by_a_hold" test/mods_test.dart
echo "plan 27b ok"
```

