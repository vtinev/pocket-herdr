import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';
import 'package:pocket_herdr/ui/update/update_tile.dart';
import 'package:pocket_herdr/data/services/update_check.dart';

import 'support/home_fakes.dart';

class FakeReleases implements ReleaseSource {
  Release? latestRelease;
  Object? error;
  int calls = 0;

  @override
  Future<Release> latest() async {
    calls++;
    if (error != null) throw error!;
    return latestRelease!;
  }
}

Release rel(String tag) => Release(
  version: tag.replaceFirst('v', ''),
  apkUrl: 'https://example.invalid/pocket-herdr-$tag.apk',
  pageUrl: 'https://example.invalid/$tag',
);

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

  testWidgets('a_newer_release_can_be_downloaded_from_settings', (
    tester,
  ) async {
    releases.latestRelease = rel('v0.1.2');
    await c.check(force: true);
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: UpdateTile(checker: c, open: (u) async => opened = u),
        ),
      ),
    );
    expect(find.text('Version 0.1.2 is out'), findsOneWidget);
    await tester.tap(find.text('Download'));
    expect(opened, 'https://example.invalid/pocket-herdr-v0.1.2.apk');
  });
}
