# 17. Carry the presented host key to the Test

Release plan §6, first checkbox ("Carry the presented key").

**Scope:** `app/lib/data/services/link.dart`, `app/lib/data/services/ssh_link.dart`,
`app/lib/data/repositories/machines_repository.dart`, `app/test/machines_repository_test.dart`,
`app/test/ssh_link_failed_test.dart` (new). Do not touch anything else. Do not commit.

## Prerequisites

None. Check that this plan was not run already (must print nothing):

```sh
grep -n 'presentedKey' app/lib/data/services/link.dart
```

## What changes

When a pinned host key does not match, the SSH worker knows the key it was shown
(`seenKey` for the machine, `seenJumpKey` for the jump host) but sends only
`['failed', kind, detail]`. After this plan the key and who showed it reach the machine
form's Test as `TestProgress.presentedKey` and `TestProgress.jump`.

## Rules

1. `LinkError` keeps its constructor `LinkError(kind, [detail])` unchanged: every existing
   call site stays as it is. It gains two fields, `String? presentedKey` (null) and
   `bool jump` (false), and a second constructor `LinkError.keyChanged(detail, presentedKey:, jump:)`
   whose `kind` is always `LinkFailure.hostKeyChanged`.
2. In the SSH worker, a key mismatch throws `LinkError.keyChanged` with
   `jump = (keyMismatch == 'the jump host')` and `presentedKey = jump ? seenJumpKey : seenKey`.
   Why: a changed jump host key stops the connection before the machine's key is seen,
   so only the jump host's key can be offered.
3. The worker's `failed` message always has five items:
   `['failed', kind.name, detail, presentedKey, jump]` (`null, false` for anything but a key change).
4. The main side of `SshLink` builds `LinkError.keyChanged(detail, presentedKey: msg[3] as String?, jump: msg[4] == true)`
   when the kind is `hostKeyChanged`, and `LinkError(kind, detail)` otherwise, exactly as today.
5. `TestProgress` gains named `presentedKey` (`String?`, default null) and `jump` (`bool`,
   default false). `MachinesRepository.test` puts both on the failed step from the
   `LinkError` it caught. Any other failure has `presentedKey == null` and `jump == false`.

## Tests (all computed against the real code with this plan applied: they pass)

| Test | Input | Expected |
|---|---|---|
| `a_changed_key_test_carries_the_presented_key` | link throws `LinkError.keyChanged('x presented a different host key', presentedKey: 'ssh-ed25519:bb', jump: j)` for j in false, true | last progress: failed, `hostKeyChanged`, `presentedKey == 'ssh-ed25519:bb'`, `jump == j`, detail unchanged |
| `other_failures_carry_no_presented_key` | `ScriptedLink(LinkFailure.authFailed)` | `presentedKey == null`, `jump == false` |
| `a_changed_jump_host_key_reaches_the_app_with_the_presented_key` | fake worker sends `['failed','hostKeyChanged','the jump host presented a different host key','ssh-ed25519:bb',true]` | `LinkError` kind `hostKeyChanged`, that detail, `presentedKey 'ssh-ed25519:bb'`, `jump true` |
| `a_changed_machine_key_reaches_the_app_with_the_presented_key` | same with `'ssh-ed25519:cc', false` | `presentedKey 'ssh-ed25519:cc'`, `jump false` |
| `other_failures_carry_no_key` | `['failed','unreachable','h:22: refused',null,false]` | kind `unreachable`, `presentedKey null`, `jump false` |

The worker-side change (rule 2) needs a real SSH server and is not unit-tested; rule 3's
message shape is what the fake worker sends.

## Formatting and lint

Do NOT run `dart format` on whole folders: the repository is not fully formatted and
that would rewrite unrelated files. Copy the indentation shown here. `flutter analyze`
must report "No issues found!". Never add `// ignore:` comments. If analyze reports an
unused import or variable, remove the unused thing.

## Steps

- [x] 1. Add the failing repository test. In `app/test/machines_repository_test.dart`, add this
  class directly above `class ClosingLink extends FakeLink {`:

```dart
/// A link whose connect fails with the given [LinkError] as is.
class KeyChangedLink extends FakeLink {
  KeyChangedLink(this.error);
  final LinkError error;

  @override
  Future<void> connect(MachineProfile profile) async => throw error;
}

```

  and these two tests directly above `  test('saving keeps machines sorted by name and lists them', () async {`:

```dart
  test('a_changed_key_test_carries_the_presented_key', () async {
    for (final jump in [false, true]) {
      final events = await repo(
        () => KeyChangedLink(
          LinkError.keyChanged(
            'x presented a different host key',
            presentedKey: 'ssh-ed25519:bb',
            jump: jump,
          ),
        ),
      ).test(profile).toList();
      final last = events.last;
      expect(last.status, TestStatus.failed);
      expect(last.failure, LinkFailure.hostKeyChanged);
      expect(last.presentedKey, 'ssh-ed25519:bb', reason: 'jump: $jump');
      expect(last.jump, jump);
      expect(last.detail, 'x presented a different host key');
    }
  });

  test('other_failures_carry_no_presented_key', () async {
    final last = (await repo(
      () => ScriptedLink(LinkFailure.authFailed),
    ).test(profile).toList()).last;
    expect(last.presentedKey, isNull);
    expect(last.jump, isFalse);
  });

```

  Check (must FAIL to compile, "keyChanged" / "presentedKey" not defined):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machines_repository_test.dart) && echo "UNEXPECTED PASS" || echo "fails as expected"
```

- [x] 2. `LinkError`. In `app/lib/data/services/link.dart` replace

```dart
class LinkError implements Exception {
  const LinkError(this.kind, [this.detail = '']);

  final LinkFailure kind;
  final String detail;
```

  with

```dart
class LinkError implements Exception {
  const LinkError(this.kind, [this.detail = ''])
    : presentedKey = null,
      jump = false;

  /// A pinned host key did not match: [presentedKey] is the key that was presented
  /// (`type:hex`), and [jump] is true when the jump host presented it.
  const LinkError.keyChanged(
    this.detail, {
    required this.presentedKey,
    required this.jump,
  }) : kind = LinkFailure.hostKeyChanged;

  final LinkFailure kind;
  final String detail;

  /// Only for [LinkFailure.hostKeyChanged]: the key presented instead of the pinned one.
  final String? presentedKey;

  /// Only for [LinkFailure.hostKeyChanged]: true when the jump host's key changed.
  final bool jump;
```

  Leave `toString` as it is.

- [x] 3. `TestProgress` and `test()`. In `app/lib/data/repositories/machines_repository.dart`:

  a. In the `TestProgress` constructor replace

```dart
    this.hostKey,
  });
```

  with

```dart
    this.hostKey,
    this.presentedKey,
    this.jump = false,
  });
```

  b. Replace the end of the class

```dart
  final String? hostKey;
}
```

  with

```dart
  final String? hostKey;

  /// On a failed [LinkFailure.hostKeyChanged]: the key presented instead of the pinned one.
  final String? presentedKey;

  /// On a failed [LinkFailure.hostKeyChanged]: true when it was the jump host's key.
  final bool jump;
}
```

  c. In `Stream<TestProgress> test(MachineProfile profile)` replace

```dart
    } on LinkError catch (e) {
      yield* _failed(e.kind, e.detail);
    } on Object catch (e) {
      yield* _failed(LinkFailure.unreachable, '$e');
    } finally {
```

  with

```dart
    } on LinkError catch (e) {
      yield* _failed(e);
    } on Object catch (e) {
      yield* _failed(LinkError(LinkFailure.unreachable, '$e'));
    } finally {
```

  d. In `_failed` replace

```dart
  Stream<TestProgress> _failed(LinkFailure kind, String detail) async* {
    final at = stepOf(kind);
```

  with

```dart
  Stream<TestProgress> _failed(LinkError e) async* {
    final kind = e.kind;
    final at = stepOf(kind);
```

  and, lower in the same method, replace

```dart
      failure: kind,
      detail: detail,
      nextStep: nextStepText(kind),
    );
```

  with

```dart
      failure: kind,
      detail: e.detail,
      nextStep: nextStepText(kind),
      presentedKey: e.presentedKey,
      jump: e.jump,
    );
```

  Check (must pass):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machines_repository_test.dart)
```

- [x] 4. Add the failing `SshLink` test: create `app/test/ssh_link_failed_test.dart` with exactly
  this content (style copied from `app/test/ssh_link_close_test.dart`,
  `closing_lets_the_worker_shut_its_connection_down`):

```dart
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/models/machine_profile.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/services/ssh_link.dart';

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
  test('a_changed_jump_host_key_reaches_the_app_with_the_presented_key', () async {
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
  }, timeout: const Timeout(Duration(seconds: 10)));

  test('a_changed_machine_key_reaches_the_app_with_the_presented_key', () async {
    final e = await _connectWith([
      'failed',
      'hostKeyChanged',
      'the machine presented a different host key',
      'ssh-ed25519:cc',
      false,
    ]);
    expect(e.presentedKey, 'ssh-ed25519:cc');
    expect(e.jump, isFalse);
  }, timeout: const Timeout(Duration(seconds: 10)));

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
}
```

  Check (the first two tests must FAIL with `presentedKey` null; the third passes):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/ssh_link_failed_test.dart) && echo "UNEXPECTED PASS" || echo "fails as expected"
```

- [x] 5. Main side of `SshLink`. In `app/lib/data/services/ssh_link.dart`, inside `case 'failed':`
  of `connect`, replace

```dart
          if (!ready.isCompleted) {
            ready.completeError(LinkError(kind, msg[2]! as String));
          }
```

  with

```dart
          if (!ready.isCompleted) {
            final detail = msg[2]! as String;
            ready.completeError(
              kind == LinkFailure.hostKeyChanged
                  ? LinkError.keyChanged(
                      detail,
                      presentedKey: msg[3] as String?,
                      jump: msg[4] == true,
                    )
                  : LinkError(kind, detail),
            );
          }
```

- [x] 6. Worker side (same file, in `_worker`). a. In `open(...)`, replace

```dart
      throw keyMismatch != null
          ? LinkError(
              LinkFailure.hostKeyChanged,
              '$keyMismatch presented a different host key',
            )
          : LinkError(LinkFailure.unreachable, '$e');
```

  with

```dart
      final jump = keyMismatch == 'the jump host';
      throw keyMismatch != null
          ? LinkError.keyChanged(
              '$keyMismatch presented a different host key',
              presentedKey: jump ? seenJumpKey : seenKey,
              jump: jump,
            )
          : LinkError(LinkFailure.unreachable, '$e');
```

  b. At the end of `_worker`, replace

```dart
    toMain.send(['failed', e.kind.name, e.detail]);
```

  with

```dart
    toMain.send(['failed', e.kind.name, e.detail, e.presentedKey, e.jump]);
```

  and replace

```dart
    toMain.send(['failed', LinkFailure.unreachable.name, '$e']);
```

  with

```dart
    toMain.send(['failed', LinkFailure.unreachable.name, '$e', null, false]);
```

  Check (must pass):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/ssh_link_failed_test.dart test/ssh_link_close_test.dart test/machines_repository_test.dart)
```

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/ssh_link_failed_test.dart test/ssh_link_close_test.dart test/machines_repository_test.dart test/machine_form_test.dart)
(cd app && flutter analyze) | tee /dev/stderr | grep -q 'No issues found!'
grep -q 'const LinkError.keyChanged(' app/lib/data/services/link.dart
grep -q "e.presentedKey, e.jump\]" app/lib/data/services/ssh_link.dart
grep -q "presentedKey: jump ? seenJumpKey : seenKey" app/lib/data/services/ssh_link.dart
grep -q 'final String? presentedKey;' app/lib/data/repositories/machines_repository.dart
grep -q 'yield\* _failed(e);' app/lib/data/repositories/machines_repository.dart
! grep -rn '// ignore' app/lib/data/services/link.dart app/lib/data/services/ssh_link.dart app/lib/data/repositories/machines_repository.dart
echo "plan 17 OK"
```
