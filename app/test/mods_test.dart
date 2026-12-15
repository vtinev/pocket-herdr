import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/wire/mods.dart';
import 'package:pocketdevdesk/ui/mods/blocks.dart';
import 'package:pocketdevdesk/ui/mods/gallery_page.dart';
import 'package:pocketdevdesk/ui/mods/home_strips.dart';
import 'package:pocketdevdesk/ui/mods/mod_icon.dart';
import 'package:pocketdevdesk/ui/mods/mod_page.dart';
import 'package:pocketdevdesk/ui/mods/mods_controller.dart';
import 'package:pocketdevdesk/ui/mods/mods_settings.dart';
import 'package:pocketdevdesk/ui/shell/hold_button.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/home_fakes.dart';
import 'support/mods_fakes.dart';

Future<void> show(WidgetTester tester, Widget w) async {
  await tester.pumpWidget(MaterialApp(theme: PocketTheme.current(), home: w));
  await tester.pumpAndSettle();
}

final quotas = {
  'strip': {'text': 'Claude 7-Day 82% used', 'tone': 'warn'},
  'blocks': [
    {
      'type': 'card',
      'title': 'Claude Code',
      'children': [
        {'type': 'badge', 'text': 'Max', 'tone': 'ok'},
        {
          'type': 'meter',
          'label': '7-Day',
          'value': 82,
          'max': 100,
          'note': 'Heading for 95% by reset',
        },
        {'type': 'stat', 'label': 'Credits', 'value': r'$12'},
        {'type': 'hologram', 'text': 'from the future'},
        {'type': 'button', 'label': 'Refresh', 'arg': 'refresh'},
      ],
    },
    {'type': 'text', 'text': 'Codex: signed out', 'tone': 'bad'},
  ],
};

void main() {
  testWidgets('blocks_render_and_unknown_ones_are_skipped', (tester) async {
    final out = ModOutput.fromJson(quotas);
    await show(
      tester,
      Scaffold(
        body: ModBlocks(blocks: out.blocks, onArg: (_) {}),
      ),
    );
    for (final t in [
      'Claude Code',
      'Max',
      '7-Day',
      '82%',
      'Heading for 95% by reset',
      'Credits',
      r'$12',
      'Codex: signed out',
    ]) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(find.text('from the future'), findsNothing);
    expect(out.strip?.text, 'Claude 7-Day 82% used');
  });

  testWidgets('a_card_shows_its_logo_and_a_meter_says_what_its_value_is', (
    tester,
  ) async {
    await show(
      tester,
      Scaffold(
        body: ModBlocks(
          blocks: const [
            {
              'type': 'card',
              'title': 'Claude Code',
              'logo': 'claude',
              'children': [
                {
                  'type': 'meter',
                  'label': '5-Hour',
                  'value': 7,
                  'suffix': 'used',
                },
              ],
            },
            {'type': 'card', 'title': 'Other', 'logo': 'nope', 'children': []},
          ],
          onArg: (_) {},
        ),
      ),
    );
    expect(find.text('7% used'), findsOneWidget);
    expect(
      find.byType(SvgPicture),
      findsOneWidget,
      reason: 'unknown logos show none',
    );
  });

  testWidgets('a_button_runs_collect_with_its_arg', (tester) async {
    final mods = FakeMods()..outputs['plan-quotas'] = quotas;
    await show(
      tester,
      ModPage(
        mods: mods,
        machineId: 'm1',
        machineName: 'WSL',
        mod: modInfo('plan-quotas'),
      ),
    );
    expect(mods.runs, [('m1', 'plan-quotas', null)]);
    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();
    expect(mods.runs.last, ('m1', 'plan-quotas', 'refresh'));
  });

  testWidgets('a_mod_error_stays_in_its_space', (tester) async {
    final mods = FakeMods()
      ..error = const ModException(
        ModErrorKind.timeout,
        'took longer than 30 s',
      );
    await show(
      tester,
      ModPage(
        mods: mods,
        machineId: 'm1',
        machineName: 'WSL',
        mod: modInfo('plan-quotas'),
      ),
    );
    expect(find.textContaining('took too long'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    mods
      ..error = null
      ..outputs['plan-quotas'] = quotas;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Claude Code'), findsOneWidget);
  });

  test('a_disabled_mod_never_runs', () async {
    final mods = FakeMods()
      ..mods['m1'] = [modInfo('plan-quotas')]
      ..outputs['plan-quotas'] = quotas;
    var now = DateTime(2026, 12, 9, 12);
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
      clock: () => now,
    );
    await c.load();
    await c.refreshStrips();
    expect(mods.runs, isEmpty);
    expect(c.strips, isEmpty);

    await c.setEnabled('m1', 'plan-quotas', true);
    await c.refreshStrips();
    expect(mods.runs, hasLength(1));
    expect(c.strips.single.strip.text, 'Claude 7-Day 82% used');

    // At most every five minutes, unless asked for.
    await c.refreshStrips();
    expect(mods.runs, hasLength(1));
    now = now.add(const Duration(minutes: 6));
    await c.refreshStrips();
    expect(mods.runs, hasLength(2));
  });

  test('enabled_mods_are_remembered_per_machine', () async {
    final prefs = MemoryPrefs();
    final c = ModsController(
      backend: FakeMods(),
      prefs: prefs,
      machines: () => const [],
    );
    await c.load();
    await c.setEnabled('m1', 'plan-quotas', true);
    final again = ModsController(
      backend: FakeMods(),
      prefs: prefs,
      machines: () => const [],
    );
    await again.load();
    expect(again.isEnabled('m1', 'plan-quotas'), isTrue);
    expect(again.isEnabled('m2', 'plan-quotas'), isFalse);
  });

  testWidgets('settings_list_mods_per_machine_with_switches', (tester) async {
    final mods = FakeMods()
      ..mods['m1'] = [
        modInfo('plan-quotas'),
        modInfo('broken', error: 'mod.json: expected value at line 1'),
      ];
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await show(tester, ModsSettings(controller: c));
    expect(find.text('WSL'), findsOneWidget);
    expect(find.text('Plan Quotas'), findsOneWidget);
    expect(find.textContaining('expected value'), findsOneWidget);
    await tester.tap(find.byKey(const Key('mod-m1-plan-quotas')));
    await tester.pumpAndSettle();
    expect(c.isEnabled('m1', 'plan-quotas'), isTrue);
    expect(mods.runs, isEmpty, reason: 'turning it on runs nothing by itself');
  });

  testWidgets('a_home_strip_opens_its_mod', (tester) async {
    final mods = FakeMods()
      ..mods['m1'] = [modInfo('plan-quotas')]
      ..outputs['plan-quotas'] = quotas;
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await c.setEnabled('m1', 'plan-quotas', true);
    await c.refreshStrips();
    await show(tester, Scaffold(body: HomeStrips(controller: c)));
    expect(find.text('Claude 7-Day 82% used'), findsOneWidget);
    await tester.tap(find.text('Claude 7-Day 82% used'));
    await tester.pumpAndSettle();
    expect(find.text('Claude Code'), findsOneWidget, reason: 'its page');
  });

  testWidgets('a_mod_shows_its_icon_and_the_puzzle_otherwise', (tester) async {
    expect(modIcon('gauge'), Icons.speed_rounded);
    expect(modIcon('no-such-icon'), Icons.extension_outlined);
    expect(modIcon(null), Icons.extension_outlined);

    final mods = FakeMods()
      ..mods['m1'] = [modInfo('plan-quotas', icon: 'gauge'), modInfo('plain')]
      ..outputs['plan-quotas'] = quotas;
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await show(tester, ModsSettings(controller: c));
    expect(find.byIcon(Icons.speed_rounded), findsOneWidget);
    expect(find.byIcon(Icons.extension_outlined), findsOneWidget);

    await c.setEnabled('m1', 'plan-quotas', true);
    await c.refreshStrips();
    await show(tester, Scaffold(body: HomeStrips(controller: c)));
    expect(find.byIcon(Icons.speed_rounded), findsOneWidget);
  });

  testWidgets('a_fine_home_strip_stays_quiet', (tester) async {
    final mods = FakeMods()
      ..mods['m1'] = [modInfo('plan-quotas')]
      ..outputs['plan-quotas'] = {
        ...quotas,
        'strip': {'text': 'Claude 7-Day 20% used', 'tone': 'ok'},
      };
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await c.setEnabled('m1', 'plan-quotas', true);
    await c.refreshStrips();
    await show(tester, Scaffold(body: HomeStrips(controller: c)));
    final t = tester.widget<Text>(find.text('Claude 7-Day 20% used'));
    expect(
      t.style!.color,
      Tk.textSoft,
      reason: 'only what needs the person is loud',
    );
  });

  test('a_replaced_mod_starts_off', () async {
    final mods = FakeMods()
      ..mods['m1'] = [modInfo('disk', digest: 'd1')]
      ..outputs['disk'] = quotas;
    final prefs = MemoryPrefs();
    final c = ModsController(
      backend: mods,
      prefs: prefs,
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await c.setEnabled('m1', 'disk', true, digest: 'd1');
    expect(c.isEnabled('m1', 'disk', digest: 'd1'), isTrue);
    expect(
      c.isEnabled('m1', 'disk'),
      isFalse,
      reason: 'the name alone is not it',
    );
    await c.refreshStrips(force: true);
    expect(mods.runs, hasLength(1));

    // The machine now has another version of it: nothing of it runs.
    mods.mods['m1'] = [modInfo('disk', digest: 'd2')];
    await c.refreshStrips(force: true);
    expect(mods.runs, hasLength(1));
    expect(c.strips, isEmpty);
    expect(c.isEnabled('m1', 'disk', digest: 'd2'), isFalse);

    // Turned on again, only the new one is kept, also after a restart.
    await c.setEnabled('m1', 'disk', true, digest: 'd2');
    final again = ModsController(
      backend: mods,
      prefs: prefs,
      machines: () => const [('m1', 'WSL')],
    );
    await again.load();
    expect(again.isEnabled('m1', 'disk', digest: 'd2'), isTrue);
    expect(again.isEnabled('m1', 'disk', digest: 'd1'), isFalse);
  });

  test('switching_a_mod_off_stops_its_strip_and_widget_at_once', () async {
    final mods = FakeMods()
      ..mods['m1'] = [
        modInfo('plan-quotas', places: const ['page', 'home_strip', 'widget']),
      ]
      ..outputs['plan-quotas'] = {
        ...quotas,
        'widget': {
          'type': 'rings',
          'items': [
            {'label': 'Claude', 'value': 42, 'max': 100},
          ],
        },
      };
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await c.setEnabled('m1', 'plan-quotas', true);
    await c.refreshStrips(force: true);
    expect(c.strips, hasLength(1));
    expect(c.widgets, hasLength(1));
    await c.setEnabled('m1', 'plan-quotas', false);
    expect(c.strips, isEmpty);
    expect(c.widgets, isEmpty);
    await c.refreshStrips(force: true);
    expect(mods.runs, hasLength(1), reason: 'nothing runs once it is off');
  });

  testWidgets('the_settings_switch_is_kept_per_digest', (tester) async {
    final mods = FakeMods()..mods['m1'] = [modInfo('disk', digest: 'd1')];
    final c = ModsController(
      backend: mods,
      prefs: MemoryPrefs(),
      machines: () => const [('m1', 'WSL')],
    );
    await c.load();
    await show(tester, ModsSettings(controller: c));
    await tester.tap(find.byKey(const Key('mod-m1-disk')));
    await tester.pumpAndSettle();
    expect(c.isEnabled('m1', 'disk', digest: 'd1'), isTrue);
    expect(c.isEnabled('m1', 'disk'), isFalse);
  });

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
      find.text('Writes ~/.config/pocketdevdesk/mods/disk'),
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
}
