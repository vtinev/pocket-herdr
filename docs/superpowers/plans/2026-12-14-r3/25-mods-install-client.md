# 25. The app's typed calls for the gallery and for installing from git

**Scope:** `app/lib/data/wire/mods.dart`, `app/lib/data/services/pocketd_client.dart`,
`app/lib/data/repositories/mods_repository.dart`, `app/lib/ui/mods/mods_controller.dart`,
`app/lib/app.dart`, `app/test/mods_repository_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §B5, first bullet (the data half:
typed results for the gallery and for fetch and install). The screens are plans 26 and 27.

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

- [ ] 1. **Add the failing tests.** At the end of `main()` in `app/test/mods_repository_test.dart`
  (before its last closing `}`), after the test `a_machine_that_fails_to_connect_still_says_so`,
  add (the file already imports `mods_repository.dart`, `link.dart`, `mods.dart` and
  `support/home_fakes.dart`):

```dart
  final fetched = {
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
  };

  test('fetch_then_install_sends_the_stage_and_commit_it_showed', () async {
    final f = FakeFeed();
    final link = f.add('m1');
    link.handlers['mods.fetch'] = (_) => fetched;
    link.handlers['mods.install'] = (_) => {'name': 'disk', 'digest': 'd1'};
    final repo = ModsRepository(feed: f);
    final got = await repo.fetch('m1', 'https://example.com/me/disk');
    expect(got.name, 'disk');
    expect(got.title, 'Disk');
    expect(got.commit, 'c' * 40);
    expect(got.argvLine, 'python3 ./collect.py');
    expect(got.files.map((x) => (x.path, x.size)), [
      ('collect.py', 120),
      ('mod.json', 80),
    ]);
    expect(got.replaces, isNull);
    await repo.install('m1', got);
    expect(link.calls.map((c) => c.$1), ['mods.fetch', 'mods.install']);
    expect(link.calls[0].$2, {'url': 'https://example.com/me/disk'});
    expect(link.calls[1].$2, {'stage': '0123456789abcdef', 'commit': 'c' * 40});
  });

  test('an_update_says_the_old_commit_and_the_changed_files', () {
    final got = ModFetch.fromJson({
      ...fetched,
      'argv': ['sh', '-c', 'echo "hi" there', ''],
      'replaces': {
        'commit': 'b' * 40,
        'changed': ['collect.py'],
      },
    });
    expect(got.replaces!.commit, 'b' * 40);
    expect(got.replaces!.changed, ['collect.py']);
    expect(got.argvLine, r'sh -c "echo \"hi\" there" ""');
  });

  test('an_install_whose_commit_moved_is_refused_with_the_reason', () async {
    final f = FakeFeed();
    final link = f.add('m1');
    link.handlers['mods.install'] = (_) => throw const RpcException(
      -32061,
      'the repository is not at the commit you saw; fetch it again',
      {'kind': 'changed'},
    );
    await expectLater(
      ModsRepository(feed: f).install('m1', ModFetch.fromJson(fetched)),
      throwsA(
        isA<ModException>()
            .having((e) => e.kind, 'kind', ModErrorKind.other)
            .having((e) => e.describe, 'describe', contains('fetch it again')),
      ),
    );
  });

  test(
    'gallery_install_update_and_remove_send_the_digest_they_expect',
    () async {
      final f = FakeFeed();
      final link = f.add('m1');
      link.handlers['gallery.status'] = (_) => {
        'mods': [
          {
            'id': 'disk',
            'version': '1.0.0',
            'installed': null,
            'state': 'absent',
            'digest': null,
          },
          {
            'id': 'git-work',
            'version': '1.1.0',
            'installed': '1.0.0',
            'state': 'managed',
            'digest': 'd-git',
          },
          {
            'id': 'odd',
            'version': '1.0.0',
            'installed': '1.0.0',
            'state': 'from-the-future',
            'digest': 'x',
          },
        ],
      };
      link.handlers['gallery.install'] = (_) => <String, Object?>{};
      link.handlers['gallery.remove'] = (_) => <String, Object?>{};
      final repo = ModsRepository(feed: f);
      final s = await repo.galleryStatus('m1');
      expect(s.map((m) => (m.id, m.state, m.installed, m.digest)), [
        ('disk', GalleryState.absent, null, null),
        ('git-work', GalleryState.managed, '1.0.0', 'd-git'),
        ('odd', GalleryState.unmanaged, '1.0.0', 'x'),
      ]);
      await repo.galleryInstall('m1', 'disk', expect: null);
      await repo.galleryInstall('m1', 'git-work', expect: 'd-git');
      await repo.galleryRemove('m1', 'git-work', expect: 'd-git');
      final sent = link.calls.skip(1).toList();
      expect(sent.map((c) => c.$1), [
        'gallery.install',
        'gallery.install',
        'gallery.remove',
      ]);
      expect(sent[0].$2, {'id': 'disk', 'expect': null});
      expect(sent[1].$2, {'id': 'git-work', 'expect': 'd-git'});
      expect(sent[2].$2, {'id': 'git-work', 'expect': 'd-git'});
    },
  );

  test('a_pocketd_without_the_call_is_too_old', () async {
    final f = FakeFeed();
    f.add('m1').handlers['gallery.status'] = (_) =>
        throw const RpcException(-32601, 'method not found');
    await expectLater(
      ModsRepository(feed: f).galleryStatus('m1'),
      throwsA(
        isA<ModException>().having((e) => e.kind, 'kind', ModErrorKind.tooOld),
      ),
    );
  });

  test('nothing_is_fetched_or_installed_while_the_machine_is_stale', () async {
    final f = FakeFeed();
    final link = f.add('m1', state: LinkState.attention);
    final repo = ModsRepository(feed: f);
    for (final call in [
      () => repo.fetch('m1', 'https://example.com/me/disk'),
      () => repo.install('m1', ModFetch.fromJson(fetched)),
      () => repo.galleryInstall('m1', 'disk', expect: null),
    ]) {
      await expectLater(
        call(),
        throwsA(
          isA<ModException>().having(
            (e) => e.kind,
            'kind',
            ModErrorKind.offline,
          ),
        ),
      );
    }
    expect(link.calls.where((c) => c.$1 != 'agents.subscribe'), isEmpty);
  });

  test('the_gallery_catalogue_reads_its_fields_and_skips_bad_entries', () {
    final list = GalleryEntry.listFromJson({
      'mods': [
        {
          'about': 'How full the disks are.',
          'digest': 'sha256:d1',
          'icon': 'disk',
          'id': 'disk',
          'needs': ['python3'],
          'places': ['page', 'home_strip', 'widget'],
          'title': 'Disk',
          'version': '1.0.0',
        },
        {'title': 'no id'},
        'junk',
        {'id': 'bare'},
      ],
    });
    expect(
      list.map((e) => (e.id, e.title, e.version, e.about, e.needs.join(','))),
      [
        ('disk', 'Disk', '1.0.0', 'How full the disks are.', 'python3'),
        ('bare', 'bare', '', '', ''),
      ],
    );
    expect(list.first.digest, 'sha256:d1');
    expect(GalleryEntry.listFromJson('nonsense'), isEmpty);
  });
```

  Check (must FAIL to compile, e.g. `Undefined name 'ModFetch'`):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/mods_repository_test.dart 2>&1 | grep -q "Some tests failed\|Error:" && echo "fails as expected")
```

- [ ] 2. **Wire types.** In `app/lib/data/wire/mods.dart`, directly above the line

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

- [ ] 3. **Client.** In `app/lib/data/services/pocketd_client.dart`, directly above the line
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

- [ ] 4. **Repository.** Replace the whole content of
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

- [ ] 5. **Controller and app.** In `app/lib/ui/mods/mods_controller.dart` replace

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

- [ ] 6. **Format and analyze.** `(cd app && dart format lib/data/wire/mods.dart lib/data/services/pocketd_client.dart lib/data/repositories/mods_repository.dart lib/ui/mods/mods_controller.dart lib/app.dart test/mods_repository_test.dart)`,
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
echo "plan 25 ok"
```
