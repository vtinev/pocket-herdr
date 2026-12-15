# 25b. The app's typed calls for the gallery and for installing from git (the tests)

**Scope:** `app/test/mods_repository_test.dart` only. Do not touch anything else (never `lib/`:
plan 25a wrote the code). Do not commit.

Plan 25a wrote the code; this plan adds the tests that prove the rules in
`25a-mods-install-client-code.md` (section "Behaviour (rules)").

**Prerequisites:** plan 25a done. Proof (must print `ok`):

```sh
grep -q "abstract interface class ModsInstaller" app/lib/data/repositories/mods_repository.dart && echo ok
```

## Steps

Copy the block exactly: every test, in this order, nothing added.

- [x] 1. **Add the tests.** At the end of `main()` in `app/test/mods_repository_test.dart`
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

- [x] 2. **Run them.** All must pass:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/mods_repository_test.dart)
```

  The code is already right (plan 25a). If a test fails, compare it with the block above
  character by character. Never change `lib/`, never loosen an expectation. If it still fails,
  stop and say which test and why.

- [x] 3. **Format and analyze.** `(cd app && dart format test/mods_repository_test.dart)`, then
  `(cd app && flutter analyze)` must say `No issues found!`. Never add `// ignore:` comments.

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
grep -q "ModFetch" test/mods_repository_test.dart
echo "plan 25b ok"
```
