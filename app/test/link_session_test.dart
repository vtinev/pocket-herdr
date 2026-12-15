import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/models/machine_profile.dart';
import 'package:pocket_herdr/data/services/installer.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/services/link_session.dart';

import 'support/fakes.dart';

final asset = Uint8List.fromList([1, 2, 3, 4]);

Future<LinkSession> establish(
  FakeHost host, {
  String version = '0.1.0',
  String session = 'default',
  MachineBackend backend = MachineBackend.hc,
}) {
  final installer = Installer(
    sums: {'pocketd-x86_64-linux': 'sha-of-4', 'pocketd-aarch64-linux': 'zzz'},
  );
  return LinkSession.establish(
    host: host,
    installer: installer,
    loadAsset: (name) async => asset,
    version: version,
    session: session,
    backend: backend,
  );
}

Future<LinkError> failure(Future<Object?> f) async {
  try {
    await f;
  } on LinkError catch (e) {
    return e;
  }
  fail('expected a LinkError');
}

void main() {
  test('installs pocketd when the machine has none, then says hello', () async {
    final host = FakeHost();
    final session = await establish(host);
    expect(host.uploads, hasLength(1));
    expect(host.uploads.single.$2, asset);
    expect(host.commands.any((c) => c.contains('serve')), isTrue);
    expect(session.hello['hc_version'], '0.1.23');
    expect(host.channel.written.first['params'], {'app_version': '0.1.0'});
  });

  test('starts the helper on the machine\'s herdr-core session', () async {
    final host = FakeHost();
    await establish(host, session: 'dev');
    expect(host.commands.last, endsWith('serve --session dev'));
  });

  test('starts the helper with the chosen backend', () async {
    final host = FakeHost();
    await establish(host, backend: MachineBackend.both);
    expect(host.commands.last, endsWith('serve --backend both'));
  });

  test('does not upload when the installed pocketd is current', () async {
    final host = FakeHost(installedSha: 'sha-of-4');
    await establish(host);
    expect(host.uploads, isEmpty);
  });

  test('classifies_missing_hc', () async {
    final e = await failure(establish(FakeHost(hasHc: false)));
    expect(e.kind, LinkFailure.hcMissing);
  });

  test('classifies_hc_not_running', () async {
    final host = FakeHost(
      helloReply: {
        'error': {
          'code': -32030,
          'message': 'down',
          'data': {'socket': '/run/user/1000/herdr-core/default.sock'},
        },
      },
    );
    final e = await failure(establish(host));
    expect(e.kind, LinkFailure.hcNotRunning);
    expect(e.detail, contains('default.sock'));
  });

  test('classifies a version mismatch', () async {
    final host = FakeHost(
      helloReply: {
        'error': {
          'code': -32010,
          'message': 'mismatch',
          'data': {'pocketd_version': '0.0.9'},
        },
      },
    );
    final e = await failure(establish(host));
    expect(e.kind, LinkFailure.versionMismatch);
    expect(e.detail, contains('0.0.9'));
  });

  test('classifies an architecture with no binary', () async {
    final e = await failure(establish(FakeHost(uname: 'riscv64')));
    expect(e.kind, LinkFailure.unsupportedArch);
  });

  test(
    'an upload that does not verify is an install failure, never run',
    () async {
      final host = FakeHost()..shaOf = (_) => 'corrupted';
      final e = await failure(establish(host));
      expect(e.kind, LinkFailure.installFailed);
      expect(host.commands.any((c) => c.contains('serve')), isFalse);
    },
  );
}
