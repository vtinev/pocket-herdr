# 18a. `MachinesRepository.repin`: write one changed host key pin

Release plan §6, "View model" checkbox, repository half. The view model half is 18b.

**Scope:** `app/lib/data/repositories/machines_repository.dart`, `app/test/machines_repository_test.dart`.
Do not touch anything else. Do not commit.

## Prerequisites

Plan 17 is done. Proof (must print `ok`):

```sh
grep -q 'const LinkError.keyChanged(' app/lib/data/services/link.dart && grep -q 'final String? presentedKey;' app/lib/data/repositories/machines_repository.dart && echo ok
```

## Rules

1. New public enum `RepinResult { done, changed, failed }` in `machines_repository.dart`,
   directly above the doc comment of `class MachinesRepository`.
2. New method on `MachinesRepository`, directly above `Future<void> remove(String id) async {`:

```dart
Future<RepinResult> repin(
  MachineProfile tested, {
  required bool jump,
  required String presentedKey,
})
```

3. FIRST it re-reads the stored machines with `store.load()` (never the in-memory `_machines`
   map) and takes the one whose `id == tested.id`. If `store.load()` throws: return `failed`.
4. THEN it returns `changed`, writing nothing, when any of these hold: no stored machine with
   that id; its `host`, `port`, `user` or `jumpHost` differs from `tested`'s; its pin
   (`jumpHostKey` when `jump`, else `hostKey`) differs from `tested`'s same pin (the pin
   the form showed as "Was").
5. Otherwise it calls the existing `save(...)` with the STORED profile (not `tested`) and only
   that one pin replaced: `stored.copyWith(jumpHostKey: presentedKey)` when `jump`, else
   `stored.copyWith(hostKey: presentedKey)`. Why the stored profile: `tested` carries what
   is typed in the form (name, password), which is not saved by trusting a key. `save`
   fires `changes`, and the app reconnects the machine from that (app.dart `_connectChanged`).
6. If `save` throws: return `failed` (nothing changed in `machines`, since `save` writes the
   store first). Else return `done`.
7. `repin` never throws.

## Tests (computed against the real code with this plan applied: they pass)

`pinned` = id `m`, host `h`, user `u`, password `p`, `hostKey 'ssh-ed25519:aa'`,
`jumpHost 'me@bastion'`, `jumpHostKey 'ssh-ed25519:j1'`.

| Test | Stored before | Call | Result | Stored after |
|---|---|---|---|---|
| `writes_only_the_machines_pin` | `pinned` | `repin(pinned, jump: false, presentedKey: 'ssh-ed25519:bb')` | `done` | `hostKey bb`, `jumpHostKey j1`; `machines.single.hostKey` bb |
| `writes_only_the_jump_hosts_pin` | `pinned` | `jump: true, 'ssh-ed25519:j2'` | `done` | `jumpHostKey j2`, `hostKey aa` |
| `writes_nothing_but_the_pin_even_from_an_edited_form` | `pinned` | tested = pinned with name `typed`, password `new` | (done) | name `m`, password `p` |
| `refuses_when_the_stored_pin_is_not_the_one_shown` | pinned with `hostKey zz` | `jump: false` | `changed` | `hostKey zz` |
| `refuses_when_the_stored_address_changed` | pinned with host `other` | `jump: false` | `changed` | `hostKey aa` |
| `refuses_a_machine_that_is_not_saved` | nothing | `jump: false` | `changed` | store empty |
| `a_failed_write_keeps_the_old_pin` | `pinned`, then writes fail | `jump: false` | `failed` | `hostKey aa` in store and in `machines` |

The likely slip is saving `tested.copyWith(...)` instead of `stored.copyWith(...)`: the third
test catches it.

## Formatting and lint

Do NOT run `dart format` on folders (the repository is not fully formatted). Copy the
indentation shown. `flutter analyze` must say "No issues found!". Never add `// ignore:`.
`firstOrNull` is in `dart:core`; add no import for it.

## Steps

- [x] 1. Add the failing tests. In `app/test/machines_repository_test.dart`, append at the very end of
  the file (after the last `}` of `extension on DroppingLink`):

```dart

/// The secret store in memory, whose writes can be made to fail.
class FlakySecretStore extends MemorySecretStore {
  bool failWrites = false;

  @override
  Future<void> write(String key, String value) async {
    if (failWrites) throw StateError('keystore write failed');
    await super.write(key, value);
  }
}
```

  and insert this group directly above `  test('saving keeps machines sorted by name and lists them', () async {`:

```dart
  group('repin', () {
    const pinned = MachineProfile(
      id: 'm',
      name: 'm',
      host: 'h',
      user: 'u',
      auth: PasswordAuth('p'),
      hostKey: 'ssh-ed25519:aa',
      jumpHost: 'me@bastion',
      jumpHostKey: 'ssh-ed25519:j1',
    );

    test('writes_only_the_machines_pin', () async {
      final r = repo(() => ScriptedLink(null));
      await r.save(pinned);
      final result = await r.repin(
        pinned,
        jump: false,
        presentedKey: 'ssh-ed25519:bb',
      );
      expect(result, RepinResult.done);
      final stored = (await r.store.load()).single;
      expect(stored.hostKey, 'ssh-ed25519:bb');
      expect(stored.jumpHostKey, 'ssh-ed25519:j1');
      expect(r.machines.single.hostKey, 'ssh-ed25519:bb');
    });

    test('writes_only_the_jump_hosts_pin', () async {
      final r = repo(() => ScriptedLink(null));
      await r.save(pinned);
      final result = await r.repin(
        pinned,
        jump: true,
        presentedKey: 'ssh-ed25519:j2',
      );
      expect(result, RepinResult.done);
      final stored = (await r.store.load()).single;
      expect(stored.jumpHostKey, 'ssh-ed25519:j2');
      expect(stored.hostKey, 'ssh-ed25519:aa');
    });

    test('writes_nothing_but_the_pin_even_from_an_edited_form', () async {
      final r = repo(() => ScriptedLink(null));
      await r.save(pinned);
      // The form's profile has a new name and password typed, not saved.
      final tested = pinned.copyWith(name: 'typed', auth: const PasswordAuth('new'));
      await r.repin(tested, jump: false, presentedKey: 'ssh-ed25519:bb');
      final stored = (await r.store.load()).single;
      expect(stored.name, 'm');
      expect((stored.auth as PasswordAuth).password, 'p');
    });

    test('refuses_when_the_stored_pin_is_not_the_one_shown', () async {
      final r = repo(() => ScriptedLink(null));
      await r.save(pinned.copyWith(hostKey: 'ssh-ed25519:zz'));
      final result = await r.repin(
        pinned,
        jump: false,
        presentedKey: 'ssh-ed25519:bb',
      );
      expect(result, RepinResult.changed);
      expect((await r.store.load()).single.hostKey, 'ssh-ed25519:zz');
    });

    test('refuses_when_the_stored_address_changed', () async {
      final r = repo(() => ScriptedLink(null));
      await r.save(pinned.copyWith(host: 'other'));
      expect(
        await r.repin(pinned, jump: false, presentedKey: 'ssh-ed25519:bb'),
        RepinResult.changed,
      );
      expect((await r.store.load()).single.hostKey, 'ssh-ed25519:aa');
    });

    test('refuses_a_machine_that_is_not_saved', () async {
      final r = repo(() => ScriptedLink(null));
      expect(
        await r.repin(pinned, jump: false, presentedKey: 'ssh-ed25519:bb'),
        RepinResult.changed,
      );
      expect(await r.store.load(), isEmpty);
    });

    test('a_failed_write_keeps_the_old_pin', () async {
      final secrets = FlakySecretStore();
      final r = MachinesRepository(
        store: MachineStore(secrets),
        linkFactory: () => ScriptedLink(null),
      );
      await r.save(pinned);
      secrets.failWrites = true;
      expect(
        await r.repin(pinned, jump: false, presentedKey: 'ssh-ed25519:bb'),
        RepinResult.failed,
      );
      expect((await r.store.load()).single.hostKey, 'ssh-ed25519:aa');
      expect(r.machines.single.hostKey, 'ssh-ed25519:aa');
    });
  });

```

  Check (must FAIL to compile: `repin` / `RepinResult` not defined):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machines_repository_test.dart) && echo "UNEXPECTED PASS" || echo "fails as expected"
```

- [x] 2. Add the enum. In `app/lib/data/repositories/machines_repository.dart` replace the line

```dart
/// The saved machines, one live link to each, and the form's Test.
```

  with

```dart
/// What [MachinesRepository.repin] did.
enum RepinResult {
  /// The new key is saved.
  done,

  /// The stored machine is not the one that was tested any more: nothing written.
  changed,

  /// Reading or writing the stored machine failed: nothing written.
  failed,
}

/// The saved machines, one live link to each, and the form's Test.
```

- [x] 3. Add the method. In the same file, directly above `  Future<void> remove(String id) async {`, insert:

```dart
  /// Trust a host key that changed. Writes only the one pin ([jump]: the jump host's,
  /// else the machine's) of the stored machine [tested] was made from, and only while
  /// that stored machine still has the same address, port, user, jump host and pin.
  Future<RepinResult> repin(
    MachineProfile tested, {
    required bool jump,
    required String presentedKey,
  }) async {
    final MachineProfile? stored;
    try {
      stored = (await store.load()).where((p) => p.id == tested.id).firstOrNull;
    } on Object {
      return RepinResult.failed;
    }
    if (stored == null ||
        stored.host != tested.host ||
        stored.port != tested.port ||
        stored.user != tested.user ||
        stored.jumpHost != tested.jumpHost ||
        (jump ? stored.jumpHostKey : stored.hostKey) !=
            (jump ? tested.jumpHostKey : tested.hostKey)) {
      return RepinResult.changed;
    }
    try {
      await save(
        jump
            ? stored.copyWith(jumpHostKey: presentedKey)
            : stored.copyWith(hostKey: presentedKey),
      );
    } on Object {
      return RepinResult.failed;
    }
    return RepinResult.done;
  }

```

  Check (must pass):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machines_repository_test.dart)
```

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machines_repository_test.dart test/machine_form_test.dart)
(cd app && flutter analyze) | tee /dev/stderr | grep -q 'No issues found!'
grep -q '^enum RepinResult {' app/lib/data/repositories/machines_repository.dart
grep -q 'Future<RepinResult> repin(' app/lib/data/repositories/machines_repository.dart
grep -q 'stored.copyWith(hostKey: presentedKey)' app/lib/data/repositories/machines_repository.dart
grep -q 'stored.copyWith(jumpHostKey: presentedKey)' app/lib/data/repositories/machines_repository.dart
grep -q "group('repin'" app/test/machines_repository_test.dart
! grep -n '// ignore' app/lib/data/repositories/machines_repository.dart
echo "plan 18a OK"
```
