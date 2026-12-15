# 19. Machine form: the changed host key card

Release plan §6, "Form" and "Tests" checkboxes, and the last line of §6 (remove the
docs/TODO.md §5 line).

**Scope:** `app/lib/ui/machines/machine_form.dart`, `app/lib/data/repositories/machines_repository.dart`
(one string), `app/test/machine_form_test.dart`, `app/test/machines_repository_test.dart` (one string),
`docs/TODO.md` (remove one item). Do not touch anything else. Do not commit.

## Prerequisites

Plans 17, 18a and 18b are done. Proof (must print `ok`):

```sh
grep -q 'Future<void> trustNewKey() async' app/lib/ui/machines/machine_form_view_model.dart && grep -q "group('a changed host key'" app/test/machine_form_test.dart && grep -q 'Future<RepinResult> repin(' app/lib/data/repositories/machines_repository.dart && echo ok
```

## Rules

1. When `vm.keyChange` is not null, the form shows a card (`Key('key-change')`) directly
   under the failed Test line and its detail, before the Save button. In order:
   - `The machine's key changed` or, when `keyChange.jump`, `The jump host's key changed` (bold).
   - `Was` (muted), then `keyChange.pinned` (`Key('key-was')`); `Now` (muted), then
     `keyChange.presented` (`Key('key-now')`). Both keys are `SelectableText` in
     `Tk.fontMono`, with no `maxLines` and no `overflow`: they wrap and are never cut.
   - `Trust it only if you know why it changed, such as a reinstall.`
   - A `HoldButton` (`Key('trust-key')`, label `Trust the new key`, `enabled: vm.canTrustNewKey`,
     `onFire: vm.trustNewKey`). HoldButton draws its label as `Hold: <label>`, so the person
     reads `Hold: Trust the new key`. Do not put "Hold" in the label.
   - When `!vm.canTrustNewKey && !vm.trusting`: a muted line `Test again` under the hold.
2. No command is shown, and nothing else on the card writes anything. A tap (no hold) does nothing.
3. In the jump host case only the jump host's two keys are on screen; the machine's key never is.
4. `MachinesRepository.nextStepText(LinkFailure.hostKeyChanged)` becomes exactly
   `A key changed since the first connection. Compare the fingerprints before trusting the new one.`
5. Remove from `docs/TODO.md` §5 the three-line item that starts
   `- A changed machine or jump host key can only be re-trusted by removing the`.

## Tests (computed against the real code with this plan applied: they pass)

New `group('the changed key card', ...)` at the end of `app/test/machine_form_test.dart`,
using `KeyServer` and `keyForm` from plan 18b. Saved pin `was` =
`ssh-ed25519:00112233445566778899aabbccddeeff`, server key `now` =
`ssh-ed25519:ffeeddccbbaa99887766554433221100` (16-byte fingerprints, the worker's `type:hex`).
Hold gesture copied from `app/test/chat_screen_test.dart` (`endWith`, `startGesture` then
`pump(HoldButton.holdTime + 50 ms)`).

| Test | Expected |
|---|---|
| `shows_both_keys_in_full_and_the_warning` (300 dp wide) | title, `Was`, `Now`, both full keys, the warning line, `Hold: Trust the new key`, the new next step text; no overflow exception |
| `a_tap_without_the_hold_does_nothing` | after a tap: stored pin still `was`, only 1 connect, card still shown |
| `a_hold_trusts_the_new_key_and_tests_again` | stored pin `now`, 2 connects, card gone |
| `an_edit_after_the_test_disables_the_hold` | no `Test again` before the edit; after editing the address: `Test again` shown, hold disabled, a full hold writes nothing |
| `the_jump_host_case_never_shows_the_machines_key` | `The jump host's key changed`, `j1` and `j2` shown, neither machine key shown; a hold pins `j2` and leaves the machine pin `was` |

Plan 18b already tests, at view model level: leaving the form keeps the old pin, a failed
write keeps the old pin with the toast and keeps the card, a profile changed elsewhere is refused.

## Formatting and lint

Do NOT run `dart format` on folders (the repository is not fully formatted). Copy the
indentation shown. `flutter analyze` must say "No issues found!". Never add `// ignore:`.
`Tk.muted` is not a constant: write `TextStyle(color: Tk.muted)` without `const`, as shown.

## Steps

- [x] 1. Add the failing widget tests. In `app/test/machine_form_test.dart`:

  a. Replace the import line

```dart
import 'package:pocket_herdr/ui/machines/machine_form_view_model.dart';
```

  with

```dart
import 'package:pocket_herdr/ui/machines/machine_form_view_model.dart';
import 'package:pocket_herdr/ui/shell/hold_button.dart';
```

  b. At the end of `main()` (directly above its closing `}`, the last line of the file), insert:

```dart

  group('the changed key card', () {
    // 16 bytes of fingerprint, as the SSH worker writes it: `type:hex`.
    const was = 'ssh-ed25519:00112233445566778899aabbccddeeff';
    const now = 'ssh-ed25519:ffeeddccbbaa99887766554433221100';
    const saved = MachineProfile(
      id: 'm',
      name: 'Desk',
      host: 'desk.local',
      user: 'me',
      auth: PasswordAuth('pw'),
      hostKey: was,
    );

    Future<(MachineFormViewModel, MachinesRepository, KeyServer)> failedTest(
      WidgetTester tester, {
      MachineProfile profile = saved,
      List<String> jump = const [],
    }) async {
      final server = KeyServer(machine: [now], jump: jump);
      final (vm, repository, _, _) = await keyForm(server, saved: profile);
      await tester.pumpWidget(MaterialApp(home: MachineForm(viewModel: vm)));
      await tester.ensureVisible(find.byKey(const Key('test-button')));
      await tester.tap(find.byKey(const Key('test-button')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('trust-key')));
      await tester.pumpAndSettle();
      return (vm, repository, server);
    }

    Future<void> hold(WidgetTester tester) async {
      final g = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('trust-key'))),
      );
      await tester.pump();
      await tester.pump(HoldButton.holdTime + const Duration(milliseconds: 50));
      await g.up();
      await tester.pumpAndSettle();
    }

    testWidgets('shows_both_keys_in_full_and_the_warning', (tester) async {
      tester.view.physicalSize = const Size(600, 2400);
      tester.view.devicePixelRatio = 2; // 300 dp wide: the keys must wrap
      addTearDown(tester.view.reset);
      await failedTest(tester);
      expect(find.text("The machine's key changed"), findsOneWidget);
      expect(find.text('Was'), findsOneWidget);
      expect(find.text('Now'), findsOneWidget);
      expect(find.text(was), findsOneWidget);
      expect(find.text(now), findsOneWidget);
      expect(
        find.text(
          'Trust it only if you know why it changed, such as a reinstall.',
        ),
        findsOneWidget,
      );
      expect(find.text('Hold: Trust the new key'), findsOneWidget);
      expect(
        find.text(
          'A key changed since the first connection. Compare the fingerprints before trusting the new one.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull, reason: 'nothing overflows');
    });

    testWidgets('a_tap_without_the_hold_does_nothing', (tester) async {
      final (_, repository, server) = await failedTest(tester);
      await tester.tap(find.byKey(const Key('trust-key')));
      await tester.pumpAndSettle();
      expect(repository.machines.single.hostKey, was);
      expect(server.connects, 1, reason: 'no second Test');
      expect(find.byKey(const Key('key-change')), findsOneWidget);
      await tester.pump(const Duration(seconds: 3)); // the hint's timer
    });

    testWidgets('a_hold_trusts_the_new_key_and_tests_again', (tester) async {
      final (_, repository, server) = await failedTest(tester);
      await hold(tester);
      expect(repository.machines.single.hostKey, now);
      expect(server.connects, 2);
      expect(find.byKey(const Key('key-change')), findsNothing);
    });

    testWidgets('an_edit_after_the_test_disables_the_hold', (tester) async {
      final (_, repository, _) = await failedTest(tester);
      expect(find.text('Test again'), findsNothing);
      await tester.enterText(find.byKey(const Key('field-host')), 'other.local');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('trust-key')));
      await tester.pumpAndSettle();
      expect(find.text('Test again'), findsOneWidget);
      expect(
        tester.widget<HoldButton>(find.byKey(const Key('trust-key'))).enabled,
        isFalse,
      );
      await hold(tester);
      expect(repository.machines.single.hostKey, was);
    });

    testWidgets('the_jump_host_case_never_shows_the_machines_key', (
      tester,
    ) async {
      final (_, repository, _) = await failedTest(
        tester,
        profile: saved.copyWith(
          jumpHost: 'me@bastion',
          jumpHostKey: 'ssh-ed25519:j1',
        ),
        jump: ['ssh-ed25519:j2'],
      );
      expect(find.text("The jump host's key changed"), findsOneWidget);
      expect(find.text('ssh-ed25519:j1'), findsOneWidget);
      expect(find.text('ssh-ed25519:j2'), findsOneWidget);
      expect(find.text(now), findsNothing);
      expect(find.text(was), findsNothing);
      await hold(tester);
      expect(repository.machines.single.jumpHostKey, 'ssh-ed25519:j2');
      expect(repository.machines.single.hostKey, was);
    });
  });
```

  Check (must FAIL: `trust-key` not found):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machine_form_test.dart) && echo "UNEXPECTED PASS" || echo "fails as expected"
```

- [x] 2. New next step text. a. In `app/lib/data/repositories/machines_repository.dart` replace

```dart
      'A key changed since the first connection. Check it; to trust the new one, remove this machine and add it again.',
```

  with

```dart
      'A key changed since the first connection. Compare the fingerprints before trusting the new one.',
```

  b. In `app/test/machines_repository_test.dart` (test `the two next steps the person most needs are worded exactly`)
  make the same replacement of that one string.

  Check (must pass):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machines_repository_test.dart)
```

- [x] 3. The card. In `app/lib/ui/machines/machine_form.dart`:

  a. Replace

```dart
import '../../data/repositories/machines_repository.dart';
import 'machine_form_view_model.dart';
```

  with

```dart
import '../../data/repositories/machines_repository.dart';
import '../shell/hold_button.dart';
import '../theme/tokens.dart';
import 'machine_form_view_model.dart';
```

  b. Replace

```dart
                if (vm.testFailureDetail case final d? when d.isNotEmpty)
                  Text(d, style: Theme.of(context).textTheme.bodySmall),
              ],
```

  with

```dart
                if (vm.testFailureDetail case final d? when d.isNotEmpty)
                  Text(d, style: Theme.of(context).textTheme.bodySmall),
              ],
              if (vm.keyChange case final change?) _keyChange(change),
```

  c. Directly above `  List<Widget> _auth() => switch (vm.mode) {`, insert:

```dart
  /// Both keys in full, a warning, and a hold to trust the new one.
  Widget _keyChange(KeyChange change) {
    const mono = TextStyle(fontFamily: Tk.fontMono);
    final muted = TextStyle(color: Tk.muted);
    return Padding(
      key: const Key('key-change'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            change.jump
                ? "The jump host's key changed"
                : "The machine's key changed",
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text('Was', style: muted),
          SelectableText(
            change.pinned,
            key: const Key('key-was'),
            style: mono,
          ),
          const SizedBox(height: 4),
          Text('Now', style: muted),
          SelectableText(
            change.presented,
            key: const Key('key-now'),
            style: mono,
          ),
          const SizedBox(height: 8),
          const Text(
            'Trust it only if you know why it changed, such as a reinstall.',
          ),
          const SizedBox(height: 8),
          HoldButton(
            key: const Key('trust-key'),
            label: 'Trust the new key',
            enabled: vm.canTrustNewKey,
            onFire: vm.trustNewKey,
          ),
          if (!vm.canTrustNewKey && !vm.trusting)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Test again', style: muted),
            ),
        ],
      ),
    );
  }

```

  Check (must pass):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machine_form_test.dart test/machines_repository_test.dart)
```

- [x] 4. Remove the TODO line. In `docs/TODO.md`, under `## 5. Known gaps (small, deferred)`, delete
  exactly these three lines and nothing else:

```
- A changed machine or jump host key can only be re-trusted by removing the
  machine and adding it again (the hint says so); a "trust the new key" action
  with the fingerprint and a hold is a design decision.
```

  Check (must print nothing):

```sh
grep -n 're-trusted by removing' docs/TODO.md
```

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machine_form_test.dart test/machines_repository_test.dart test/ssh_link_failed_test.dart test/hold_button_test.dart)
(cd app && flutter analyze) | tee /dev/stderr | grep -q 'No issues found!'
grep -q "Key('trust-key')" app/lib/ui/machines/machine_form.dart
grep -q "label: 'Trust the new key'" app/lib/ui/machines/machine_form.dart
grep -q 'Trust it only if you know why it changed, such as a reinstall.' app/lib/ui/machines/machine_form.dart
grep -q 'Compare the fingerprints before trusting the new one.' app/lib/data/repositories/machines_repository.dart
! grep -q 'remove this machine and add it again' app/lib/data/repositories/machines_repository.dart app/test/machines_repository_test.dart
! grep -q 're-trusted by removing' docs/TODO.md
grep -q "group('the changed key card'" app/test/machine_form_test.dart
! grep -n '// ignore' app/lib/ui/machines/machine_form.dart
echo "plan 19 OK"
```
