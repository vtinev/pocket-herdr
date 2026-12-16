import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/models/machine_profile.dart';
import 'package:pocketdevdesk/data/services/backends_found.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/services/ssh_link.dart';

/// Stands in for the SSH worker: sends the `failed` message given as its extra.
Future<void> _failingWorker(List<Object?> init) async {
  final toMain = init[0]! as SendPort;
  final failed = init[4]! as List<Object?>;
  final inbox = ReceivePort();
  toMain.send(['port', inbox.sendPort]);
  toMain.send(failed);
  inbox.listen((Object? m) {
    if ((m! as List<Object?>)[0] == 'close') {
      inbox.close();
      Isolate.exit();
    }
  });
}

/// Stands in for the SSH worker: sends each message of its extra, in order.
Future<void> _scriptWorker(List<Object?> init) async {
  final toMain = init[0]! as SendPort;
  final script = init[4]! as List<Object?>;
  final inbox = ReceivePort();
  toMain.send(['port', inbox.sendPort]);
  for (final m in script) {
    toMain.send(m);
  }
  inbox.listen((Object? m) {
    if ((m! as List<Object?>)[0] == 'close') {
      inbox.close();
      Isolate.exit();
    }
  });
}

/// Stands in for the SSH worker: asks for an asset and fails with what it heard back.
Future<void> _assetWorker(List<Object?> init) async {
  final toMain = init[0]! as SendPort;
  final inbox = ReceivePort();
  toMain.send(['port', inbox.sendPort]);
  toMain.send(['asset', 'pocketd-linux-x86_64']);
  inbox.listen((Object? m) {
    final msg = m! as List<Object?>;
    if (msg[0] == 'close') {
      inbox.close();
      Isolate.exit();
    }
    toMain.send(['failed', 'unreachable', '${msg[0]}: ${msg[2]}', null, false]);
  });
}

Future<LinkError> _connectWith(List<Object?> failed) async {
  final link = SshLink(
    version: '0.1.1',
    sumsText: '',
    loadAsset: (_) async => Uint8List(0),
    worker: _failingWorker,
    workerExtra: failed,
  );
  try {
    await link.connect(
      const MachineProfile(
        id: 'm1',
        name: 'm',
        host: 'h',
        user: 'u',
        auth: PasswordAuth('p'),
      ),
    );
    fail('connect should have failed');
  } on LinkError catch (e) {
    return e;
  } finally {
    await link.close();
  }
}

void main() {
  test(
    'a_changed_jump_host_key_reaches_the_app_with_the_presented_key',
    () async {
      final e = await _connectWith([
        'failed',
        'hostKeyChanged',
        'the jump host presented a different host key',
        'ssh-ed25519:bb',
        true,
      ]);
      expect(e.kind, LinkFailure.hostKeyChanged);
      expect(e.detail, 'the jump host presented a different host key');
      expect(e.presentedKey, 'ssh-ed25519:bb');
      expect(e.jump, isTrue);
    },
    timeout: const Timeout(Duration(seconds: 10)),
  );

  test(
    'a_changed_machine_key_reaches_the_app_with_the_presented_key',
    () async {
      final e = await _connectWith([
        'failed',
        'hostKeyChanged',
        'the machine presented a different host key',
        'ssh-ed25519:cc',
        false,
      ]);
      expect(e.presentedKey, 'ssh-ed25519:cc');
      expect(e.jump, isFalse);
    },
    timeout: const Timeout(Duration(seconds: 10)),
  );

  test('other_failures_carry_no_key', () async {
    final e = await _connectWith([
      'failed',
      'unreachable',
      'h:22: refused',
      null,
      false,
    ]);
    expect(e.kind, LinkFailure.unreachable);
    expect(e.presentedKey, isNull);
    expect(e.jump, isFalse);
  }, timeout: const Timeout(Duration(seconds: 10)));

  test(
    'what_the_machine_has_reaches_the_app_also_when_the_link_then_fails',
    () async {
      const found = BackendsFound(tmuxInstalled: true, tmuxVersion: '3.5a');
      final link = SshLink(
        version: '0.1.1',
        sumsText: '',
        loadAsset: (_) async => Uint8List(0),
        worker: _scriptWorker,
        workerExtra: [
          ['found', found],
          [
            'failed',
            'hcMissing',
            'herdr-core (hc) is not installed',
            null,
            false,
          ],
        ],
      );
      expect(link.found, isNull);
      await expectLater(
        link.connect(
          const MachineProfile(
            id: 'm1',
            name: 'm',
            host: 'h',
            user: 'u',
            auth: PasswordAuth('p'),
          ),
        ),
        throwsA(
          isA<LinkError>().having((e) => e.kind, 'kind', LinkFailure.hcMissing),
        ),
      );
      expect(link.found, found);
      await link.close();
    },
    timeout: const Timeout(Duration(seconds: 10)),
  );

  test('the_hello_answer_reaches_the_app', () async {
    final link = SshLink(
      version: '0.1.1',
      sumsText: '',
      loadAsset: (_) async => Uint8List(0),
      worker: _scriptWorker,
      workerExtra: [
        [
          'hello',
          {'pocketd_version': '0.1.1', 'backend': 'tmux', 'launch': 'tmux'},
        ],
        ['ready'],
      ],
    );
    expect(link.hello, isNull);
    await link.connect(
      const MachineProfile(
        id: 'm1',
        name: 'm',
        host: 'h',
        user: 'u',
        auth: PasswordAuth('p'),
      ),
    );
    expect(link.hello?['launch'], 'tmux');
    await link.close();
  }, timeout: const Timeout(Duration(seconds: 10)));

  test('an_asset_that_cannot_be_read_fails_the_connect', () async {
    final link = SshLink(
      version: '0.1.1',
      sumsText: '',
      loadAsset: (_) => Future.error(StateError('not bundled')),
      worker: _assetWorker,
    );
    await expectLater(
      link.connect(
        const MachineProfile(
          id: 'm1',
          name: 'm',
          host: 'h',
          user: 'u',
          auth: PasswordAuth('p'),
        ),
      ),
      throwsA(
        isA<LinkError>().having(
          (e) => e.detail,
          'detail',
          contains('asset.failed'),
        ),
      ),
    );
    await link.close();
  }, timeout: const Timeout(Duration(seconds: 10)));
}
