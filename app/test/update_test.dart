import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/services/update_installer.dart';
import 'package:pocketdevdesk/ui/update/whats_new.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';
import 'package:pocketdevdesk/ui/update/update_tile.dart';
import 'package:pocketdevdesk/data/services/update_check.dart';

import 'support/home_fakes.dart';

class FakeReleases implements ReleaseSource {
  Release? latestRelease;
  Object? error;
  int calls = 0;

  final asked = <String>[];

  @override
  Future<Release> latest() async {
    calls++;
    if (error != null) throw error!;
    return latestRelease!;
  }

  @override
  Future<Release> forVersion(String version) async {
    asked.add(version);
    if (error != null) throw error!;
    return rel('v$version');
  }
}

const notes = '''
## [0.5.0](https://github.com/vtinev/pocketdevdesk/compare/v0.4.0...v0.5.0) (2026-12-11)


### Features

* **update:** the app updates itself ([abc1234](https://github.com/vtinev/pocketdevdesk/commit/abc1234def))
* **theme:** nord, gruvbox and catppuccin ([4a3540f](https://github.com/x/y/commit/4a3540f))


### Fixes

* **home:** card answer buttons keep the app's font ([0b38467](https://github.com/x/y/commit/0b38467))


### Documentation

* a new readme ([1111111](https://github.com/x/y/commit/1111111))
''';

Release rel(String tag) => Release(
  version: tag.replaceFirst('v', ''),
  apkUrl: 'https://example.invalid/pocketdevdesk-$tag.apk',
  sumsUrl: 'https://example.invalid/SHA256SUMS',
  pageUrl: 'https://example.invalid/$tag',
  notes: notes,
);

class FakeUpdater implements Updater {
  Object? error;
  bool allowed = true;
  final installed = <String>[];

  @override
  Future<String> download(
    Uri apk,
    Uri sums, {
    required void Function(double) progress,
  }) async {
    progress(0.5);
    if (error != null) throw error!;
    return '/cache/updates/${apk.pathSegments.last}';
  }

  @override
  Future<bool> install(String path) async {
    installed.add(path);
    return allowed;
  }
}

void main() {
  late FakeReleases releases;
  late DateTime now;
  late UpdateChecker c;
  setUp(() {
    releases = FakeReleases();
    now = DateTime(2026, 12, 9, 12);
    c = UpdateChecker(
      source: releases,
      prefs: MemoryPrefs(),
      current: '0.1.1',
      clock: () => now,
    );
  });

  test('newer_release_is_offered', () async {
    releases.latestRelease = rel('v0.1.10');
    await c.check(force: true);
    expect(c.available?.version, '0.1.10', reason: 'numbers, not text');
  });

  test('same_or_older_is_quiet', () async {
    releases.latestRelease = rel('v0.1.1');
    await c.check(force: true);
    expect(c.available, isNull);
    expect(c.failed, isNull);
    releases.latestRelease = rel('v0.0.9');
    await c.check(force: true);
    expect(c.available, isNull);
  });

  test('checks_at_most_daily', () async {
    releases.latestRelease = rel('v0.1.1');
    await c.check();
    await c.check();
    expect(releases.calls, 1);
    now = now.add(const Duration(hours: 25));
    await c.check();
    expect(releases.calls, 2);
    await c.check(force: true);
    expect(releases.calls, 3, reason: 'the person asked');
  });

  test('a_failed_check_says_so_once', () async {
    releases.error = Exception('rate limited');
    var notified = 0;
    c.addListener(() => notified++);
    await c.check(force: true);
    expect(c.failed, isNotNull);
    expect(c.available, isNull);
    final before = notified;
    await c.check();
    expect(releases.calls, 1, reason: 'a failure waits a day too');
    expect(notified, before);
  });

  Future<(FakeUpdater, List<String>)> settings(WidgetTester tester) async {
    releases.latestRelease = rel('v0.1.2');
    await c.check(force: true);
    final updater = FakeUpdater();
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: UpdateTile(
            checker: c,
            updater: updater,
            open: (u) async => opened.add(u),
          ),
        ),
      ),
    );
    expect(find.text('Version 0.1.2 is out'), findsOneWidget);
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    return (updater, opened);
  }

  testWidgets('a_newer_release_shows_whats_new_and_installs_in_the_app', (
    tester,
  ) async {
    final (updater, opened) = await settings(tester);
    expect(find.text("What's new in 0.1.2"), findsOneWidget);
    expect(find.text('The app updates itself'), findsOneWidget);
    expect(find.text('Fixed'), findsOneWidget);
    await tester.tap(find.text('Update now'));
    await tester.pumpAndSettle();
    expect(updater.installed, ['/cache/updates/pocketdevdesk-v0.1.2.apk']);
    expect(find.text('Confirm the update in the Android dialog.'), findsOne);
    expect(opened, isEmpty, reason: 'no browser needed');
  });

  testWidgets('installs_not_allowed_yet_say_what_to_do', (tester) async {
    final (updater, _) = await settings(tester);
    updater.allowed = false;
    await tester.tap(find.text('Update now'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Allow installs from PocketDevDesk'), findsOne);
  });

  testWidgets('a_failed_download_says_why_and_offers_the_browser', (
    tester,
  ) async {
    final (updater, opened) = await settings(tester);
    updater.error = const UpdateException('GitHub answered 502.');
    await tester.tap(find.text('Update now'));
    await tester.pumpAndSettle();
    expect(find.text('GitHub answered 502.'), findsOneWidget);
    expect(updater.installed, isEmpty);
    expect(find.text('Try again'), findsOneWidget);
    await tester.tap(find.text('Download in the browser'));
    expect(opened, ['https://example.invalid/pocketdevdesk-v0.1.2.apk']);
  });

  test('notes_keep_what_people_notice_without_links_or_scopes', () {
    final s = parseNotes(notes);
    expect(s.map((x) => x.title), ['New', 'Fixed']);
    expect(s.first.items, [
      'The app updates itself',
      'Nord, gruvbox and catppuccin',
    ]);
    expect(s.last.items, ["Card answer buttons keep the app's font"]);
  });

  test('whats_new_shows_once_after_an_update_and_never_on_first_install', () {
    return () async {
      final prefs = MemoryPrefs();
      UpdateChecker at(String v) =>
          UpdateChecker(source: releases, prefs: prefs, current: v);
      expect(await at('0.4.0').whatsNew(), isNull, reason: 'first install');
      expect(await at('0.4.0').whatsNew(), isNull);
      final r = await at('0.5.0').whatsNew();
      expect(r?.version, '0.5.0');
      expect(releases.asked, ['0.5.0']);
      expect(await at('0.5.0').whatsNew(), isNull, reason: 'once');
    }();
  });

  test('whats_new_tries_again_after_a_failed_lookup', () async {
    final prefs = MemoryPrefs();
    UpdateChecker at(String v) =>
        UpdateChecker(source: releases, prefs: prefs, current: v);
    await at('0.4.0').whatsNew();
    releases.error = Exception('offline');
    expect(await at('0.5.0').whatsNew(), isNull);
    releases.error = null;
    expect((await at('0.5.0').whatsNew())?.version, '0.5.0');
  });

  testWidgets('whats_new_sheet_lists_the_notes', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showWhatsNew(context, rel('v0.5.0')),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text("What's new in 0.5.0"), findsOneWidget);
    expect(find.text('Nord, gruvbox and catppuccin'), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text("What's new in 0.5.0"), findsNothing);
  });
}
