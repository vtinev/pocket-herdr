import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/models/machine_profile.dart';
import 'package:pocketdevdesk/data/services/backends_found.dart';
import 'package:pocketdevdesk/data/services/installer.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/services/link_session.dart';

import 'support/fakes.dart';

final asset = Uint8List.fromList([1, 2, 3, 4]);

Future<LinkSession> establish(
  FakeHost host, {
  String version = '0.1.0',
  String session = 'default',
  MachineBackend backend = MachineBackend.hc,
  void Function(BackendsFound found)? onFound,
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
    onFound: onFound,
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

  group('backends', () {
    test('parse_reads_each_field_and_proposes_what_is_installed', () {
      const line =
          '{"hc":{"installed":true,"running":false},'
          '"tmux":{"installed":true,"server":true,"version":"3.5a"}}';
      final f = BackendsFound.parse('$line\n');
      expect(f.hcInstalled, isTrue);
      expect(f.hcRunning, isFalse);
      expect(f.tmuxInstalled, isTrue);
      expect(f.tmuxServer, isTrue);
      expect(f.tmuxVersion, '3.5a');
      expect(f.proposal, MachineBackend.both);
      expect(
        const BackendsFound(hcInstalled: true, hcRunning: true).proposal,
        MachineBackend.hc,
      );
      expect(
        const BackendsFound(tmuxInstalled: true).proposal,
        MachineBackend.tmux,
      );
      expect(BackendsFound.none.proposal, isNull);
    });

    test('parse_treats_anything_unreadable_as_nothing_found', () {
      for (final bad in [
        '',
        'not json',
        '[1,2]',
        '{"hc":true,"tmux":"yes"}',
        '{"hc":{"installed":"true"},"tmux":{"installed":1}}',
        '{"hc":{"installed":true',
      ]) {
        expect(BackendsFound.parse(bad), BackendsFound.none, reason: bad);
      }
      expect(
        BackendsFound.parse('{"tmux":{"installed":true,"version":3}}'),
        const BackendsFound(tmuxInstalled: true),
      );
    });

    test('detection_runs_after_the_install_step', () async {
      final host = FakeHost(hasTmux: true);
      final session = await establish(host);
      final upload = host.commands.indexWhere((c) => c.contains('cat >'));
      final detect = host.commands.indexWhere((c) => c.endsWith(' backends'));
      expect(upload, greaterThanOrEqualTo(0));
      expect(detect, greaterThan(upload));
      expect(host.commands.any((c) => c.contains('command -v hc')), isFalse);
      expect(
        session.found,
        const BackendsFound(
          hcInstalled: true,
          hcRunning: true,
          tmuxInstalled: true,
          tmuxVersion: '3.5a',
        ),
      );
    });

    test('herdr_core_alone', () async {
      final seen = <BackendsFound>[];
      final session = await establish(FakeHost(), onFound: seen.add);
      expect(session.found.proposal, MachineBackend.hc);
      expect(seen, [session.found]);
      final e = await failure(
        establish(FakeHost(), backend: MachineBackend.tmux),
      );
      expect(e.kind, LinkFailure.tmuxMissing);
    });

    test('tmux_alone', () async {
      final host = FakeHost(hasHc: false, hasTmux: true);
      final session = await establish(host, backend: MachineBackend.tmux);
      expect(session.found.proposal, MachineBackend.tmux);
      expect(host.commands.last, endsWith('serve --backend tmux'));

      final seen = <BackendsFound>[];
      final e = await failure(
        establish(FakeHost(hasHc: false, hasTmux: true), onFound: seen.add),
      );
      expect(e.kind, LinkFailure.hcMissing);
      expect(seen.single.proposal, MachineBackend.tmux);
    });

    test('both', () async {
      final host = FakeHost(hasTmux: true);
      final session = await establish(host, backend: MachineBackend.both);
      expect(session.found.proposal, MachineBackend.both);
      final half = FakeHost(hasHc: false, hasTmux: true);
      await establish(half, backend: MachineBackend.both);
      expect(half.commands.last, endsWith('serve --backend both'));
    });

    test('ovchar_needs_neither_herdr_core_nor_tmux', () async {
      final host = FakeHost(hasHc: false);
      final session = await establish(host, backend: MachineBackend.ovchar);
      expect(session.found.proposal, isNull);
      expect(host.commands.last, endsWith('serve --backend ovchar'));
    });

    test('neither', () async {
      for (final b in MachineBackend.values.where(
        (b) => b != MachineBackend.ovchar,
      )) {
        final host = FakeHost(hasHc: false);
        final seen = <BackendsFound>[];
        final e = await failure(establish(host, backend: b, onFound: seen.add));
        expect(
          e.kind,
          b == MachineBackend.tmux
              ? LinkFailure.tmuxMissing
              : LinkFailure.hcMissing,
          reason: '$b',
        );
        expect(seen.single.proposal, isNull);
        expect(host.commands.any((c) => c.contains('serve')), isFalse);
      }
    });

    test('malformed_detection_output_is_nothing_found', () async {
      for (final host in [
        FakeHost(backendsOutput: 'Segmentation fault'),
        FakeHost()..backendsExit = 127,
      ]) {
        final seen = <BackendsFound>[];
        final e = await failure(establish(host, onFound: seen.add));
        expect(e.kind, LinkFailure.hcMissing);
        expect(seen, [BackendsFound.none]);
        expect(host.commands.any((c) => c.contains('serve')), isFalse);
      }
    });
  });
}
