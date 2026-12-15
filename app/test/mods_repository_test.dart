import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/repositories/mods_repository.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/wire/mods.dart';

import 'support/home_fakes.dart';

void main() {
  FakeFeed feed(LinkState state) {
    final f = FakeFeed();
    f.add('m1', state: state).handlers['mods.run'] = (_) => {
      'blocks': {
        'strip': {'text': 'ok', 'tone': 'ok'},
      },
    };
    return f;
  }

  test('a_run_while_the_machine_reconnects_waits_for_it', () async {
    // A widget tap opens the app with its links closed: the mod page runs at once.
    final f = feed(LinkState.connecting);
    final run = ModsRepository(feed: f).run('m1', 'quota');
    await pumpEventQueue();
    f.setState('m1', LinkState.ready);
    expect((await run).strip?.text, 'ok');
  });

  test('a_machine_that_fails_to_connect_still_says_so', () async {
    final f = feed(LinkState.connecting);
    final run = ModsRepository(feed: f).run('m1', 'quota');
    await pumpEventQueue();
    f.setState('m1', LinkState.closed);
    await expectLater(
      run,
      throwsA(
        isA<ModException>().having((e) => e.kind, 'kind', ModErrorKind.offline),
      ),
    );
  });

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
}
