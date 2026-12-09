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
}
