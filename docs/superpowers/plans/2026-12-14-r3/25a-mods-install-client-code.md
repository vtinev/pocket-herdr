# 25a. The app's typed calls for the gallery and for installing from git (the code)

**Scope:** `app/lib/data/wire/mods.dart`, `app/lib/data/services/pocketd_client.dart`,
`app/lib/data/repositories/mods_repository.dart`, `app/lib/ui/mods/mods_controller.dart`,
`app/lib/app.dart`.
Do not touch anything else (not the tests: plan 25b adds them). Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §B5, first bullet (the data half:
typed results for the gallery and for fetch and install). The screens are plans 26 and 27. Plan 25
was split in two so each half fits one session: this one writes the code, 25b adds the tests.

**Prerequisites:** plan 24 done (it edits the same two files first). Proof (must print `ok`):

```sh
grep -q "static String _entry(String name, String? digest)" app/lib/ui/mods/mods_controller.dart && ! grep -q "class ModFetch" app/lib/data/wire/mods.dart && echo ok
```

The pocketd side is plan 23 (`mods.fetch`, `mods.install`) and plans 16 and 17
(`gallery.status`, `gallery.install`, `gallery.remove`); the tests here use fake links, so they do
not need those to be done. Wire names are those of `00-contracts.md`. `assets/gallery.json` has no
field list in `00-contracts.md`; plan 15 writes `{"mods": [{"about", "digest", "icon", "id",
"needs": ["python3"], "places", "title", "version"}]}`. This plan reads `id`, `title`, `version`,
`about`, `needs` and `digest`, and tolerates any of them missing except `id`.

## Behaviour (rules)

1. `GalleryEntry.listFromJson(Object? v)`: entries of `v['mods']` that are maps with a string
   `id`; `title` defaults to the id, `version`, `about` and `digest` to `''`, `needs` to `[]`
   (non-strings dropped). Other keys (`icon`, `places`) are ignored. Anything else gives `[]`.
2. `GalleryStatus.fromJson`: `state` `absent` / `managed` / `modified` map to the enum; any
   other text maps to `GalleryState.unmanaged` (no actions are offered for it).
3. `ModFetch.fromJson` reads the `mods.fetch` result including optional `replaces`
   `{commit, changed}`. `argvLine` joins argv with spaces and writes an item that is empty or
   holds whitespace in double quotes with `\` and `"` escaped (same as `pocketd mod add`).
4. `PocketdClient`: `galleryStatus()`, `galleryInstall(id, expect:)` (sends `expect` even when
   null: explicit absence), `galleryRemove(id, expect:)`, `fetchMod(url)`, `installMod(stage,
   commit)`, with the method names and params of `00-contracts.md`.
5. `ModsInstaller` (new interface in `mods_repository.dart`), implemented by `ModsRepository`.
   `install(machineId, fetched)` sends exactly `fetched.stage` and `fetched.commit`.
   Every call goes through `_on`: a machine that is not `LinkState.ready` (stale, closed,
   attention) throws `ModException(offline)` and sends nothing.
6. An `RpcException` with code -32601 (method not found: an older pocketd) becomes
   `ModException(ModErrorKind.tooOld, "This machine's pocketd is too old for this. Reconnect to update it.")`.
   Every other pocketd error keeps its message (`ModErrorKind.other` for the new kinds), so the
   screen can show what pocketd said.
7. `ModsController` gets an optional `installer` (null: no installing offered); `app.dart` passes
   the same `ModsRepository` as `backend` and `installer`.


## Steps

Copy every code block exactly as written: do not rename, reorder or "improve" anything.

- [x] 1. **Wire types.** In `app/lib/data/wire/mods.dart`, directly above the line

```dart
enum ModErrorKind { notFound, timeout, exit, badJson, offline, other }
```

  insert (with one empty line after it):

```dart
/// One mod of the gallery as the app ships it in `assets/gallery.json`.
class GalleryEntry {
  const GalleryEntry({
    required this.id,
    required this.title,
    required this.version,
    required this.about,
    required this.needs,
    required this.digest,
  });

  /// Its folder name on the machine.
  final String id;
  final String title;
  final String version;

  /// One line on what it shows.
  final String about;

  /// The programs the machine needs for it to run, such as `python3`.
  final List<String> needs;
  final String digest;

  /// `{"mods": [...]}`. An entry without a string `id` is skipped.
  static List<GalleryEntry> listFromJson(Object? v) {
    final mods = v is Map ? v['mods'] : null;
    return [
      if (mods is List)
        for (final m in mods)
          if (m is Map && m['id'] is String)
            GalleryEntry(
              id: m['id'] as String,
              title: m['title'] as String? ?? m['id'] as String,
              version: m['version'] as String? ?? '',
              about: m['about'] as String? ?? '',
              needs: [
                for (final r in m['needs'] as List? ?? const [])
                  if (r is String) r,
              ],
              digest: m['digest'] as String? ?? '',
            ),
    ];
  }
}

/// What a machine has of a gallery mod.
enum GalleryState {
  /// Not there.
  absent,

  /// Written by the gallery and unchanged since.
  managed,

  /// Written by the gallery, then changed on the machine: left alone.
  modified,

  /// A folder of that name the gallery did not write: left alone.
  unmanaged,
}

/// One entry of `gallery.status`.
class GalleryStatus {
  const GalleryStatus({
    required this.id,
    required this.version,
    required this.state,
    this.installed,
    this.digest,
  });

  factory GalleryStatus.fromJson(Map<String, Object?> j) => GalleryStatus(
    id: j['id']! as String,
    version: j['version'] as String? ?? '',
    installed: j['installed'] as String?,
    // An unknown state gets no actions.
    state: switch (j['state']) {
      'absent' => GalleryState.absent,
      'managed' => GalleryState.managed,
      'modified' => GalleryState.modified,
      _ => GalleryState.unmanaged,
    },
    digest: j['digest'] as String?,
  );

  final String id;

  /// The version the machine's pocketd offers.
  final String version;

  /// The version on the machine; null when absent.
  final String? installed;
  final GalleryState state;

  /// The digest of the copy on the machine, sent back as `expect`.
  final String? digest;
}

/// One file of a fetched mod.
class ModFile {
  const ModFile(this.path, this.size);

  final String path;
  final int size;
}

/// A fetch that replaces a mod installed from the same URL.
class ModReplaces {
  const ModReplaces({required this.commit, required this.changed});

  /// The commit installed now.
  final String commit;

  /// Files changed, added or removed.
  final List<String> changed;
}

/// What `mods.fetch` staged on the machine. Nothing of it is installed or run yet.
class ModFetch {
  const ModFetch({
    required this.stage,
    required this.name,
    required this.title,
    required this.version,
    required this.commit,
    required this.argv,
    required this.files,
    this.replaces,
  });

  factory ModFetch.fromJson(Map<String, Object?> j) {
    final r = j['replaces'];
    return ModFetch(
      stage: j['stage']! as String,
      name: j['name']! as String,
      title: j['title'] as String? ?? j['name']! as String,
      version: j['version'] as String? ?? '',
      commit: j['commit']! as String,
      argv: [for (final a in j['argv']! as List) a as String],
      files: [
        for (final f in j['files'] as List? ?? const [])
          ModFile(
            (f as Map)['path']! as String,
            (f['size'] as num?)?.toInt() ?? 0,
          ),
      ],
      replaces: r is Map
          ? ModReplaces(
              commit: r['commit'] as String? ?? '',
              changed: [
                for (final c in r['changed'] as List? ?? const [])
                  if (c is String) c,
              ],
            )
          : null,
    );
  }

  /// The stage on the machine, sent back to install it.
  final String stage;
  final String name;
  final String title;
  final String version;
  final String commit;

  /// The program it runs once switched on.
  final List<String> argv;
  final List<ModFile> files;
  final ModReplaces? replaces;

  /// [argv] as one line, as `pocketd mod add` prints it: an empty item or one with
  /// whitespace is quoted.
  String get argvLine => argv
      .map(
        (a) => a.isEmpty || a.contains(RegExp(r'\s'))
            ? '"${a.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"'
            : a,
      )
      .join(' ');
}
```

  Then change that enum line to

```dart
enum ModErrorKind { notFound, timeout, exit, badJson, offline, tooOld, other }
```

  and in `ModException.describe` change

```dart
    ModErrorKind.offline || ModErrorKind.other => message,
```

  to

```dart
    ModErrorKind.offline ||
    ModErrorKind.tooOld ||
    ModErrorKind.other => message,
```

- [x] 2. **Client.** In `app/lib/data/services/pocketd_client.dart`, directly above the line
  `  /// A folder's git branch and logo.` (just after `runMod`), insert:

```dart
  /// The gallery mods on this machine: the version offered and what is installed.
  Future<List<GalleryStatus>> galleryStatus() async => [
    for (final m in (await _call('gallery.status', {}))['mods']! as List)
      GalleryStatus.fromJson(m as Map<String, Object?>),
  ];

  /// Installs or updates gallery mod [id]. [expect] is the digest of the copy on the
  /// machine, null when there is none; pocketd refuses when it no longer matches.
  Future<void> galleryInstall(String id, {required String? expect}) =>
      _call('gallery.install', {'id': id, 'expect': expect});

  /// Removes gallery mod [id], only while its digest is still [expect].
  Future<void> galleryRemove(String id, {required String expect}) =>
      _call('gallery.remove', {'id': id, 'expect': expect});

  /// Clones [url] into a stage on the machine. Nothing is installed or run.
  Future<ModFetch> fetchMod(String url) async =>
      ModFetch.fromJson(await _call('mods.fetch', {'url': url}));

  /// Installs a fetched stage, only while the machine still has [commit] for it.
  Future<void> installMod(String stage, String commit) =>
      _call('mods.install', {'stage': stage, 'commit': commit});

```

- [x] 3. **Repository.** Replace the whole content of
  `app/lib/data/repositories/mods_repository.dart` with:

```dart
import '../services/link.dart';
import '../services/pocketd_client.dart';
import '../wire/mods.dart';
import 'agents_repository.dart';

abstract interface class ModsBackend {
  Future<List<ModInfo>> list(String machineId);

  /// Runs its collect, with [arg] last when a button gave one.
  Future<ModOutput> run(String machineId, String name, {String? arg});
}

/// Installing mods on a machine, from the gallery or from a git URL. Every call throws
/// [ModException]: `offline` when the machine is not ready, `tooOld` when its pocketd
/// does not know the call.
abstract interface class ModsInstaller {
  Future<List<GalleryStatus>> galleryStatus(String machineId);

  /// [expect]: the digest of the machine's copy, null when it has none.
  Future<void> galleryInstall(
    String machineId,
    String id, {
    required String? expect,
  });

  Future<void> galleryRemove(
    String machineId,
    String id, {
    required String expect,
  });

  /// Stages [url] on the machine; nothing is installed.
  Future<ModFetch> fetch(String machineId, String url);

  /// Installs exactly what [fetched] showed: its stage, at its commit.
  Future<void> install(String machineId, ModFetch fetched);
}

class ModsRepository implements ModsBackend, ModsInstaller {
  ModsRepository({required this.feed});

  final MachineFeed feed;

  /// How long a run waits for a machine that is connecting.
  static const connectWait = Duration(seconds: 15);

  Future<T> _on<T>(
    String machineId,
    Future<T> Function(PocketdClient c) call,
  ) async {
    // Opened from a widget the app's links are often still coming back: wait for it.
    if (feed.linkStates[machineId] == LinkState.connecting) {
      await feed.links
          .map((s) => s[machineId])
          .firstWhere((s) => s != LinkState.connecting)
          .timeout(connectWait, onTimeout: () => null);
    }
    final c = feed.clientFor(machineId);
    if (c == null || feed.linkStates[machineId] != LinkState.ready) {
      throw const ModException(
        ModErrorKind.offline,
        'This machine is not reachable.',
      );
    }
    try {
      return await call(c);
    } on RpcException catch (e) {
      // A pocketd older than the app: it does not know the method.
      if (e.code == -32601) {
        throw const ModException(
          ModErrorKind.tooOld,
          "This machine's pocketd is too old for this. Reconnect to update it.",
        );
      }
      throw ModException(switch (e.data?['kind']) {
        'not_found' => ModErrorKind.notFound,
        'timeout' => ModErrorKind.timeout,
        'exit' => ModErrorKind.exit,
        'bad_json' => ModErrorKind.badJson,
        _ => ModErrorKind.other,
      }, e.message);
    }
  }

  @override
  Future<List<ModInfo>> list(String machineId) =>
      _on(machineId, (c) => c.mods());

  @override
  Future<ModOutput> run(String machineId, String name, {String? arg}) =>
      _on(machineId, (c) => c.runMod(name, arg: arg));

  @override
  Future<List<GalleryStatus>> galleryStatus(String machineId) =>
      _on(machineId, (c) => c.galleryStatus());

  @override
  Future<void> galleryInstall(
    String machineId,
    String id, {
    required String? expect,
  }) => _on(machineId, (c) => c.galleryInstall(id, expect: expect));

  @override
  Future<void> galleryRemove(
    String machineId,
    String id, {
    required String expect,
  }) => _on(machineId, (c) => c.galleryRemove(id, expect: expect));

  @override
  Future<ModFetch> fetch(String machineId, String url) =>
      _on(machineId, (c) => c.fetchMod(url));

  @override
  Future<void> install(String machineId, ModFetch fetched) =>
      _on(machineId, (c) => c.installMod(fetched.stage, fetched.commit));
}
```

- [x] 4. **Controller and app.** In `app/lib/ui/mods/mods_controller.dart` replace

```dart
    required this.machines,
    this.clock = DateTime.now,
  });

  final ModsBackend backend;
```

  with

```dart
    required this.machines,
    this.clock = DateTime.now,
    this.installer,
  });

  final ModsBackend backend;

  /// Installs gallery and git mods; null where the app offers no installing.
  final ModsInstaller? installer;
```

  In `app/lib/app.dart` replace

```dart
    mods = ModsController(
      backend: ModsRepository(feed: machines),
      prefs: prefs,
```

  with

```dart
    final modsRepository = ModsRepository(feed: machines);
    mods = ModsController(
      backend: modsRepository,
      installer: modsRepository,
      prefs: prefs,
```

  Check (all pass):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/mods_repository_test.dart test/mods_test.dart test/pocketd_client_test.dart)
```

- [x] 5. **Format and analyze.** `(cd app && dart format lib/data/wire/mods.dart lib/data/services/pocketd_client.dart lib/data/repositories/mods_repository.dart lib/ui/mods/mods_controller.dart lib/app.dart test/mods_repository_test.dart)`,
  then `(cd app && flutter analyze)` must say `No issues found!`. Never add `// ignore:`
  comments; if something is reported unused, a step above was missed.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
cd app
flutter test test/mods_repository_test.dart test/mods_test.dart test/pocketd_client_test.dart test/widget_feed_test.dart
flutter analyze
dart format --output=none --set-exit-if-changed lib/data/wire/mods.dart lib/data/services/pocketd_client.dart lib/data/repositories/mods_repository.dart lib/ui/mods/mods_controller.dart lib/app.dart test/mods_repository_test.dart
grep -q "class ModFetch" lib/data/wire/mods.dart
grep -q "enum GalleryState" lib/data/wire/mods.dart
grep -q "_call('mods.fetch', {'url': url})" lib/data/services/pocketd_client.dart
grep -q "_call('gallery.install', {'id': id, 'expect': expect})" lib/data/services/pocketd_client.dart
grep -q "abstract interface class ModsInstaller" lib/data/repositories/mods_repository.dart
grep -q "installer: modsRepository" lib/app.dart
git diff --quiet -- test
echo "plan 25a ok"
```
