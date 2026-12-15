# 08d. What the machine has reaches the machine form's Test

**Scope:** `app/lib/data/services/link.dart`, `app/lib/data/services/ssh_link.dart`,
`app/lib/data/repositories/machines_repository.dart`, `app/test/support/fakes.dart`,
`app/test/machines_repository_test.dart`, `app/test/ssh_link_failed_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §A, fifth checkbox, second part
("`MachinesRepository.test` passes the result through `TestProgress`"). Plan 08c made
`LinkSession.establish` report what it found through `onFound`; this plan carries it from the
SSH worker isolate to `Link.found`, and from there to `TestProgress.found`, on success and on
failure (a machine with only tmux fails `hcMissing` while it is still set to herdr-core, and the
form must still be able to propose tmux).

**Prerequisites:** plan 08c is done. Proof (must print `ok`):

```sh
grep -q 'void Function(BackendsFound found)? onFound,' app/lib/data/services/link_session.dart && grep -q 'backend: profile.backend,' app/lib/data/services/ssh_link.dart && echo ok
```

## Behaviour (rules)

1. `Link` gains `BackendsFound? get found;`: what the last connect found, also when that connect
   then failed; `null` when it stopped before detection.
2. `SshLink`: the worker passes `onFound: (found) => toMain.send(['found', found])` to
   `establish`; the main side stores it on a `'found'` message. Messages on one port arrive in
   order, so `found` is set before `'ready'` or `'failed'` completes `connect`. `connect`
   clears it first.
3. `TestProgress.found`: set on the last line only (the `hello` line on success, the failed
   line on failure), from `link.found`.
4. `FakeLink.found` is a plain settable field, so test fakes can script it.

Do NOT run `dart format` on `machines_repository.dart`, `machines_repository_test.dart` or
`ssh_link_failed_test.dart`: this formatter would re-wrap unrelated lines there. The code below is
already formatted. The 2 new tests were run against exactly this code on 2026-12-15 and pass,
as does the whole suite.

## Steps

- [ ] 1. **The fake link.** In `app/test/support/fakes.dart`:
  - after `import 'package:pocket_herdr/data/models/machine_profile.dart';` add
    `import 'package:pocket_herdr/data/services/backends_found.dart';`
  - in class `FakeLink` replace

```dart
  @override
  String? get observedJumpHostKey => null;
```

    with

```dart
  @override
  String? get observedJumpHostKey => null;

  @override
  BackendsFound? found;
```

  No check yet (the `@override` has nothing to override until step 3).

- [ ] 2. **Add the failing tests.**
  - In `app/test/machines_repository_test.dart`, after
    `import 'package:pocket_herdr/data/repositories/machines_repository.dart';` add
    `import 'package:pocket_herdr/data/services/backends_found.dart';`, and insert just before
    the line `  test('a good test reports every step and the host key to trust', () async {`:

```dart
  test('the_test_reports_what_the_machine_has', () async {
    const found = BackendsFound(tmuxInstalled: true, tmuxVersion: '3.5a');
    final ok = await repo(
      () => ScriptedLink(null)..found = found,
    ).test(profile).toList();
    expect(ok.last.status, TestStatus.ok);
    expect(ok.last.found, found);
    expect(ok.where((e) => e.found != null), hasLength(1));

    final missing = await repo(
      () => ScriptedLink(LinkFailure.hcMissing)..found = found,
    ).test(profile).toList();
    expect(missing.last.status, TestStatus.failed);
    expect(missing.last.found, found);

    final early = await repo(
      () => ScriptedLink(LinkFailure.unreachable),
    ).test(profile).toList();
    expect(early.last.found, isNull);
  });

```

  - In `app/test/ssh_link_failed_test.dart`:
    - after `import 'package:pocket_herdr/data/models/machine_profile.dart';` add
      `import 'package:pocket_herdr/data/services/backends_found.dart';`
    - insert just before the line `Future<LinkError> _connectWith(`:

```dart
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

```

    - the file ends with `  }, timeout: const Timeout(Duration(seconds: 10)));\n}`. Insert
      this between that line and the final `}`:

```dart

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
          ['failed', 'hcMissing', 'herdr-core (hc) is not installed', null, false],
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
```

  Check: they fail to compile (`found` is not defined on `ScriptedLink`'s interface / `SshLink`):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machines_repository_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 3. **The link interface.** In `app/lib/data/services/link.dart`:
  - replace `import '../wire/preview.dart';` with

```dart
import '../wire/preview.dart';
import 'backends_found.dart';
```

  - replace

```dart
  /// The jump host's key seen on the last connect, if it hopped through one.
  String? get observedJumpHostKey;
```

    with

```dart
  /// The jump host's key seen on the last connect, if it hopped through one.
  String? get observedJumpHostKey;

  /// What the last connect found on the machine (herdr-core, tmux), once it got that far,
  /// also when it then failed. `null` when it stopped before.
  BackendsFound? get found;
```

- [ ] 4. **The SSH link.** In `app/lib/data/services/ssh_link.dart`:
  - replace `import 'installer.dart';` with

```dart
import 'backends_found.dart';
import 'installer.dart';
```

  - replace `  String? _jumpHostKey;\n\n  @override` (the field, then the first getter) with

```dart
  String? _jumpHostKey;
  BackendsFound? _found;

  @override
```

  - replace `  String? get observedJumpHostKey => _jumpHostKey;` with

```dart
  String? get observedJumpHostKey => _jumpHostKey;

  @override
  BackendsFound? get found => _found;
```

  - in `connect`, replace `    await close();\n    _states.add(LinkState.connecting);` with

```dart
    await close();
    _found = null;
    _states.add(LinkState.connecting);
```

  - in the inbox `switch`, replace

```dart
        case 'hostkey':
          _hostKey = msg[1] as String?;
          _jumpHostKey = msg[2] as String?;
```

    with

```dart
        case 'hostkey':
          _hostKey = msg[1] as String?;
          _jumpHostKey = msg[2] as String?;
        case 'found':
          _found = msg[1] as BackendsFound?;
```

  - in the worker, replace

```dart
      backend: profile.backend,
    );
```

    with

```dart
      backend: profile.backend,
      onFound: (found) => toMain.send(['found', found]),
    );
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/ssh_link_failed_test.dart)
```

- [ ] 5. **`TestProgress.found`.** In `app/lib/data/repositories/machines_repository.dart`:
  - replace `import '../services/link.dart';` with

```dart
import '../services/backends_found.dart';
import '../services/link.dart';
```

  - in `TestProgress`'s constructor replace `    this.jump = false,\n  });` with

```dart
    this.jump = false,
    this.found,
  });
```

  - replace

```dart
  /// On a failed [LinkFailure.hostKeyChanged]: true when it was the jump host's key.
  final bool jump;
}
```

    with

```dart
  /// On a failed [LinkFailure.hostKeyChanged]: true when it was the jump host's key.
  final bool jump;

  /// On the last line (success or failure): what the machine has, herdr-core and tmux,
  /// once the Test got that far. `null` when it stopped before.
  final BackendsFound? found;
}
```

  - in `test`, replace

```dart
          hostKey: step == TestStep.hello ? link.observedHostKey : null,
        );
```

    with

```dart
          hostKey: step == TestStep.hello ? link.observedHostKey : null,
          found: step == TestStep.hello ? link.found : null,
        );
```

  - replace

```dart
    } on LinkError catch (e) {
      yield* _failed(e);
    } on Object catch (e) {
      yield* _failed(LinkError(LinkFailure.unreachable, '$e'));
```

    with

```dart
    } on LinkError catch (e) {
      yield* _failed(e, link.found);
    } on Object catch (e) {
      yield* _failed(LinkError(LinkFailure.unreachable, '$e'), link.found);
```

  - replace `  Stream<TestProgress> _failed(LinkError e) async* {` with
    `  Stream<TestProgress> _failed(LinkError e, [BackendsFound? found]) async* {`
  - in `_failed`, replace

```dart
      presentedKey: e.presentedKey,
      jump: e.jump,
    );
```

    with

```dart
      presentedKey: e.presentedKey,
      jump: e.jump,
      found: found,
    );
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machines_repository_test.dart test/machine_form_test.dart test/ssh_link_failed_test.dart)
```

- [ ] 6. **Format and analyze.** Run (only these files)
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/data/services/link.dart lib/data/services/ssh_link.dart test/support/fakes.dart)`
  then `(cd app && flutter analyze)`: `No issues found!`. Fix issues in the code; never add
  `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machines_repository_test.dart test/ssh_link_failed_test.dart test/machine_form_test.dart)
(cd app && flutter test)
(cd app && dart format --output=none --set-exit-if-changed lib/data/services/link.dart lib/data/services/ssh_link.dart test/support/fakes.dart)
(cd app && flutter analyze)
grep -q 'BackendsFound? get found;' app/lib/data/services/link.dart
grep -q "onFound: (found) => toMain.send(\['found', found\])," app/lib/data/services/ssh_link.dart
grep -q "case 'found':" app/lib/data/services/ssh_link.dart
grep -q 'final BackendsFound? found;' app/lib/data/repositories/machines_repository.dart
grep -q 'found: step == TestStep.hello ? link.found : null,' app/lib/data/repositories/machines_repository.dart
! grep -rn 'ignore:' app/lib/data/services/link.dart app/lib/data/services/ssh_link.dart app/lib/data/repositories/machines_repository.dart
echo "plan 08d ok"
```
