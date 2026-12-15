# 26a. Settings › Mods › Add mods: the gallery page (the code)

**Scope:** `app/lib/ui/mods/gallery_page.dart` (new), `app/lib/ui/mods/mods_settings.dart`.
Do not touch anything else (not the tests: plan 26b adds them). Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §B5, first bullet (the screen half).
The git URL part of the same page is plan 27. Plan 26 was split in two so each half fits one
session: this one writes the page, 26b adds the fake installer and the tests.

**Prerequisites:** plans 25a and 25b done, and plans 15 (generates `app/assets/gallery.json`), 16 and 17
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

Copy every code block exactly as written: do not rename, reorder or "improve" anything.

- [x] 1. **The page.** Create `app/lib/ui/mods/gallery_page.dart` with exactly:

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

- [x] 2. **The way in.** In `app/lib/ui/mods/mods_settings.dart` add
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

- [x] 3. **Format and analyze.** `(cd app && dart format lib/ui/mods/gallery_page.dart test/mods_test.dart test/support/mods_fakes.dart)`.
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
git diff --quiet -- test
echo "plan 26a ok"
```

