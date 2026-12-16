import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('release_manifest_declares_internet', () {
    // Flutter only adds INTERNET to the debug and profile manifests. Without it in main, a
    // release APK cannot open any socket: every connect fails with errno 1 (EPERM).
    final main = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(main, contains('android.permission.INTERNET'));
  });

  test('the_app_can_hand_its_update_to_the_installer', () {
    final main = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(main, contains('android.permission.REQUEST_INSTALL_PACKAGES'));
    expect(main, contains('.UpdateFileProvider'));
    expect(main, contains('android:exported="false"'));
  });

  test('a_preview_needs_no_cleartext_and_can_use_a_custom_tab', () {
    // Chrome loads the preview from the phone's own 127.0.0.1, a secure origin: the app
    // never loads http itself, so nothing may relax cleartext rules.
    final main = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(main, isNot(contains('usesCleartextTraffic')));
    expect(main, isNot(contains('networkSecurityConfig')));
    final xml = Directory('android/app/src/main/res/xml');
    final names = xml.existsSync()
        ? [for (final f in xml.listSync()) f.uri.pathSegments.last]
        : <String>[];
    expect(names.where((n) => n.contains('network_security')), isEmpty);
    // Without this query, supportsLaunchMode(inAppBrowserView) is false on Android 11+.
    expect(
      main,
      contains('android.support.customtabs.action.CustomTabsService'),
    );
  });

  test('the_app_is_named_PocketDev_and_keeps_no_old_id', () {
    final main = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(main, contains('android:label="PocketDev"'));
    // Built in two parts so this file does not carry the old name itself.
    final old =
        'pocket'
        'herdr';
    expect(main, isNot(contains(old)));
    expect(gradle, isNot(contains(old)));
  });

  test('the_app_takes_shares_of_any_kind', () {
    final main = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final filters = RegExp(
      r'<intent-filter>.*?</intent-filter>',
      dotAll: true,
    ).allMatches(main).map((m) => m.group(0)!).toList();
    for (final action in ['SEND', 'SEND_MULTIPLE']) {
      final own = filters
          .where((f) => f.contains('"android.intent.action.$action"'))
          .toList();
      expect(own, hasLength(1), reason: action);
      expect(own.single, contains('android.intent.category.DEFAULT'));
      expect(own.single, contains('android:mimeType="*/*"'));
    }
  });
}
