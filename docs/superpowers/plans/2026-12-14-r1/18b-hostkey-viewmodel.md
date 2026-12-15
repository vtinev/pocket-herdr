# 18b. Machine form view model: `keyChange` and `trustNewKey()`

Release plan §6, "View model" checkbox, view model half. The form (UI) is plan 19.

**Scope:** `app/lib/ui/machines/machine_form_view_model.dart`, `app/lib/ui/machines/machines_screen.dart`,
`app/lib/app.dart` (one line), `app/test/machine_form_test.dart`. Do not touch anything else. Do not commit.

## Prerequisites

Plans 17 and 18a are done. Proof (must print `ok`):

```sh
grep -q 'const LinkError.keyChanged(' app/lib/data/services/link.dart && grep -q 'Future<RepinResult> repin(' app/lib/data/repositories/machines_repository.dart && echo ok
```

## Rules

1. New class `KeyChange { bool jump; String pinned; String presented; }` (const constructor,
   all required, named) in `machine_form_view_model.dart`, after `enum AuthMode`.
2. The view model takes an optional `Toasts? toasts` (from `app/lib/ui/shell/toast.dart`).
   `MachinesScreen` gains an optional `Toasts? toasts` and passes it on; `app.dart` passes
   `services.toasts`. Why: a failed trust says so in the app's one toast.
3. The view model keeps the saved machine's pins in two private fields `_hostKeyPin` and
   `_jumpKeyPin`, set from `editing` in the constructor. `_profile()` uses them where it used
   `e.hostKey` and `e.jumpHostKey`. Why: after a trust, the next Test and a later Save must
   use the new pin, and `editing` is final and still holds the old one.
4. `runTest()` FIRST clears the key change and remembers the profile it tests
   (`_tested = _profile()`), THEN runs the Test with that same profile. When a progress has
   `failure == LinkFailure.hostKeyChanged`, a non-null `presentedKey`, and the tested profile
   has the matching pin (`jumpHostKey` when `p.jump`, else `hostKey`) non-null, it sets
   `keyChange = KeyChange(jump: p.jump, pinned: <that pin>, presented: p.presentedKey)`.
   Any other result leaves `keyChange` null.
5. `bool get canTrustNewKey` is true only when ALL hold: `keyChange != null`; not `testing`;
   not `trusting`; `editing != null` (a saved machine); the tested profile's host, port,
   user and jumpHost equal `editing`'s; and they equal the form's current values
   (`host.trim()`, the parsed port, `user.trim()`, `jumpHost.trim()` or null when empty).
6. `Future<void> trustNewKey()` does nothing when `canTrustNewKey` is false. Otherwise it sets
   `trusting = true`, notifies, calls `repository.repin(_tested, jump: change.jump, presentedKey: change.presented)`,
   sets `trusting = false`, then:
   - `failed`: toast `The new key could not be saved. The old one is still trusted.`;
     `keyChange` stays (the card stays); notify.
   - `changed`: toast `This machine was changed meanwhile. Test again.`; `keyChange = null`; notify.
   - `done`: store the new key in `_jumpKeyPin` (jump) or `_hostKeyPin`; `keyChange = null`;
     notify; THEN `await runTest()`. A key that differs again on that Test sets a new
     `keyChange` by rule 4.
7. Nothing is written to the store unless `trustNewKey` gets `done` from `repin`. Leaving the
   form, or saving it without trusting, keeps the old pin.

## Tests (computed against the real code with this plan applied: they pass)

All in a new `group('a changed host key', ...)` at the end of `app/test/machine_form_test.dart`.
The fake `_KeyLink` checks pins like the SSH worker: jump host first; a changed jump key
throws before the machine key is seen. `KeyServer.machine` / `.jump` list the key shown on
connect 1, 2, ... (the last one repeats). Saved machine `desk`: host `desk.local`, user `me`,
password `pw`, `hostKey 'ssh-ed25519:aa'`.

| Test | Server keys | Actions | Expected |
|---|---|---|---|
| `the_failed_test_shows_both_keys` | machine `[bb]` | runTest | failure `hostKeyChanged`; keyChange `jump false, pinned aa, presented bb`; `canTrustNewKey` true |
| `trusting_writes_the_pin_and_tests_again` | `[bb]` | runTest, trustNewKey | stored hostKey `bb`; `connects == 2`; no failure; keyChange null; `save()` returns hostKey `bb` |
| `a_key_that_differs_again_is_a_new_change` | `[bb, cc]` | runTest, trustNewKey | stored `bb`; keyChange `pinned bb, presented cc` |
| `leaving_or_saving_without_trust_keeps_the_old_pin` | `[bb]` | runTest, save | stored `aa` before and after save |
| `an_edit_after_the_test_blocks_trust` | `[bb]` | runTest; each of host / port / user / jumpHost edited | `canTrustNewKey` false and trustNewKey writes nothing; restored values make it true again |
| `a_failed_write_keeps_the_old_pin_and_the_card` | `[bb]` | runTest, writes fail, trustNewKey | stored `aa`; toast text as rule 6; keyChange kept; `canTrustNewKey` true |
| `a_machine_changed_elsewhere_is_refused` | `[bb]` | runTest, repository saves hostKey `zz`, trustNewKey | stored `zz`; toast `This machine was changed meanwhile. Test again.`; keyChange null |
| `a_changed_jump_host_key_offers_only_the_jump_hosts_key` | machine `[bb]`, jump `[j2]`; saved with jumpHost `me@bastion`, jumpHostKey `j1` | runTest | keyChange `jump true, j1 → j2`; after trustNewKey: stored jumpHostKey `j2`, hostKey still `aa`; the re-Test shows keyChange `jump false, aa → bb` |
| `another_failure_offers_no_key` | `viewModel(failure: authFailed, editing: desk)` | runTest | keyChange null, `canTrustNewKey` false |

Likely slips the tests catch: using `editing.hostKey` in `_profile()` after a trust (second
and third tests fail with a second `hostKeyChanged` against `aa`); computing the shown pin
from `editing` instead of the tested profile (jump test).

## Formatting and lint

Do NOT run `dart format` on folders (the repository is not fully formatted). Copy the
indentation shown. `flutter analyze` must say "No issues found!". Never add `// ignore:`.
If analyze says an import is unused, remove that import.

## Steps

- [x] 1. Add the failing tests. In `app/test/machine_form_test.dart`:

  a. Replace the import line

```dart
import 'package:pocket_herdr/ui/machines/machine_form_view_model.dart';
```

  with

```dart
import 'package:pocket_herdr/ui/machines/machine_form_view_model.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';
```

  b. Directly above the line `MachineFormViewModel viewModel({`, insert:

```dart
/// The keys the machine and its jump host present, in the order of the connects.
class KeyServer {
  KeyServer({required this.machine, this.jump = const []});
  final List<String> machine;
  final List<String> jump;
  int connects = 0;
}

/// A link that checks the pins like the SSH worker: the jump host first, and a changed
/// jump host key stops it before the machine's key is seen.
class _KeyLink extends FakeLink {
  _KeyLink(this.server);
  final KeyServer server;
  String? _seen;

  @override
  Future<void> connect(MachineProfile profile) async {
    final at = server.connects;
    server.connects++;
    if (profile.jumpHost != null && server.jump.isNotEmpty) {
      final jumpKey = server.jump[at.clamp(0, server.jump.length - 1)];
      final pin = profile.jumpHostKey;
      if (pin != null && pin != jumpKey) {
        throw LinkError.keyChanged(
          'the jump host presented a different host key',
          presentedKey: jumpKey,
          jump: true,
        );
      }
    }
    final key = server.machine[at.clamp(0, server.machine.length - 1)];
    _seen = key;
    final pin = profile.hostKey;
    if (pin != null && pin != key) {
      throw LinkError.keyChanged(
        'the machine presented a different host key',
        presentedKey: key,
        jump: false,
      );
    }
  }

  @override
  String? get observedHostKey => _seen;
}

/// The secret store in memory, whose writes can be made to fail.
class _FlakySecrets extends MemorySecretStore {
  bool failWrites = false;

  @override
  Future<void> write(String key, String value) async {
    if (failWrites) throw StateError('keystore write failed');
    await super.write(key, value);
  }
}

const desk = MachineProfile(
  id: 'm',
  name: 'Desk',
  host: 'desk.local',
  user: 'me',
  auth: PasswordAuth('pw'),
  hostKey: 'ssh-ed25519:aa',
);

/// A saved [saved] machine open in the form, its link talking to [server].
Future<(MachineFormViewModel, MachinesRepository, Toasts, _FlakySecrets)>
keyForm(KeyServer server, {MachineProfile saved = desk}) async {
  final secrets = _FlakySecrets();
  final repository = MachinesRepository(
    store: MachineStore(secrets),
    linkFactory: () => _KeyLink(server),
  );
  await repository.save(saved);
  final toasts = Toasts();
  return (
    MachineFormViewModel(
      repository: repository,
      editing: saved,
      toasts: toasts,
    ),
    repository,
    toasts,
    secrets,
  );
}

```

  c. At the end of `main()` (directly above its closing `}`, the last line of the file), insert:

```dart

  group('a changed host key', () {
    test('the_failed_test_shows_both_keys', () async {
      final (vm, _, _, _) = await keyForm(
        KeyServer(machine: ['ssh-ed25519:bb']),
      );
      await vm.runTest();
      expect(vm.testFailure, LinkFailure.hostKeyChanged);
      final change = vm.keyChange!;
      expect(change.jump, isFalse);
      expect(change.pinned, 'ssh-ed25519:aa');
      expect(change.presented, 'ssh-ed25519:bb');
      expect(vm.canTrustNewKey, isTrue);
    });

    test('trusting_writes_the_pin_and_tests_again', () async {
      final server = KeyServer(machine: ['ssh-ed25519:bb']);
      final (vm, repository, _, _) = await keyForm(server);
      await vm.runTest();
      await vm.trustNewKey();
      expect(repository.machines.single.hostKey, 'ssh-ed25519:bb');
      expect(server.connects, 2, reason: 'the Test ran again');
      expect(vm.testFailure, isNull);
      expect(vm.keyChange, isNull);
      // Saving the form afterwards keeps the new pin.
      expect((await vm.save())!.hostKey, 'ssh-ed25519:bb');
    });

    test('a_key_that_differs_again_is_a_new_change', () async {
      final (vm, repository, _, _) = await keyForm(
        KeyServer(machine: ['ssh-ed25519:bb', 'ssh-ed25519:cc']),
      );
      await vm.runTest();
      await vm.trustNewKey();
      expect(repository.machines.single.hostKey, 'ssh-ed25519:bb');
      expect(vm.keyChange!.pinned, 'ssh-ed25519:bb');
      expect(vm.keyChange!.presented, 'ssh-ed25519:cc');
    });

    test('leaving_or_saving_without_trust_keeps_the_old_pin', () async {
      final (vm, repository, _, _) = await keyForm(
        KeyServer(machine: ['ssh-ed25519:bb']),
      );
      await vm.runTest();
      expect(repository.machines.single.hostKey, 'ssh-ed25519:aa');
      expect((await vm.save())!.hostKey, 'ssh-ed25519:aa');
      expect(repository.machines.single.hostKey, 'ssh-ed25519:aa');
    });

    test('an_edit_after_the_test_blocks_trust', () async {
      final (vm, repository, _, _) = await keyForm(
        KeyServer(machine: ['ssh-ed25519:bb']),
      );
      await vm.runTest();
      for (final edit in <void Function()>[
        () => vm.host = 'other.local',
        () => vm.portText = '2222',
        () => vm.user = 'root',
        () => vm.jumpHost = 'me@bastion',
      ]) {
        edit();
        expect(vm.canTrustNewKey, isFalse);
        await vm.trustNewKey();
        expect(repository.machines.single.hostKey, 'ssh-ed25519:aa');
        vm
          ..host = 'desk.local'
          ..portText = '22'
          ..user = 'me'
          ..jumpHost = '';
        expect(vm.canTrustNewKey, isTrue);
      }
    });

    test('a_failed_write_keeps_the_old_pin_and_the_card', () async {
      final (vm, repository, toasts, secrets) = await keyForm(
        KeyServer(machine: ['ssh-ed25519:bb']),
      );
      await vm.runTest();
      secrets.failWrites = true;
      await vm.trustNewKey();
      expect(repository.machines.single.hostKey, 'ssh-ed25519:aa');
      expect(
        toasts.message,
        'The new key could not be saved. The old one is still trusted.',
      );
      expect(vm.keyChange, isNotNull);
      expect(vm.canTrustNewKey, isTrue);
    });

    test('a_machine_changed_elsewhere_is_refused', () async {
      final (vm, repository, toasts, _) = await keyForm(
        KeyServer(machine: ['ssh-ed25519:bb']),
      );
      await vm.runTest();
      await repository.save(desk.copyWith(hostKey: 'ssh-ed25519:zz'));
      await vm.trustNewKey();
      expect(repository.machines.single.hostKey, 'ssh-ed25519:zz');
      expect(toasts.message, 'This machine was changed meanwhile. Test again.');
      expect(vm.keyChange, isNull);
    });

    test('a_changed_jump_host_key_offers_only_the_jump_hosts_key', () async {
      final server = KeyServer(
        machine: ['ssh-ed25519:bb'],
        jump: ['ssh-ed25519:j2'],
      );
      final (vm, repository, _, _) = await keyForm(
        server,
        saved: desk.copyWith(
          jumpHost: 'me@bastion',
          jumpHostKey: 'ssh-ed25519:j1',
        ),
      );
      await vm.runTest();
      expect(vm.keyChange!.jump, isTrue);
      expect(vm.keyChange!.pinned, 'ssh-ed25519:j1');
      expect(vm.keyChange!.presented, 'ssh-ed25519:j2');
      await vm.trustNewKey();
      final stored = repository.machines.single;
      expect(stored.jumpHostKey, 'ssh-ed25519:j2');
      expect(stored.hostKey, 'ssh-ed25519:aa', reason: 'never pinned unseen');
      // The machine's own key is checked on the Test that follows.
      expect(vm.keyChange!.jump, isFalse);
      expect(vm.keyChange!.pinned, 'ssh-ed25519:aa');
      expect(vm.keyChange!.presented, 'ssh-ed25519:bb');
    });

    test('another_failure_offers_no_key', () async {
      final vm = viewModel(failure: LinkFailure.authFailed, editing: desk);
      await vm.runTest();
      expect(vm.keyChange, isNull);
      expect(vm.canTrustNewKey, isFalse);
    });
  });
```

  Check (must FAIL to compile: `toasts`, `keyChange`, `trustNewKey` not defined):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machine_form_test.dart) && echo "UNEXPECTED PASS" || echo "fails as expected"
```

- [x] 2. `KeyChange` and the import. In `app/lib/ui/machines/machine_form_view_model.dart`:

  a. Replace

```dart
import '../../data/services/link.dart';
```

  with

```dart
import '../../data/services/link.dart';
import '../shell/toast.dart';
```

  b. Replace

```dart
enum AuthMode { generate, importKey, password }
```

  with

```dart
enum AuthMode { generate, importKey, password }

/// A pinned host key that did not match on the last Test.
class KeyChange {
  const KeyChange({
    required this.jump,
    required this.pinned,
    required this.presented,
  });

  /// True when it is the jump host's key; else the machine's.
  final bool jump;

  /// The key trusted until now (`type:hex`).
  final String pinned;

  /// The key presented instead (`type:hex`).
  final String presented;
}
```

- [x] 3. Constructor, fields, `_profile()`. Same file.

  a. Replace

```dart
  MachineFormViewModel({required this.repository, this.editing}) {
    final e = editing;
    if (e != null) {
      name = e.name;
```

  with

```dart
  MachineFormViewModel({required this.repository, this.editing, this.toasts}) {
    final e = editing;
    if (e != null) {
      _hostKeyPin = e.hostKey;
      _jumpKeyPin = e.jumpHostKey;
      name = e.name;
```

  b. Replace

```dart
  final MachinesRepository repository;
  final MachineProfile? editing;
```

  with

```dart
  final MachinesRepository repository;
  final MachineProfile? editing;
  final Toasts? toasts;
```

  c. Replace the line `  String? _testHostKey;` with

```dart
  String? _testHostKey;

  /// The saved machine's pins, changed only by [trustNewKey].
  String? _hostKeyPin;
  String? _jumpKeyPin;

  /// The profile the last Test was run with.
  MachineProfile? _tested;

  /// A pinned key that did not match on the last Test, until it is trusted or tested again.
  KeyChange? get keyChange => _keyChange;
  KeyChange? _keyChange;

  /// True while [trustNewKey] writes the new key.
  bool trusting = false;
```

  d. In `_profile()` replace

```dart
      hostKey: sameAddress ? e.hostKey : _testHostKey,
      // Pinned on the first connection; a new jump host is not trusted with the old key.
      jumpHostKey: e != null && e.jumpHost == _jumpHost.trim()
          ? e.jumpHostKey
          : null,
```

  with

```dart
      hostKey: sameAddress ? _hostKeyPin : _testHostKey,
      // Pinned on the first connection; a new jump host is not trusted with the old key.
      jumpHostKey: e != null && e.jumpHost == _jumpHost.trim()
          ? _jumpKeyPin
          : null,
```

- [x] 4. `runTest()`. Same file, replace

```dart
    testing = true;
    testSteps = const [];
    notifyListeners();
    try {
      await for (final p in repository.test(_profile())) {
        testSteps = [...testSteps.where((s) => s.step != p.step), p];
        if (p.hostKey != null) {
          _testHostKey = p.hostKey;
        }
        notifyListeners();
```

  with

```dart
    testing = true;
    testSteps = const [];
    _keyChange = null;
    final tested = _tested = _profile();
    notifyListeners();
    try {
      await for (final p in repository.test(tested)) {
        testSteps = [...testSteps.where((s) => s.step != p.step), p];
        if (p.hostKey != null) {
          _testHostKey = p.hostKey;
        }
        final presented = p.presentedKey;
        final pinned = p.jump ? tested.jumpHostKey : tested.hostKey;
        if (p.failure == LinkFailure.hostKeyChanged &&
            presented != null &&
            pinned != null) {
          _keyChange = KeyChange(
            jump: p.jump,
            pinned: pinned,
            presented: presented,
          );
        }
        notifyListeners();
```

- [x] 5. `canTrustNewKey` and `trustNewKey()`. Same file, directly above
  `  /// Save the machine. \`null\` (and nothing saved) when a field is invalid.`, insert:

```dart
  /// True when the new key can be trusted now: a saved machine, a [keyChange], and the
  /// address, port, user and jump host are still the tested ones, in the form and in
  /// the saved machine.
  bool get canTrustNewKey {
    final t = _tested;
    final e = editing;
    final jump = _jumpHost.trim();
    return _keyChange != null &&
        !testing &&
        !trusting &&
        t != null &&
        e != null &&
        t.host == e.host &&
        t.port == e.port &&
        t.user == e.user &&
        t.jumpHost == e.jumpHost &&
        t.host == _host.trim() &&
        t.port == _port &&
        t.user == _user.trim() &&
        t.jumpHost == (jump.isEmpty ? null : jump);
  }

  /// Trust the key in [keyChange]: write only that one pin, then Test again.
  Future<void> trustNewKey() async {
    final change = _keyChange;
    final tested = _tested;
    if (change == null || tested == null || !canTrustNewKey) return;
    trusting = true;
    notifyListeners();
    final result = await repository.repin(
      tested,
      jump: change.jump,
      presentedKey: change.presented,
    );
    trusting = false;
    switch (result) {
      case RepinResult.failed:
        toasts?.show(
          'The new key could not be saved. The old one is still trusted.',
        );
        notifyListeners();
      case RepinResult.changed:
        _keyChange = null;
        toasts?.show('This machine was changed meanwhile. Test again.');
        notifyListeners();
      case RepinResult.done:
        if (change.jump) {
          _jumpKeyPin = change.presented;
        } else {
          _hostKeyPin = change.presented;
        }
        _keyChange = null;
        notifyListeners();
        await runTest();
    }
  }

```

  Check (must pass):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machine_form_test.dart)
```

- [x] 6. Pass the toasts in. a. In `app/lib/ui/machines/machines_screen.dart` replace

```dart
import 'machine_form.dart';
```

  with

```dart
import '../shell/toast.dart';
import 'machine_form.dart';
```

  then replace

```dart
  const MachinesScreen({super.key, required this.repository});

  final MachinesRepository repository;
```

  with

```dart
  const MachinesScreen({super.key, required this.repository, this.toasts});

  final MachinesRepository repository;
  final Toasts? toasts;
```

  then replace

```dart
            repository: repository,
            editing: machine,
          ),
```

  with

```dart
            repository: repository,
            editing: machine,
            toasts: toasts,
          ),
```

  b. In `app/lib/app.dart` replace the single line

```dart
          machines: MachinesScreen(repository: services.machines),
```

  with

```dart
          machines: MachinesScreen(
            repository: services.machines,
            toasts: services.toasts,
          ),
```

  Check (must say "No issues found!"):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter analyze)
```

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machine_form_test.dart test/machines_repository_test.dart test/ssh_link_failed_test.dart)
(cd app && flutter analyze) | tee /dev/stderr | grep -q 'No issues found!'
grep -q '^class KeyChange {' app/lib/ui/machines/machine_form_view_model.dart
grep -q 'bool get canTrustNewKey' app/lib/ui/machines/machine_form_view_model.dart
grep -q 'Future<void> trustNewKey() async' app/lib/ui/machines/machine_form_view_model.dart
grep -q 'hostKey: sameAddress ? _hostKeyPin : _testHostKey,' app/lib/ui/machines/machine_form_view_model.dart
grep -q 'toasts: toasts,' app/lib/ui/machines/machines_screen.dart
grep -q 'toasts: services.toasts,' app/lib/app.dart
grep -q "group('a changed host key'" app/test/machine_form_test.dart
! grep -n '// ignore' app/lib/ui/machines/machine_form_view_model.dart app/lib/ui/machines/machines_screen.dart
echo "plan 18b OK"
```
