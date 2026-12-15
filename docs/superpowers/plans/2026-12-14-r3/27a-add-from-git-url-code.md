# 27a. "Add from a git URL" on the Add mods page, installed only by a hold (the code)

**Scope:** `app/lib/ui/mods/gallery_page.dart`. Do not touch anything else (not the tests: plan
27b adds them). Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §B5, second bullet. Plan 27 was split in
two so each half fits one session: this one writes the page, 27b adds the tests "fetch then
install", "a commit that changed between the two is refused", "a tap without the hold does
nothing", "the switch is off after install".

**Prerequisites:** plans 26a and 26b done (pocketd's side is plan 23; the tests use fakes). Proof (must
print `ok`):

```sh
grep -q "class GalleryPage extends StatefulWidget" app/lib/ui/mods/gallery_page.dart && ! grep -q "git-url" app/lib/ui/mods/gallery_page.dart && echo ok
```

## Behaviour (rules)

1. Under the gallery, a heading "Add from a git URL", a URL field (`Key('git-url')`, URL keyboard,
   no autocorrect) and a "Fetch" button (`Key('git-fetch')`, also the keyboard's submit). Fetch is
   disabled while a fetch runs and while the machine is not in `controller.machines()`.
2. Fetch calls `installer.fetch(machineId, url)` (the URL trimmed). While it runs a thin
   `LinearProgressIndicator`. A failure shows `ModException.describe` in red
   (`Key('git-error')`) and the field keeps the typed text.
3. A fetch result shows (`Key('git-facts')`), in this order: `<title> <version> (<name>)`,
   `Source: <url>`, `Commit: <commit>`, for an update `Replaces commit: <old>` and
   `Changed: <paths, comma separated>` (or `nothing`), `Runs when you switch it on:` then the
   exact program line `argvLine` in the mono font (`Key('git-argv')`), `Files:` then
   `<path>  <size> B` per file, then a `HoldButton` (`Key('git-install')`) with label
   `Install on <machine>` (shown as `Hold: Install on <machine>`).
   Why a hold: installing puts code from the internet on the person's machine.
4. Editing the URL so it differs from the fetched one drops the facts and the hold: only what was
   shown can be installed.
5. A tap on the hold does nothing (HoldButton's own hint). A completed hold calls
   `installer.install(machineId, fetched)` (exactly that stage and commit), THEN
   `controller.setEnabled(machineId, name, false)`, THEN shows
   `Installed <title> on <machine>. It is off: turn it on under Mods once you have read it.`
   (`Key('git-done')`).
6. If the machine is not reachable when the hold completes, nothing is sent and
   `<machine> is not reachable now; nothing was installed.` shows in red; while unreachable the
   facts say `<machine> is not reachable now; nothing installs.` and the hold is disabled.
7. After an install, failed or not, the facts are dropped (pocketd removed that stage either way):
   a retry starts with Fetch. A refusal (e.g. the commit moved) shows pocketd's message.


## Steps

Copy the code block exactly as written: do not rename, reorder or "improve" anything.

- [ ] 1. **The page.** Replace the whole content of `app/lib/ui/mods/gallery_page.dart` with
  (it is plan 26's page plus the git section; the gallery part is unchanged):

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

  /// The git URL as typed; kept when a fetch or an install fails.
  final _url = TextEditingController();

  /// What the last fetch staged, and the URL it came from. Only this is installed.
  ModFetch? _fetched;
  String? _fetchedUrl;
  bool _fetching = false;
  bool _installing = false;
  String? _gitError;
  String? _gitDone;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    final url = _url.text.trim();
    if (url.isEmpty || _fetching || !_ready) return;
    setState(() {
      _fetching = true;
      _fetched = null;
      _gitError = null;
      _gitDone = null;
    });
    try {
      final f = await widget.installer.fetch(widget.machineId, url);
      if (!mounted) return;
      setState(() {
        _fetched = f;
        _fetchedUrl = url;
      });
    } on ModException catch (e) {
      if (mounted) setState(() => _gitError = e.describe);
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  Future<void> _install() async {
    final f = _fetched;
    if (f == null || _installing) return;
    // The hold may end after the machine went away: say so, install nothing.
    if (!_ready) {
      setState(
        () => _gitError =
            '${widget.machineName} is not reachable now; nothing was installed.',
      );
      return;
    }
    setState(() {
      _installing = true;
      _gitError = null;
    });
    try {
      await widget.installer.install(widget.machineId, f);
      // It arrives switched off, also when it replaced a mod that was on.
      await widget.controller.setEnabled(widget.machineId, f.name, false);
      if (!mounted) return;
      setState(
        () => _gitDone =
            'Installed ${f.title} on ${widget.machineName}. It is off: turn it '
            'on under Mods once you have read it.',
      );
    } on ModException catch (e) {
      if (mounted) setState(() => _gitError = e.describe);
    } finally {
      // Installed or refused, that stage is gone: a retry starts with a new fetch.
      if (mounted) {
        setState(() {
          _installing = false;
          _fetched = null;
        });
      }
    }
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
          _heading('Add from a git URL'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Tk.s16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('git-url'),
                    controller: _url,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      hintText: 'https://github.com/you/your-mod',
                    ),
                    // What was fetched belongs to the URL it came from.
                    onChanged: (t) {
                      if (_fetched != null && t.trim() != _fetchedUrl) {
                        setState(() => _fetched = null);
                      }
                    },
                    onSubmitted: (_) => _fetch(),
                  ),
                ),
                const SizedBox(width: Tk.s8),
                TextButton(
                  key: const Key('git-fetch'),
                  onPressed: _fetching || !_ready ? null : _fetch,
                  child: const Text('Fetch'),
                ),
              ],
            ),
          ),
          if (_fetching)
            const Padding(
              padding: EdgeInsets.all(Tk.s16),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (_gitError case final e?)
            Padding(
              padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, 0),
              child: Text(
                e,
                key: const Key('git-error'),
                style: TextStyle(color: Tk.danger),
              ),
            ),
          if (_gitDone case final d?)
            Padding(
              padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, 0),
              child: Text(
                d,
                key: const Key('git-done'),
                style: TextStyle(color: Tk.text),
              ),
            ),
          if (_fetched case final f?) _facts(f),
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

  Widget _fact(String text) =>
      Text(text, style: TextStyle(color: Tk.muted, fontSize: 12));

  /// What was fetched, all of it, above the hold that installs exactly that.
  Widget _facts(ModFetch f) {
    final mono = TextStyle(
      fontFamily: Tk.fontMono,
      color: Tk.text,
      fontSize: 12,
    );
    return Padding(
      key: const Key('git-facts'),
      padding: const EdgeInsets.all(Tk.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${f.title} ${f.version} (${f.name})',
            style: TextStyle(color: Tk.text, fontWeight: FontWeight.w600),
          ),
          _fact('Source: ${_fetchedUrl ?? ''}'),
          _fact('Commit: ${f.commit}'),
          if (f.replaces case final r?) ...[
            _fact('Replaces commit: ${r.commit}'),
            _fact(
              'Changed: ${r.changed.isEmpty ? 'nothing' : r.changed.join(', ')}',
            ),
          ],
          const SizedBox(height: Tk.s8),
          _fact('Runs when you switch it on:'),
          Text(f.argvLine, key: const Key('git-argv'), style: mono),
          const SizedBox(height: Tk.s8),
          _fact('Files:'),
          for (final file in f.files)
            Text('${file.path}  ${file.size} B', style: mono),
          const SizedBox(height: Tk.s12),
          if (!_ready)
            _fact(
              '${widget.machineName} is not reachable now; nothing installs.',
            ),
          HoldButton(
            key: const Key('git-install'),
            label: 'Install on ${widget.machineName}',
            enabled: _ready && !_installing,
            onFire: _install,
          ),
        ],
      ),
    );
  }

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

  Check (all pass):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/mods_test.dart)
```

- [ ] 2. **Format and analyze.** `(cd app && dart format lib/ui/mods/gallery_page.dart test/mods_test.dart)`,
  then `(cd app && flutter analyze)` must say `No issues found!`; never add `// ignore:`.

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
git diff --quiet -- test
echo "plan 27a ok"
```

