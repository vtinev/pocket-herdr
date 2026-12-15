import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/app_info.dart';

void main() {
  test('app_version_matches_pubspec', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final v = RegExp(
      r'^version:\s*(\d+\.\d+\.\d+)(\+\d+)?\s*$',
      multiLine: true,
    ).firstMatch(pubspec)!.group(1);
    expect(appVersion, v);
  });

  test('app_version_matches_the_bundled_pocketd_workspace', () {
    final cargo = File('../pocketd/Cargo.toml').readAsStringSync();
    final v = RegExp(
      r'^version\s*=\s*"(\d+\.\d+\.\d+)"',
      multiLine: true,
    ).firstMatch(cargo)!.group(1);
    expect(
      appVersion,
      v,
      reason: 'the app installs the pocketd it ships, and asks for exactly this version',
    );
  });
}
