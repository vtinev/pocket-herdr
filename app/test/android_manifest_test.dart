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
    final main = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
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
}
