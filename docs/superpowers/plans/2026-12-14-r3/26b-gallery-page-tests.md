# 26b. Settings › Mods › Add mods: the gallery page (the tests)

**Scope:** `app/test/support/mods_fakes.dart`, `app/test/mods_test.dart`. Do not touch anything
else (never `lib/`: plan 26a wrote the page). Do not commit.

Plan 26a wrote the page; this plan adds the tests "gallery install, update and remove" that prove
the rules in `26a-gallery-page-code.md` (section "Behaviour (rules)").

**Prerequisites:** plan 26a done. Proof (must print `ok`):

```sh
grep -q "class GalleryPage extends StatefulWidget" app/lib/ui/mods/gallery_page.dart && ! grep -q "class FakeInstaller" app/test/support/mods_fakes.dart && echo ok
```

## Steps

Copy every block exactly: every class and test, in this order, nothing added.

- [ ] 1. **Fake installer.** At the end of `app/test/support/mods_fakes.dart` add (the file
  already imports `mods_repository.dart` and `mods.dart`):

```dart
/// Records each installing call as one line, such as `install disk null`.
class FakeInstaller implements ModsInstaller {
  final calls = <String>[];
  List<GalleryStatus> statuses = [];

  /// Thrown by `galleryStatus`.
  ModException? statusError;

  /// Thrown by the next action, then cleared.
  ModException? error;
  ModFetch? fetched;

  Future<void> _record(String line) async {
    calls.add(line);
    final e = error;
    error = null;
    if (e != null) throw e;
  }

  @override
  Future<List<GalleryStatus>> galleryStatus(String machineId) async {
    if (statusError case final e?) throw e;
    return statuses;
  }

  @override
  Future<void> galleryInstall(
    String machineId,
    String id, {
    required String? expect,
  }) => _record('install $id $expect');

  @override
  Future<void> galleryRemove(
    String machineId,
    String id, {
    required String expect,
  }) => _record('remove $id $expect');

  @override
  Future<ModFetch> fetch(String machineId, String url) async {
    await _record('fetch $url');
    return fetched!;
  }

  @override
  Future<void> install(String machineId, ModFetch fetched) =>
      _record('mod-install ${fetched.stage} ${fetched.commit}');
}
```

- [ ] 2. **Add the tests.** In `app/test/mods_test.dart` add two imports, keeping the
  alphabetical order of the `package:pocket_herdr/...` lines:
  `import 'package:pocket_herdr/ui/mods/gallery_page.dart';` (after `.../ui/mods/blocks.dart`) and
  `import 'package:pocket_herdr/ui/shell/hold_button.dart';` (before `.../ui/theme/tokens.dart`).
  At the end of `main()` (before its last closing `}`, after the tests plan 24 added) add:

```dart
  const gallery = [
    GalleryEntry(
      id: 'disk',
      title: 'Disk',
      version: '1.0.0',
      about: '',
      needs: ['python3'],
      digest: 'g-disk',
    ),
    GalleryEntry(
      id: 'git-work',
      title: 'Git work',
      version: '1.1.0',
      about: 'Unpushed work.',
      needs: ['python3', 'git'],
      digest: 'g-git',
    ),
    GalleryEntry(
      id: 'system-load',
      title: 'System load',
      version: '1.0.0',
      about: '',
      needs: ['python3'],
      digest: 'g-load',
    ),
    GalleryEntry(
      id: 'plan-quotas',
      title: 'Plan Quotas',
      version: '1.4.0',
      about: '',
      needs: ['python3'],
      digest: 'g-pq',
    ),
  ];

  FakeInstaller galleryInstaller() => FakeInstaller()
    ..statuses = const [
      GalleryStatus(id: 'disk', version: '1.0.0', state: GalleryState.absent),
      GalleryStatus(
        id: 'git-work',
        version: '1.1.0',
        installed: '1.0.0',
        state: GalleryState.managed,
        digest: 'd-git',
      ),
      GalleryStatus(
        id: 'system-load',
        version: '1.0.0',
        installed: '1.0.0',
        state: GalleryState.modified,
        digest: 'd-load',
      ),
      GalleryStatus(
        id: 'plan-quotas',
        version: '1.4.0',
        installed: '1.4.0',
        state: GalleryState.managed,
        digest: 'd-pq',
      ),
    ];

  Future<ModsController> galleryOn(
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
        gallery: () async => gallery,
      ),
    );
    return c;
  }

  testWidgets('the_gallery_shows_each_mod_with_what_it_needs_and_its_state', (
    tester,
  ) async {
    await galleryOn(tester, galleryInstaller());
    expect(find.text('Disk · 1.0.0'), findsOneWidget);
    expect(find.text('Needs python3, git'), findsOneWidget);
    expect(
      find.text('Writes ~/.config/pocket-herdr/mods/disk'),
      findsOneWidget,
    );
    expect(find.text('Not installed'), findsOneWidget);
    expect(find.text('Installed 1.0.0; 1.1.0 is available'), findsOneWidget);
    expect(find.text('Changed on WSL, so it is left alone'), findsOneWidget);
    expect(find.text('Installed 1.4.0'), findsOneWidget);
    expect(find.byKey(const Key('gallery-install-disk')), findsOneWidget);
    expect(find.byKey(const Key('gallery-update-git-work')), findsOneWidget);
    expect(find.byKey(const Key('gallery-remove-git-work')), findsOneWidget);
    expect(find.text('Unpushed work.'), findsOneWidget);
    expect(
      find.byKey(const Key('gallery-remove-system-load')),
      findsNothing,
      reason: 'a changed mod gets no actions',
    );
    expect(
      find.text('Comes with pocketd and stays: switch it off in Mods instead'),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('gallery-remove-plan-quotas')),
      findsNothing,
      reason: 'pocketd refuses to remove its bundled mod',
    );
  });

  testWidgets('install_and_update_send_the_expected_digest_and_leave_it_off', (
    tester,
  ) async {
    final installer = galleryInstaller();
    final c = await galleryOn(tester, installer);
    await c.setEnabled('m1', 'git-work', true);
    await tester.tap(find.byKey(const Key('gallery-install-disk')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gallery-update-git-work')));
    await tester.pumpAndSettle();
    expect(installer.calls, ['install disk null', 'install git-work d-git']);
    expect(c.isEnabled('m1', 'disk'), isFalse);
    expect(c.isEnabled('m1', 'git-work'), isFalse, reason: 'off after update');
  });

  testWidgets('remove_needs_a_hold', (tester) async {
    final installer = galleryInstaller();
    await galleryOn(tester, installer);
    final remove = find.byKey(const Key('gallery-remove-git-work'));
    await tester.tap(remove);
    await tester.pump(const Duration(seconds: 3));
    expect(installer.calls, isEmpty, reason: 'a tap removes nothing');
    final gesture = await tester.startGesture(tester.getCenter(remove));
    await tester.pump();
    await tester.pump(HoldButton.holdTime + const Duration(milliseconds: 50));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(installer.calls, ['remove git-work d-git']);
  });

  testWidgets('a_failed_gallery_install_says_what_happened', (tester) async {
    final installer = galleryInstaller()
      ..error = const ModException(
        ModErrorKind.other,
        'disk changed on the machine; nothing was written',
      );
    await galleryOn(tester, installer);
    await tester.tap(find.byKey(const Key('gallery-install-disk')));
    await tester.pumpAndSettle();
    expect(
      find.text('disk changed on the machine; nothing was written'),
      findsOneWidget,
    );
  });

  testWidgets('an_old_pocketd_keeps_the_gallery_dimmed_with_its_reason', (
    tester,
  ) async {
    final installer = galleryInstaller()
      ..statusError = const ModException(ModErrorKind.tooOld, 'too old');
    await galleryOn(tester, installer);
    expect(find.text('Disk · 1.0.0'), findsOneWidget, reason: 'still listed');
    expect(
      find.textContaining('Update pocketd on WSL to install from the gallery'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('gallery-install-disk')), findsNothing);
  });

  testWidgets('an_unreachable_machine_installs_nothing', (tester) async {
    final installer = galleryInstaller();
    await galleryOn(tester, installer, machines: () => const []);
    expect(find.text('WSL is not reachable now'), findsNWidgets(4));
    await tester.tap(find.byKey(const Key('gallery-install-disk')));
    await tester.pumpAndSettle();
    expect(installer.calls, isEmpty);
  });

  testWidgets('settings_open_add_mods_for_a_machine', (tester) async {
    final installer = galleryInstaller();
    final c = ModsController(
      backend: FakeMods()..mods['m1'] = [modInfo('plan-quotas')],
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
      installer: installer,
    );
    await c.load();
    await show(tester, ModsSettings(controller: c));
    await tester.tap(find.byKey(const Key('mods-add-m1')));
    await tester.pumpAndSettle();
    expect(find.text('Add mods to WSL'), findsOneWidget);
  });
```

- [ ] 3. **Run them.** All must pass:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/mods_test.dart)
```

  The page is already right (plan 26a). If a test fails, compare it with the block above
  character by character. Never change `lib/`, never loosen an expectation. If it still fails,
  stop and say which test and why.

- [ ] 4. **Format and analyze.** `(cd app && dart format test/mods_test.dart test/support/mods_fakes.dart)`,
  then `(cd app && flutter analyze)` must say `No issues found!`; never add `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
cd app
flutter test test/mods_test.dart test/mods_repository_test.dart test/widget_feed_test.dart
flutter analyze
dart format --output=none --set-exit-if-changed lib/ui/mods/gallery_page.dart test/mods_test.dart test/support/mods_fakes.dart
grep -q "class GalleryPage extends StatefulWidget" lib/ui/mods/gallery_page.dart
grep -q "rootBundle.loadString('assets/gallery.json')" lib/ui/mods/gallery_page.dart
grep -q "Key('mods-add-\${widget.id}')" lib/ui/mods/mods_settings.dart
grep -q "class FakeInstaller implements ModsInstaller" test/support/mods_fakes.dart
grep -q "remove_needs_a_hold" test/mods_test.dart
echo "plan 26b ok"
```

