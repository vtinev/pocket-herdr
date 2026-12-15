# 08b. A machine's backend, saved and passed to pocketd

**Scope:** `app/lib/data/models/machine_profile.dart`, `app/lib/data/services/installer.dart`,
`app/lib/data/services/link_session.dart`, `app/lib/data/services/ssh_link.dart`,
`app/test/machine_store_test.dart`, `app/test/installer_test.dart`,
`app/test/link_session_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §A, last checkbox (names in
`00-contracts.md`, "App"): a profile remembers `hc`, `tmux` or `both`; the link starts
`pocketd serve` with the matching literal flag; `Installer.backendsCommand` exists for plan 08c.

**Prerequisites:** none. Proof (must print `ok`):

```sh
! grep -q 'enum MachineBackend' app/lib/data/models/machine_profile.dart && grep -q 'session: profile.hcSession,' app/lib/data/services/ssh_link.dart && echo ok
```

## Behaviour (rules)

1. `enum MachineBackend { hc, tmux, both }`; `flag` is `'hc'`, `'tmux'`, `'both'`.
   `MachineBackend.parse(null)` is `hc` (a profile saved before release 2); `'hc'`, `'tmux'`,
   `'both'` map to themselves; anything else throws `FormatException` (so the store reports the
   profile as unreadable and keeps it; it is never switched silently to another backend).
2. `MachineProfile.backend` defaults to `hc`; JSON key `backend`, always written; `v` stays 1;
   `copyWith(backend:)` keeps the old value when not given.
3. `serveCommand(version, {session, backend})`: `hc` adds nothing, `tmux` adds
   ` --backend tmux`, `both` adds ` --backend both`, after any ` --session <s>`. Only these
   three literals reach the command; the session and version stay validated as today.
4. `backendsCommand(version, {session})` is `exec "<dir>/pocketd-<v>" backends[ --session <s>]`,
   validated the same way.
5. `LinkSession.establish(..., backend:)` (default `hc`) passes it to `serveCommand`;
   `SshLink`'s worker passes `profile.backend`. The profile already travels to the worker
   isolate as JSON, so nothing else is needed there.

Exact results (run on 2026-12-15 against this code, `d` = `$HOME/.pocket-herdr/bin`):

| Call | Result |
|---|---|
| `serveCommand('0.1.0', backend: hc)` | `exec "d/pocketd-0.1.0" serve` |
| `serveCommand('0.1.0', backend: tmux)` | `exec "d/pocketd-0.1.0" serve --backend tmux` |
| `serveCommand('0.1.0', session: 'dev-1', backend: tmux)` | `exec "d/pocketd-0.1.0" serve --session dev-1 --backend tmux` |
| `backendsCommand('0.1.0', session: 'dev-1')` | `exec "d/pocketd-0.1.0" backends --session dev-1` |
| `backendsCommand('0.1.0', session: r'$(id)')` | throws `ArgumentError` |

## Steps

- [ ] 1. **Add the failing tests.**
  - In `app/test/installer_test.dart`, after `import 'package:flutter_test/flutter_test.dart';`
    add `import 'package:pocket_herdr/data/models/machine_profile.dart';`, and insert this just
    before the line `  test('parses a SHA256SUMS file', () {`:

```dart
  test('the_backend_reaches_serve_only_as_a_literal_flag', () {
    const d = r'$HOME/.pocket-herdr/bin';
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
    const d = r'$HOME/.pocket-herdr/bin';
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
    expect(MachineBackend.values.map((b) => b.flag), ['hc', 'tmux', 'both']);
  });

```

  - In `app/test/machine_store_test.dart`, the file ends with

```dart
      expect(secrets.entries.containsKey('unrelated'), isTrue);
    },
  );
}
```

    Insert this between the `  );` and the final `}`:

```dart

  group('backend', () {
    test('a_profile_saved_before_backends_loads_as_herdr_core', () async {
      final secrets = MemorySecretStore();
      final old = profile('a').toJson()..remove('backend');
      secrets.entries['machine.a'] = jsonEncode(old);
      final loaded = (await MachineStore(secrets).load()).single;
      expect(loaded.backend, MachineBackend.hc);
      expect(loaded.toJson()['backend'], 'hc');
    });

    test('each_backend_round_trips', () async {
      for (final b in MachineBackend.values) {
        final secrets = MemorySecretStore();
        await MachineStore(secrets).save(profile('a').copyWith(backend: b));
        final loaded = (await MachineStore(secrets).load()).single;
        expect(loaded.backend, b);
        expect(jsonDecode(secrets.entries['machine.a']!)['backend'], b.flag);
      }
    });

    test('copy_keeps_the_backend_unless_given', () {
      final tmux = profile('a').copyWith(backend: MachineBackend.tmux);
      expect(tmux.copyWith(name: 'x').backend, MachineBackend.tmux);
      expect(profile('a').backend, MachineBackend.hc);
    });

    test('an_unknown_backend_is_unreadable_and_kept', () async {
      final secrets = MemorySecretStore();
      secrets.entries['machine.z'] = jsonEncode(
        profile('z').toJson()..['backend'] = 'zsh',
      );
      final store = MachineStore(secrets);
      expect(await store.load(), isEmpty);
      expect(store.unreadable, ['z']);
      expect(secrets.entries.containsKey('machine.z'), isTrue);
    });
  });
```

  - In `app/test/link_session_test.dart`:
    - after `import 'package:flutter_test/flutter_test.dart';` add
      `import 'package:pocket_herdr/data/models/machine_profile.dart';`
    - in the helper `establish` at the top, replace `  String session = 'default',\n}) {`
      (the parameter list end) so it reads

```dart
  String session = 'default',
  MachineBackend backend = MachineBackend.hc,
}) {
```

      and in its body replace `    session: session,\n  );` with

```dart
    session: session,
    backend: backend,
  );
```

    - insert just before `  test('does not upload when the installed pocketd is current', () async {`:

```dart
  test('starts the helper with the chosen backend', () async {
    final host = FakeHost();
    await establish(host, backend: MachineBackend.both);
    expect(host.commands.last, endsWith('serve --backend both'));
  });

```

  Check: they fail to compile (`MachineBackend` is not defined):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/installer_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **The profile.** In `app/lib/data/models/machine_profile.dart`:
  - just before the line `/// A machine the person added. Holds secrets: it is stored only in secure storage.` insert

```dart
/// What pocketd watches on a machine: herdr-core, tmux, or both.
enum MachineBackend {
  hc,
  tmux,
  both;

  /// The value of pocketd's `--backend` flag, and of the profile's `backend` key.
  String get flag => name;

  /// A profile saved before release 2 has no `backend`: it is herdr-core.
  static MachineBackend parse(Object? s) => switch (s) {
    null || 'hc' => hc,
    'tmux' => tmux,
    'both' => both,
    final other => throw FormatException('unknown machine backend: $other'),
  };
}

```

  - in the constructor replace `    this.jumpHostKey,\n  });` with

```dart
    this.jumpHostKey,
    this.backend = MachineBackend.hc,
  });
```

  - in `fromJson` replace `      jumpHostKey: json['jump_host_key'] as String?,\n    );` with

```dart
      jumpHostKey: json['jump_host_key'] as String?,
      backend: MachineBackend.parse(json['backend']),
    );
```

  - replace `  final String? jumpHostKey;\n\n  MachineProfile copyWith({` with

```dart
  final String? jumpHostKey;

  /// What pocketd serves on this machine. Chosen by the person after a Test.
  final MachineBackend backend;

  MachineProfile copyWith({
```

  - in `copyWith`'s parameters replace `    String? jumpHostKey,\n  }) => MachineProfile(` with

```dart
    String? jumpHostKey,
    MachineBackend? backend,
  }) => MachineProfile(
```

  - and replace `    jumpHostKey: jumpHostKey ?? this.jumpHostKey,\n  );` with

```dart
    jumpHostKey: jumpHostKey ?? this.jumpHostKey,
    backend: backend ?? this.backend,
  );
```

  - in `toJson` replace `    if (jumpHostKey != null) 'jump_host_key': jumpHostKey,\n  };` with

```dart
    if (jumpHostKey != null) 'jump_host_key': jumpHostKey,
    'backend': backend.flag,
  };
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machine_store_test.dart)
```

- [ ] 3. **The installer.** In `app/lib/data/services/installer.dart`:
  - at the very top of the file, before `/// What to do about pocketd on a machine.`, add

```dart
import '../models/machine_profile.dart';

```

  - replace the whole `serveCommand` method, i.e. from
    `  /// Starts the helper. A herdr-core session other than `default` is named with` down to
    its closing `  }` (the line after `    return 'exec "$_dir/pocketd-${_checked(version)}" serve$flag';`), with

```dart
  static String _sessionFlag(String session) {
    if (!_sessionName.hasMatch(session)) {
      throw ArgumentError.value(
        session,
        'session',
        'letters, digits, - and _ only',
      );
    }
    return session == 'default' ? '' : ' --session $session';
  }

  /// Starts the helper. A herdr-core session other than `default` is named with
  /// `--session`; like the version, it is validated before it can reach the command.
  /// The backend is one of three literal flags, never text from the person.
  String serveCommand(
    String version, {
    String session = 'default',
    MachineBackend backend = MachineBackend.hc,
  }) {
    final flags = _sessionFlag(session);
    final backendFlag = switch (backend) {
      MachineBackend.hc => '',
      MachineBackend.tmux => ' --backend tmux',
      MachineBackend.both => ' --backend both',
    };
    return 'exec "$_dir/pocketd-${_checked(version)}" serve$flags$backendFlag';
  }

  /// Prints one JSON line saying whether herdr-core and tmux are there. Changes nothing.
  String backendsCommand(String version, {String session = 'default'}) {
    final flags = _sessionFlag(session);
    return 'exec "$_dir/pocketd-${_checked(version)}" backends$flags';
  }
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/installer_test.dart)
```

- [ ] 4. **The link.**
  - In `app/lib/data/services/link_session.dart`: after `import 'dart:typed_data';` and its
    empty line, add `import '../models/machine_profile.dart';` just before
    `import 'installer.dart';`; in `establish`'s parameters replace
    `    String session = 'default',\n  }) async {` with

```dart
    String session = 'default',
    MachineBackend backend = MachineBackend.hc,
  }) async {
```

    and replace `      installer.serveCommand(version, session: session),` with
    `      installer.serveCommand(version, session: session, backend: backend),`
  - In `app/lib/data/services/ssh_link.dart` replace (unique)

```dart
      session: profile.hcSession,
    );
```

    with

```dart
      session: profile.hcSession,
      backend: profile.backend,
    );
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/link_session_test.dart test/ssh_link_failed_test.dart test/machines_repository_test.dart)
```

- [ ] 5. **Format and analyze.** Run (only these files; `dart format lib` would re-indent
  unrelated files)
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/data/models/machine_profile.dart lib/data/services/installer.dart lib/data/services/link_session.dart lib/data/services/ssh_link.dart test/installer_test.dart test/link_session_test.dart test/machine_store_test.dart)`
  then `(cd app && flutter analyze)`: `No issues found!`. Fix issues in the code; never add
  `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machine_store_test.dart test/installer_test.dart test/link_session_test.dart)
(cd app && flutter test)
(cd app && dart format --output=none --set-exit-if-changed lib/data/models/machine_profile.dart lib/data/services/installer.dart lib/data/services/link_session.dart lib/data/services/ssh_link.dart test/installer_test.dart test/link_session_test.dart test/machine_store_test.dart)
(cd app && flutter analyze)
grep -q 'enum MachineBackend' app/lib/data/models/machine_profile.dart
grep -q "'backend': backend.flag," app/lib/data/models/machine_profile.dart
grep -q "MachineBackend.tmux => ' --backend tmux'," app/lib/data/services/installer.dart
grep -q 'String backendsCommand(String version' app/lib/data/services/installer.dart
grep -q 'backend: profile.backend,' app/lib/data/services/ssh_link.dart
grep -q 'serveCommand(version, session: session, backend: backend)' app/lib/data/services/link_session.dart
! grep -rn 'ignore:' app/lib/data/models/machine_profile.dart app/lib/data/services/installer.dart
echo "plan 08b ok"
```
