import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/models/machine_profile.dart';
import 'package:pocketdevdesk/data/services/installer.dart';

void main() {
  final installer = Installer(
    sums: {'pocketd-x86_64-linux': 'aaa', 'pocketd-aarch64-linux': 'bbb'},
  );

  test('maps_uname_to_assets', () {
    InstallStep plan(String m) =>
        installer.plan(unameM: m, remoteSha: null, version: '0.1.0');
    expect(plan('x86_64'), const InstallStep.upload('pocketd-x86_64-linux'));
    expect(plan('amd64'), const InstallStep.upload('pocketd-x86_64-linux'));
    expect(plan('aarch64'), const InstallStep.upload('pocketd-aarch64-linux'));
    expect(plan('arm64\n'), const InstallStep.upload('pocketd-aarch64-linux'));
    expect(plan('armv7l'), const InstallStep.unsupported());
  });

  test('up_to_date_when_sha_matches', () {
    expect(
      installer.plan(unameM: 'x86_64', remoteSha: 'aaa', version: '0.1.0'),
      const InstallStep.upToDate(),
    );
    expect(
      installer.plan(unameM: 'x86_64', remoteSha: 'AAA\n', version: '0.1.0'),
      const InstallStep.upToDate(),
    );
  });

  test('replaces_other_version_pocketd', () {
    expect(
      installer.plan(
        unameM: 'x86_64',
        remoteSha: 'something-else',
        version: '0.1.0',
      ),
      const InstallStep.upload('pocketd-x86_64-linux'),
    );
    expect(
      installer.plan(unameM: 'x86_64', remoteSha: '', version: '0.1.0'),
      const InstallStep.upload('pocketd-x86_64-linux'),
    );
  });

  test('rejects_non_semver_version', () {
    for (final bad in [
      '0.1.0; touch /tmp/pwned',
      '1.2',
      '',
      '1.2.3 ',
      "0.1.0'",
      r'0.1.0$(id)',
      '0.1.0\n',
      'v0.1.0',
    ]) {
      expect(
        () => installer.plan(unameM: 'x86_64', remoteSha: null, version: bad),
        throwsArgumentError,
        reason: bad,
      );
      expect(
        () => installer.uploadCommand(bad),
        throwsArgumentError,
        reason: bad,
      );
      expect(
        () => installer.serveCommand(bad),
        throwsArgumentError,
        reason: bad,
      );
    }
  });

  test('upload_command_has_only_validated_version_inside_quotes', () {
    const d = r'$HOME/.pocketdevdesk/bin';
    expect(
      installer.uploadCommand('0.1.0'),
      'sh -c \'mkdir -p "$d" && cat > "$d/pocketd-0.1.0.tmp" && chmod 700 "$d/pocketd-0.1.0.tmp" && mv "$d/pocketd-0.1.0.tmp" "$d/pocketd-0.1.0"\'',
    );
    expect(installer.serveCommand('0.1.0'), 'exec "$d/pocketd-0.1.0" serve');
    expect(installer.shaCommand('0.1.0'), contains('"$d/pocketd-0.1.0"'));
  });

  test(
    'a non-default herdr-core session is passed to the helper, validated',
    () {
      const d = r'$HOME/.pocketdevdesk/bin';
      expect(
        installer.serveCommand('0.1.0', session: 'dev-1'),
        'exec "$d/pocketd-0.1.0" serve --session dev-1',
      );
      expect(
        installer.serveCommand('0.1.0', session: 'default'),
        'exec "$d/pocketd-0.1.0" serve',
      );
      for (final bad in [
        '',
        'a b',
        r'$(id)',
        'x;y',
        '../x',
        'a' * 65,
        "it's",
      ]) {
        expect(
          () => installer.serveCommand('0.1.0', session: bad),
          throwsArgumentError,
          reason: bad,
        );
      }
    },
  );

  test('the_backend_reaches_serve_only_as_a_literal_flag', () {
    const d = r'$HOME/.pocketdevdesk/bin';
    expect(
      installer.serveCommand('0.1.0', backend: MachineBackend.hc),
      'exec "$d/pocketd-0.1.0" serve',
    );
    expect(
      installer.serveCommand('0.1.0', backend: MachineBackend.tmux),
      'exec "$d/pocketd-0.1.0" serve --backend tmux',
    );
    expect(
      installer.serveCommand('0.1.0', backend: MachineBackend.both),
      'exec "$d/pocketd-0.1.0" serve --backend both',
    );
    expect(
      installer.serveCommand(
        '0.1.0',
        session: 'dev-1',
        backend: MachineBackend.tmux,
      ),
      'exec "$d/pocketd-0.1.0" serve --session dev-1 --backend tmux',
    );
    expect(
      () => installer.serveCommand(
        '0.1.0',
        session: r'$(id)',
        backend: MachineBackend.tmux,
      ),
      throwsArgumentError,
    );
  });

  test('the_backends_command_is_validated_like_serve', () {
    const d = r'$HOME/.pocketdevdesk/bin';
    expect(
      installer.backendsCommand('0.1.0'),
      'exec "$d/pocketd-0.1.0" backends',
    );
    expect(
      installer.backendsCommand('0.1.0', session: 'dev-1'),
      'exec "$d/pocketd-0.1.0" backends --session dev-1',
    );
    for (final bad in ['', 'a b', r'$(id)', 'x;y', "it's"]) {
      expect(
        () => installer.backendsCommand('0.1.0', session: bad),
        throwsArgumentError,
        reason: bad,
      );
    }
    for (final bad in ['0.1.0; id', 'v0.1.0', r'0.1.0$(id)']) {
      expect(
        () => installer.backendsCommand(bad),
        throwsArgumentError,
        reason: bad,
      );
    }
  });

  test('a_backend_name_is_parsed_strictly', () {
    expect(MachineBackend.parse(null), MachineBackend.hc);
    expect(MachineBackend.parse('hc'), MachineBackend.hc);
    expect(MachineBackend.parse('tmux'), MachineBackend.tmux);
    expect(MachineBackend.parse('both'), MachineBackend.both);
    for (final bad in ['', 'TMUX', 'tmux; id', 3]) {
      expect(
        () => MachineBackend.parse(bad),
        throwsFormatException,
        reason: '$bad',
      );
    }
    expect(MachineBackend.parse('ovchar'), MachineBackend.ovchar);
    expect(MachineBackend.values.map((b) => b.flag), [
      'hc',
      'tmux',
      'both',
      'ovchar',
    ]);
  });

  test('parses a SHA256SUMS file', () {
    final sums = Installer.parseSums(
      'aaa  pocketd-x86_64-linux\nbbb *pocketd-aarch64-linux\n\n',
    );
    expect(sums, {
      'pocketd-x86_64-linux': 'aaa',
      'pocketd-aarch64-linux': 'bbb',
    });
  });
}
