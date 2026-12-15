# 08c. Detect herdr-core and tmux when the link starts

**Scope:** `app/lib/data/services/backends_found.dart` (new), `app/lib/data/services/link_session.dart`,
`app/lib/data/services/link.dart`, `app/lib/data/repositories/machines_repository.dart`,
`app/test/link_session_test.dart`, `app/test/machines_repository_test.dart`,
`app/test/support/fakes.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §A, fifth checkbox, first half (names in
`00-contracts.md`, "App"): after the install step the link runs `pocketd backends` instead of
today's `command -v hc` check, keeps what it found, and fails only when the chosen backend
is not installed. Plan 08d carries the result to the machine form's Test.

**Prerequisites:** plan 08b is done. Proof (must print `ok`):

```sh
grep -q 'String backendsCommand(String version' app/lib/data/services/installer.dart && grep -q 'MachineBackend backend = MachineBackend.hc,' app/lib/data/services/link_session.dart && grep -q 'command -v hc' app/lib/data/services/link_session.dart && echo ok
```

## Behaviour (rules)

1. `BackendsFound.parse(output)` reads the last line of pocketd's output as JSON
   `{"hc":{"installed":bool,"running":bool},"tmux":{"installed":bool,"server":bool,"version":"3.5a"|null}}`.
   A field that is missing or not exactly `true` is `false`; a version that is not a string is
   `null`. Output that is not a JSON object is `BackendsFound.none` (all false). It never throws.
2. `proposal`: both installed → `both`; herdr-core only → `hc`; tmux only → `tmux`;
   neither → `null`. "Installed" counts, not "running": a machine where tmux has no server yet
   still proposes tmux.
3. `LinkSession.establish` FIRST installs pocketd as today, THEN runs
   `installer.backendsCommand(version, session: session)` (the binary must exist before it can
   run). A non-zero exit status means `BackendsFound.none`. It THEN calls `onFound(found)` (also
   when the link fails right after, so the form can propose a backend), THEN checks:
   - backend `hc` and herdr-core not installed → `LinkError(hcMissing, 'herdr-core (hc) is not installed')`
   - backend `tmux` and tmux not installed → `LinkError(tmuxMissing, 'tmux is not installed')`
   - backend `both` and neither installed → `LinkError(hcMissing, 'neither herdr-core (hc) nor tmux is installed')`
   - otherwise it starts `serve` as before; the session keeps `found`.
4. `LinkFailure.tmuxMissing` sits after `hcMissing`, needs the person's attention, belongs to the
   Install step, and its next step reads
   `Install tmux on this machine, or choose herdr-core, then test again.`
5. `FakeHost` answers the backends command from `hasHc`/`hasTmux` (or `backendsOutput`, with
   status `backendsExit`), and no longer answers `command -v hc` (an unexpected command throws,
   so a leftover check would fail the tests).

The tests below were run against exactly this code on 2026-12-15 and pass, together with the
whole suite.

## Steps

- [ ] 1. **The fake machine.** In `app/test/support/fakes.dart`, in class `FakeHost`:
  - replace

```dart
    this.hasHc = true,
    this.helloReply,
  });

  String uname;
  String? installedSha;
  bool hasHc;
```

  with

```dart
    this.hasHc = true,
    this.hasTmux = false,
    this.backendsOutput,
    this.helloReply,
  });

  String uname;
  String? installedSha;
  bool hasHc;
  bool hasTmux;

  /// What `pocketd backends` prints; by default a line built from [hasHc] and [hasTmux].
  String? backendsOutput;

  /// The exit status of `pocketd backends`.
  int backendsExit = 0;
```

  - replace

```dart
    if (command.contains('command -v hc')) {
      return hasHc
          ? const RemoteResult('/usr/bin/hc\n', 0)
          : const RemoteResult('', 1);
    }
```

  with

```dart
    if (command.endsWith(' backends') || command.contains(' backends --')) {
      final line =
          backendsOutput ??
          jsonEncode({
            'hc': {'installed': hasHc, 'running': hasHc},
            'tmux': {
              'installed': hasTmux,
              'server': false,
              'version': hasTmux ? '3.5a' : null,
            },
          });
      return RemoteResult('$line\n', backendsExit);
    }
```

  (`dart:convert` is already imported there.) No check yet: the next step adds the tests.

- [ ] 2. **Add the failing tests.**
  - In `app/test/link_session_test.dart`:
    - after `import 'package:pocket_herdr/data/models/machine_profile.dart';` add
      `import 'package:pocket_herdr/data/services/backends_found.dart';`
    - in the helper `establish` at the top, replace

```dart
  MachineBackend backend = MachineBackend.hc,
}) {
```

      with

```dart
  MachineBackend backend = MachineBackend.hc,
  void Function(BackendsFound found)? onFound,
}) {
```

      and replace `    backend: backend,\n  );` (in the same helper) with

```dart
    backend: backend,
    onFound: onFound,
  );
```

    - the file ends with the test `'an upload that does not verify is an install failure, never run'`,
      whose last lines are `    },\n  );\n}`. Insert this between that `  );` and the final `}`:

```dart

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

    test('neither', () async {
      for (final b in MachineBackend.values) {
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
```

  - In `app/test/machines_repository_test.dart`:
    - replace `      LinkFailure.hcMissing: TestStep.install,` with

```dart
      LinkFailure.hcMissing: TestStep.install,
      LinkFailure.tmuxMissing: TestStep.install,
```

    - replace

```dart
      'Install herdr-core on this machine, then test again.',
    );
```

      with

```dart
      'Install herdr-core on this machine, then test again.',
    );
    expect(
      await next(LinkFailure.tmuxMissing),
      'Install tmux on this machine, or choose herdr-core, then test again.',
    );
```

  Check: it fails to compile (`backends_found.dart` does not exist):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/link_session_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 3. **`BackendsFound`.** Create `app/lib/data/services/backends_found.dart` with exactly:

```dart
import 'dart:convert';

import '../models/machine_profile.dart';

/// What `pocketd backends` found on a machine: herdr-core, tmux, both or neither.
class BackendsFound {
  const BackendsFound({
    this.hcInstalled = false,
    this.hcRunning = false,
    this.tmuxInstalled = false,
    this.tmuxServer = false,
    this.tmuxVersion,
  });

  /// Nothing found, also what output that cannot be read means.
  static const none = BackendsFound();

  /// Reads pocketd's one JSON line. Anything else is [none], never an error.
  factory BackendsFound.parse(String output) {
    final lines = output.trim().split('\n');
    final Object? json;
    try {
      json = jsonDecode(lines.last);
    } on FormatException {
      return none;
    }
    if (json is! Map<String, Object?>) return none;
    final hc = json['hc'];
    final tmux = json['tmux'];
    bool flag(Object? part, String key) =>
        part is Map<String, Object?> && part[key] == true;
    return BackendsFound(
      hcInstalled: flag(hc, 'installed'),
      hcRunning: flag(hc, 'running'),
      tmuxInstalled: flag(tmux, 'installed'),
      tmuxServer: flag(tmux, 'server'),
      tmuxVersion: tmux is Map<String, Object?> && tmux['version'] is String
          ? tmux['version']! as String
          : null,
    );
  }

  final bool hcInstalled;
  final bool hcRunning;
  final bool tmuxInstalled;

  /// A tmux server is running for this user (its panes can be listed now).
  final bool tmuxServer;

  /// `tmux -V` without the `tmux ` prefix, e.g. `3.5a`.
  final String? tmuxVersion;

  /// What to offer the person: what is installed, or `null` when nothing is.
  MachineBackend? get proposal => switch ((hcInstalled, tmuxInstalled)) {
    (true, true) => MachineBackend.both,
    (true, false) => MachineBackend.hc,
    (false, true) => MachineBackend.tmux,
    (false, false) => null,
  };

  @override
  bool operator ==(Object other) =>
      other is BackendsFound &&
      other.hcInstalled == hcInstalled &&
      other.hcRunning == hcRunning &&
      other.tmuxInstalled == tmuxInstalled &&
      other.tmuxServer == tmuxServer &&
      other.tmuxVersion == tmuxVersion;

  @override
  int get hashCode => Object.hash(
    hcInstalled,
    hcRunning,
    tmuxInstalled,
    tmuxServer,
    tmuxVersion,
  );

  @override
  String toString() =>
      'BackendsFound(hc: $hcInstalled/$hcRunning, tmux: $tmuxInstalled/$tmuxServer $tmuxVersion)';
}
```

  Check: `test -f app/lib/data/services/backends_found.dart && echo ok`.

- [ ] 4. **The new failure.** In `app/lib/data/services/link.dart`:
  - in `enum LinkFailure` replace `  hcMissing,\n  hcNotRunning,` with

```dart
  hcMissing,
  tmuxMissing,
  hcNotRunning,
```

  - in `linkNeedsAttention` replace `  LinkFailure.hcMissing,\n  LinkFailure.versionMismatch,` with

```dart
  LinkFailure.hcMissing,
  LinkFailure.tmuxMissing,
  LinkFailure.versionMismatch,
```

  In `app/lib/data/repositories/machines_repository.dart` (do NOT run `dart format` on this
  file: it would re-wrap unrelated lines):
  - in `stepOf` replace

```dart
    LinkFailure.hcMissing ||
    LinkFailure.installFailed => TestStep.install,
```

    with

```dart
    LinkFailure.hcMissing ||
    LinkFailure.tmuxMissing ||
    LinkFailure.installFailed => TestStep.install,
```

  - in `nextStepText` replace `      'Install herdr-core on this machine, then test again.',` with

```dart
      'Install herdr-core on this machine, then test again.',
    LinkFailure.tmuxMissing =>
      'Install tmux on this machine, or choose herdr-core, then test again.',
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machines_repository_test.dart)
```

- [ ] 5. **Detection in the link.** In `app/lib/data/services/link_session.dart`:
  - replace `import 'installer.dart';` with

```dart
import 'backends_found.dart';
import 'installer.dart';
```

  - replace

```dart
  LinkSession._(this.peer, this.channel, this.hello);

  final JsonRpcPeer peer;
  final RemoteChannel channel;
  final Map<String, Object?> hello;

  /// Install pocketd if needed, check herdr-core is there, start `pocketd serve`, say hello.
  /// Every failure is a [LinkError] that names its cause.
```

    with

```dart
  LinkSession._(this.peer, this.channel, this.hello, this.found);

  final JsonRpcPeer peer;
  final RemoteChannel channel;
  final Map<String, Object?> hello;

  /// What `pocketd backends` found on the machine before `serve` started.
  final BackendsFound found;

  /// Install pocketd if needed, check the chosen [backend] is there, start
  /// `pocketd serve`, say hello. [onFound] hears what was found as soon as it is known,
  /// also when the link then fails. Every failure is a [LinkError] that names its cause.
```

  - replace

```dart
    MachineBackend backend = MachineBackend.hc,
  }) async {
```

    with

```dart
    MachineBackend backend = MachineBackend.hc,
    void Function(BackendsFound found)? onFound,
  }) async {
```

  - replace the whole herdr-core check, from the comment line
    `    // `hc` often lives in ~/.local/bin, which a non-interactive SSH command does not have on PATH.`
    down to and including the closing `    }` of `if (hc.exitCode != 0) { ... }`, with

```dart
    final detected = await host.run(
      installer.backendsCommand(version, session: session),
    );
    final found = detected.exitCode == 0
        ? BackendsFound.parse(detected.stdout)
        : BackendsFound.none;
    onFound?.call(found);
    switch (backend) {
      case MachineBackend.hc when !found.hcInstalled:
        throw const LinkError(
          LinkFailure.hcMissing,
          'herdr-core (hc) is not installed',
        );
      case MachineBackend.tmux when !found.tmuxInstalled:
        throw const LinkError(LinkFailure.tmuxMissing, 'tmux is not installed');
      case MachineBackend.both when !found.hcInstalled && !found.tmuxInstalled:
        throw const LinkError(
          LinkFailure.hcMissing,
          'neither herdr-core (hc) nor tmux is installed',
        );
      default:
    }
```

  - replace `      return LinkSession._(peer, channel, hello);` with
    `      return LinkSession._(peer, channel, hello, found);`

  Check: all tests in both files pass:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/link_session_test.dart test/machines_repository_test.dart)
```

- [ ] 6. **Format and analyze.** Run (only these files)
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/data/services/backends_found.dart lib/data/services/link_session.dart lib/data/services/link.dart test/link_session_test.dart test/support/fakes.dart)`
  then `(cd app && flutter analyze)`: `No issues found!`. Fix issues in the code; never add
  `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/link_session_test.dart test/machines_repository_test.dart)
(cd app && flutter test)
(cd app && dart format --output=none --set-exit-if-changed lib/data/services/backends_found.dart lib/data/services/link_session.dart lib/data/services/link.dart test/link_session_test.dart test/support/fakes.dart)
(cd app && flutter analyze)
! grep -q 'command -v hc' app/lib/data/services/link_session.dart
grep -q 'installer.backendsCommand(version, session: session)' app/lib/data/services/link_session.dart
grep -q 'onFound?.call(found);' app/lib/data/services/link_session.dart
grep -q '  tmuxMissing,' app/lib/data/services/link.dart
grep -q 'LinkFailure.tmuxMissing,' app/lib/data/services/link.dart
grep -q "'Install tmux on this machine, or choose herdr-core, then test again.'" app/lib/data/repositories/machines_repository.dart
grep -q 'MachineBackend? get proposal' app/lib/data/services/backends_found.dart
! grep -rn 'ignore:' app/lib/data/services/backends_found.dart app/lib/data/services/link_session.dart
echo "plan 08c ok"
```
