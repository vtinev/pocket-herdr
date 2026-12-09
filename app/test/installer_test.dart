import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/services/installer.dart';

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
    const d = r'$HOME/.pocket-herdr/bin';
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
      const d = r'$HOME/.pocket-herdr/bin';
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
