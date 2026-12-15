# 26. Settings › Mods › Add mods: the gallery page

**Scope:** `app/lib/ui/mods/gallery_page.dart` (new), `app/lib/ui/mods/mods_settings.dart`,
`app/test/support/mods_fakes.dart`, `app/test/mods_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §B5, first bullet (the screen half) and
its tests "gallery install, update and remove". The git URL part of the same page is plan 27.

**Prerequisites:** plan 25 done, and plans 15 (generates `app/assets/gallery.json`), 16 and 17
(the gallery RPCs in pocketd). Proof (must print `ok`, then the catalogue's
keys):

```sh
grep -q "abstract interface class ModsInstaller" app/lib/data/repositories/mods_repository.dart \
  && grep -q '"gallery.status"' pocketd/crates/pocketd/src/serve.rs \
  && grep -q 'gallery.json' app/pubspec.yaml && test -f app/assets/gallery.json && echo ok
python3 -c "import json; m=json.load(open('app/assets/gallery.json'))['mods']; print(sorted(m[0]))"
```

The second line must include `about`, `digest`, `id`, `needs`, `title` and `version` (plan 15
writes them). If one of those is missing or named otherwise, STOP and report it:
`GalleryEntry.listFromJson` (plan 25) reads exactly these keys, and the two must agree.

## Behaviour (rules)

1. Each machine's section in Settings › Mods ends with a tile "Add mods"
   (`Key('mods-add-<machineId>')`) when `controller.installer` is not null. It opens
   `GalleryPage`; coming back re-lists that machine's mods.
2. `GalleryPage` reads the catalogue from `assets/gallery.json` (injectable `gallery` function for
   tests) and `installer.galleryStatus(machineId)`. A missing catalogue or a failing status call
   never blanks the page: the reason shows under "Gallery" (`Key('gallery-problem')`), muted.
   For `ModErrorKind.tooOld` the reason is
   `Update pocketd on <machine> to install from the gallery: reconnect to it from the app.`
3. Every catalogue mod is listed, also when no action is possible: `<title> · <version>`, then
   its `about` (when not empty), `Needs <needs, comma separated>` (when any),
   `Writes ~/.config/pocket-herdr/mods/<id>`, and its state: `Not installed`; `Installed <v>`; `Installed <v>; <new> is available`;
   `Changed on <machine>, so it is left alone`; `A folder named <id> that the app did not write is
   there; it is left alone`; and `<machine> is not reachable now` when the machine is not in
   `controller.machines()`.
4. Actions: absent → `FilledButton` "Install" (`Key('gallery-install-<id>')`, sends
   `expect: null`); managed with another version → "Update to <v>"
   (`Key('gallery-update-<id>')`, sends `expect: <status digest>`); managed → `HoldButton`
   "Remove" (`Key('gallery-remove-<id>')`, a hold: it deletes; sends `expect: <status digest>`).
   Modified or unmanaged: no actions. `plan-quotas` never gets an action and says
   `Comes with pocketd and stays: switch it off in Mods instead` in place of the `Writes` line:
   pocketd writes it by itself and refuses `gallery.install` / `gallery.remove` for it with
   `bundled` (plans 16 and 17). Actions are disabled while another runs, while the machine
   is unreachable, and when there is a gallery problem (rule 2).
   (`HoldButton` writes `Hold: ` before its label, so the button reads `Hold: Remove`.)
5. After an action succeeds, the controller switches that mod off
   (`setEnabled(machineId, id, false)`): what was installed or replaced arrives off. Then the
   status is read again. A failure shows `ModException.describe` in red under that mod
   (`Key('gallery-error-<id>')`) and keeps the page as it was.
6. The page ends with the muted line `A mod is a program that runs as you on <machine>. It arrives
   switched off; read it before you turn it on.`

## Steps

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

- [ ] 2. **Add the failing tests.** In `app/test/mods_test.dart` add two imports, keeping the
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

  Check (must FAIL to compile: `gallery_page.dart` does not exist yet):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/mods_test.dart 2>&1 | grep -q "gallery_page.dart" && echo "fails as expected")
```

- [ ] 3. **The page.** Create `app/lib/ui/mods/gallery_page.dart` with exactly:

```dart
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import '../../data/repositories/mods_repository.dart';
import '../../data/wire/mods.dart';
import '../shell/hold_button.dart';
import '../theme/tokens.dart';
import 'mods_controller.dart';

/// The gallery as the app ships it.
Future<List<GalleryEntry>> loadGallery() async => GalleryEntry.listFromJson(
  jsonDecode(await rootBundle.loadString('assets/gallery.json')),
);

/// Settings › Mods › Add mods: the gallery for one machine. Installing never runs a mod:
/// what is installed arrives switched off.
class GalleryPage extends StatefulWidget {
  const GalleryPage({
    super.key,
    required this.controller,
    required this.installer,
    required this.machineId,
    required this.machineName,
    this.gallery = loadGallery,
  });

  final ModsController controller;
  final ModsInstaller installer;
  final String machineId;
  final String machineName;
  final Future<List<GalleryEntry>> Function() gallery;

  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  List<GalleryEntry> _entries = const [];
  Map<String, GalleryStatus> _status = const {};

  /// Why the gallery's actions are dimmed (an old pocketd, a missing gallery list).
  String? _galleryProblem;

  /// The gallery mod an action runs for; one at a time.
  String? _busy;

  /// Per gallery mod, what its last action said when it failed.
  final Map<String, String> _errors = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool get _ready =>
      widget.controller.machines().any((m) => m.$1 == widget.machineId);

  Future<void> _load() async {
    List<GalleryEntry> entries = const [];
    String? problem;
    try {
      entries = await widget.gallery();
    } catch (_) {
      // A build without the gallery file still offers a git URL.
      problem = 'The gallery list is missing from this build of the app.';
    }
    Map<String, GalleryStatus> status = const {};
    try {
      status = {
        for (final s in await widget.installer.galleryStatus(widget.machineId))
          s.id: s,
      };
    } on ModException catch (e) {
      problem ??= e.kind == ModErrorKind.tooOld
          ? 'Update pocketd on ${widget.machineName} to install from the gallery: '
                'reconnect to it from the app.'
          : e.describe;
    }
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _status = status;
      _galleryProblem = problem;
    });
  }

  Future<void> _act(String id, Future<void> Function() action) async {
    setState(() {
      _busy = id;
      _errors.remove(id);
    });
    try {
      await action();
      // What was installed or replaced starts switched off.
      await widget.controller.setEnabled(widget.machineId, id, false);
    } on ModException catch (e) {
      _errors[id] = e.describe;
    }
    if (!mounted) return;
    setState(() => _busy = null);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Add mods to ${widget.machineName}')),
      body: ListView(
        children: [
          _heading('Gallery'),
          if (_galleryProblem case final p?)
            Padding(
              key: const Key('gallery-problem'),
              padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s8),
              child: Text(p, style: TextStyle(color: Tk.muted)),
            ),
          for (final e in _entries) _galleryTile(e),
          Padding(
            padding: const EdgeInsets.all(Tk.s16),
            child: Text(
              'A mod is a program that runs as you on ${widget.machineName}. '
              'It arrives switched off; read it before you turn it on.',
              style: TextStyle(color: Tk.muted, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s24, Tk.s16, Tk.s8),
    child: Text(
      text,
      style: TextStyle(
        color: Tk.muted,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _galleryTile(GalleryEntry e) {
    // pocketd writes Plan Quotas by itself and refuses to install or remove it.
    final bundled = e.id == 'plan-quotas';
    final s = _status[e.id];
    final usable = !bundled && s != null && _galleryProblem == null && _ready;
    final busy = _busy != null;
    final lines = <String>[
      if (e.about.isNotEmpty) e.about,
      if (e.needs.isNotEmpty) 'Needs ${e.needs.join(', ')}',
      if (bundled)
        'Comes with pocketd and stays: switch it off in Mods instead'
      else
        'Writes ~/.config/pocket-herdr/mods/${e.id}',
      if (s != null)
        switch (s.state) {
          GalleryState.absent => 'Not installed',
          GalleryState.managed when s.installed == s.version =>
            'Installed ${s.installed}',
          GalleryState.managed =>
            'Installed ${s.installed ?? ''}; ${s.version} is available',
          GalleryState.modified =>
            'Changed on ${widget.machineName}, so it is left alone',
          GalleryState.unmanaged =>
            'A folder named ${e.id} that the app did not write is there; '
                'it is left alone',
        },
      if (!_ready) '${widget.machineName} is not reachable now',
    ];
    final actions = <Widget>[
      if (!bundled && s?.state == GalleryState.absent)
        FilledButton(
          key: Key('gallery-install-${e.id}'),
          onPressed: usable && !busy
              ? () => _act(
                  e.id,
                  () => widget.installer.galleryInstall(
                    widget.machineId,
                    e.id,
                    expect: null,
                  ),
                )
              : null,
          child: const Text('Install'),
        ),
      if (!bundled &&
          s?.state == GalleryState.managed &&
          s!.installed != s.version)
        FilledButton(
          key: Key('gallery-update-${e.id}'),
          onPressed: usable && !busy
              ? () => _act(
                  e.id,
                  () => widget.installer.galleryInstall(
                    widget.machineId,
                    e.id,
                    expect: s.digest,
                  ),
                )
              : null,
          child: Text('Update to ${s.version}'),
        ),
      if (!bundled && s?.state == GalleryState.managed && s!.digest != null)
        HoldButton(
          key: Key('gallery-remove-${e.id}'),
          label: 'Remove',
          dense: true,
          enabled: usable && !busy,
          onFire: () => _act(
            e.id,
            () => widget.installer.galleryRemove(
              widget.machineId,
              e.id,
              expect: s.digest!,
            ),
          ),
        ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Tk.s16, vertical: Tk.s8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [e.title, if (e.version.isNotEmpty) e.version].join(' · '),
            style: TextStyle(
              color: s != null && _ready ? Tk.text : Tk.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
          for (final l in lines)
            Text(l, style: TextStyle(color: Tk.muted, fontSize: 12)),
          if (_errors[e.id] case final err?)
            Text(
              err,
              key: Key('gallery-error-${e.id}'),
              style: TextStyle(color: Tk.danger, fontSize: 12),
            ),
          if (actions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Tk.s8),
              child: Wrap(spacing: Tk.s8, runSpacing: Tk.s8, children: actions),
            ),
        ],
      ),
    );
  }
}
```

- [ ] 4. **The way in.** In `app/lib/ui/mods/mods_settings.dart` add
  `import 'gallery_page.dart';` directly above `import 'mod_icon.dart';`. In
  `_MachineModsState.build`, the `Column`'s children end with

```dart
            else
              for (final m in snap.data!) _tile(context, m),
          ],
```

  Insert between the `for` line and `],`:

```dart
            if (widget.controller.installer case final installer?)
              ListTile(
                key: Key('mods-add-${widget.id}'),
                leading: Icon(Icons.add, color: Tk.accent),
                title: const Text('Add mods'),
                subtitle: Text(
                  'From the gallery or a git URL',
                  style: TextStyle(color: Tk.muted, fontSize: 12),
                ),
                onTap: () => Navigator.of(context)
                    .push(
                      MaterialPageRoute<void>(
                        builder: (_) => GalleryPage(
                          controller: widget.controller,
                          installer: installer,
                          machineId: widget.id,
                          machineName: widget.name,
                        ),
                      ),
                    )
                    // What was installed or removed shows in the list.
                    .then((_) {
                      if (mounted) {
                        setState(
                          () => _mods = widget.controller.list(widget.id),
                        );
                      }
                    }),
              ),
```

  Check (all pass):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/mods_test.dart)
```

- [ ] 5. **Format and analyze.** `(cd app && dart format lib/ui/mods/gallery_page.dart test/mods_test.dart test/support/mods_fakes.dart)`.
  Do NOT format `mods_settings.dart` (it reflows lines this plan does not own; the block above is
  formatted). `(cd app && flutter analyze)` must say `No issues found!`; never add `// ignore:`.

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
echo "plan 26 ok"
```
