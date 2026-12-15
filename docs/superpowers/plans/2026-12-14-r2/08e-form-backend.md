# 08e. The machine form proposes a backend; the person chooses

**Scope:** `app/lib/ui/machines/machine_form_view_model.dart`,
`app/lib/ui/machines/machine_form.dart`, `app/test/machine_form_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §A, fifth checkbox, last part: "the Test shows
what was found and proposes a choice, which the person confirms before Save; nothing is
switched silently, and a saved machine keeps its backend until the person changes it. Neither
found: the existing herdr-core install hint, plus 'or start tmux'."

**Prerequisites:** plans 08b, 08c and 08d are done. Proof (must print `ok`):

```sh
grep -q 'final BackendsFound? found;' app/lib/data/repositories/machines_repository.dart && grep -q 'enum MachineBackend' app/lib/data/models/machine_profile.dart && grep -q 'BackendsFound? found;' app/test/support/fakes.dart && echo ok
```

## Behaviour (rules)

1. The view model keeps `backend`: the edited machine's saved value, `hc` for a new machine.
   Only `chooseBackend(b)` changes it; a Test never does. `save()` stores it.
2. `found` is the `found` of the Test's last line that has one (`null` before a Test, or when
   the Test stopped before detection).
3. The form always shows "Agents from" and a `SegmentedButton<MachineBackend>`
   (`Key('backend-choice')`, segments `herdr-core`, `tmux`, `Both`), right after the herdr-core
   session field.
4. After a Test that found something, below the failure text (if any), `Key('found')` shows
   `MachineFormViewModel.foundText(found)`, then:
   - when the proposal differs from the chosen backend: a `TextButton` `Key('use-proposal')`
     `Use herdr-core` / `Use tmux` / `Use both` that calls `chooseBackend(proposal)`;
   - when nothing was found: `Or install tmux and start it, then choose tmux.` (the herdr-core
     install hint above it is the existing failure text).
5. `foundText` (exact, computed by the code below):

| Found | Text |
|---|---|
| herdr-core running | `Found herdr-core.` |
| tmux 3.5a, no server | `Found tmux 3.5a (no sessions yet).` |
| herdr-core not running, tmux with a server, no version | `Found herdr-core (not running) and tmux.` |
| nothing | `Found neither herdr-core nor tmux.` |

Do NOT run `dart format` on `machine_form.dart` or `machine_form_test.dart`: this formatter
re-wraps unrelated lines there; the code below is already formatted. The lint
`use_null_aware_elements` requires `?f.tmuxVersion` (a null-aware list element) in `foundText`;
keep it. The 7 new tests were run against exactly this code on 2026-12-15 and pass, as does the
whole suite.

## Steps

- [ ] 1. **Add the failing tests.** In `app/test/machine_form_test.dart`:
  - after `import 'package:pocket_herdr/data/repositories/machines_repository.dart';` add
    `import 'package:pocket_herdr/data/services/backends_found.dart';`
  - insert just before the line `void main() {`:

```dart
/// A link whose connect fails with [failure] (or succeeds), having found [found].
class _FoundLink extends FakeLink {
  _FoundLink(this.failure, BackendsFound found) {
    this.found = found;
  }
  final LinkFailure? failure;

  @override
  Future<void> connect(MachineProfile profile) async {
    if (failure != null) throw LinkError(failure!, 'x');
  }
}

const hcOnly = BackendsFound(hcInstalled: true, hcRunning: true);
const tmuxOnly = BackendsFound(tmuxInstalled: true, tmuxVersion: '3.5a');

/// A form whose Test finds [found], then fails with [failure] or succeeds.
MachineFormViewModel foundForm(
  BackendsFound found, {
  LinkFailure? failure,
  MachineProfile? editing,
}) => MachineFormViewModel(
  repository: MachinesRepository(
    store: MachineStore(MemorySecretStore()),
    linkFactory: () => _FoundLink(failure, found),
  ),
  editing: editing,
);

```

  - the file ends with the test `'the_jump_host_case_never_shows_the_machines_key'`, i.e. with

```dart
      expect(repository.machines.single.hostKey, was);
    });
  });
}
```

    Insert this between the last `  });` and the final `}`:

```dart
  group('backend', () {
    test('a_new_machine_starts_on_herdr_core_and_saves_the_choice', () async {
      final vm = viewModel();
      fillValid(vm);
      expect(vm.backend, MachineBackend.hc);
      vm.chooseBackend(MachineBackend.tmux);
      expect((await vm.save())!.backend, MachineBackend.tmux);
    });

    test('a_test_proposes_but_never_switches_the_backend', () async {
      final vm = foundForm(tmuxOnly, failure: LinkFailure.hcMissing);
      fillValid(vm);
      await vm.runTest();
      expect(vm.found, tmuxOnly);
      expect(vm.found!.proposal, MachineBackend.tmux);
      expect(vm.backend, MachineBackend.hc);
      expect((await vm.save())!.backend, MachineBackend.hc);
    });

    test('an_existing_machine_keeps_its_saved_backend', () async {
      final vm = foundForm(
        hcOnly,
        editing: desk.copyWith(backend: MachineBackend.tmux),
      );
      expect(vm.backend, MachineBackend.tmux);
      await vm.runTest();
      expect(vm.found!.proposal, MachineBackend.hc);
      expect(vm.backend, MachineBackend.tmux);
      expect((await vm.save())!.backend, MachineBackend.tmux);
    });

    test('what_was_found_reads_as_one_line', () {
      expect(
        MachineFormViewModel.foundText(hcOnly),
        'Found herdr-core.',
      );
      expect(
        MachineFormViewModel.foundText(tmuxOnly),
        'Found tmux 3.5a (no sessions yet).',
      );
      expect(
        MachineFormViewModel.foundText(
          const BackendsFound(
            hcInstalled: true,
            tmuxInstalled: true,
            tmuxServer: true,
          ),
        ),
        'Found herdr-core (not running) and tmux.',
      );
      expect(
        MachineFormViewModel.foundText(BackendsFound.none),
        'Found neither herdr-core nor tmux.',
      );
    });

    testWidgets('the_form_shows_what_was_found_and_the_person_confirms', (
      tester,
    ) async {
      final vm = foundForm(tmuxOnly, failure: LinkFailure.hcMissing);
      fillValid(vm);
      await tester.pumpWidget(MaterialApp(home: MachineForm(viewModel: vm)));
      expect(find.byKey(const Key('found')), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('test-button')));
      await tester.tap(find.byKey(const Key('test-button')));
      await tester.pumpAndSettle();
      expect(find.text('Found tmux 3.5a (no sessions yet).'), findsOneWidget);
      expect(vm.backend, MachineBackend.hc);
      await tester.ensureVisible(find.byKey(const Key('use-proposal')));
      expect(find.text('Use tmux'), findsOneWidget);
      await tester.tap(find.byKey(const Key('use-proposal')));
      await tester.pumpAndSettle();
      expect(vm.backend, MachineBackend.tmux);
      expect(find.byKey(const Key('use-proposal')), findsNothing);
      final choice = tester.widget<SegmentedButton<MachineBackend>>(
        find.byKey(const Key('backend-choice')),
      );
      expect(choice.selected, {MachineBackend.tmux});
    });

    testWidgets('the_choice_control_changes_the_backend', (tester) async {
      final vm = viewModel();
      fillValid(vm);
      await tester.pumpWidget(MaterialApp(home: MachineForm(viewModel: vm)));
      await tester.ensureVisible(find.byKey(const Key('backend-choice')));
      await tester.tap(find.text('Both'));
      await tester.pumpAndSettle();
      expect(vm.backend, MachineBackend.both);
    });

    testWidgets('neither_found_shows_the_install_hint_and_tmux', (
      tester,
    ) async {
      final vm = foundForm(BackendsFound.none, failure: LinkFailure.hcMissing);
      fillValid(vm);
      await tester.pumpWidget(MaterialApp(home: MachineForm(viewModel: vm)));
      await tester.ensureVisible(find.byKey(const Key('test-button')));
      await tester.tap(find.byKey(const Key('test-button')));
      await tester.pumpAndSettle();
      expect(
        find.text('Install herdr-core on this machine, then test again.'),
        findsOneWidget,
      );
      expect(find.text('Found neither herdr-core nor tmux.'), findsOneWidget);
      expect(
        find.text('Or install tmux and start it, then choose tmux.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('use-proposal')), findsNothing);
    });
  });
```

  Check: it fails to compile (`backend` is not defined on the view model):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machine_form_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **The view model.** In `app/lib/ui/machines/machine_form_view_model.dart`:
  - after `import '../../data/repositories/machines_repository.dart';` add
    `import '../../data/services/backends_found.dart';`
  - in the constructor replace `      hcSession = e.hcSession;` with

```dart
      hcSession = e.hcSession;
      _backend = e.backend;
```

  - replace `  AuthMode mode = AuthMode.generate;` with

```dart
  AuthMode mode = AuthMode.generate;
  MachineBackend _backend = MachineBackend.hc;
```

  - replace `  void useAuth(AuthMode m) => _set(() => mode = m);` with

```dart
  void useAuth(AuthMode m) => _set(() => mode = m);

  /// What pocketd serves: the saved machine's, changed only by [chooseBackend]. A Test
  /// proposes one but never switches it.
  MachineBackend get backend => _backend;

  void chooseBackend(MachineBackend b) => _set(() => _backend = b);

  /// What the last Test found on the machine, once it got that far.
  BackendsFound? get found => testSteps.map((s) => s.found).nonNulls.lastOrNull;

  /// What was found, in one line for the person.
  static String foundText(BackendsFound f) {
    final parts = [
      if (f.hcInstalled)
        f.hcRunning ? 'herdr-core' : 'herdr-core (not running)',
      if (f.tmuxInstalled)
        [
          'tmux',
          ?f.tmuxVersion,
          if (!f.tmuxServer) '(no sessions yet)',
        ].join(' '),
    ];
    return parts.isEmpty
        ? 'Found neither herdr-core nor tmux.'
        : 'Found ${parts.join(' and ')}.';
  }
```

  - in `_profile()` replace `      hcSession: _hcSession,` with

```dart
      hcSession: _hcSession,
      backend: _backend,
```

  Check: `grep -c 'backend: _backend,' app/lib/ui/machines/machine_form_view_model.dart` prints `1`.

- [ ] 3. **The form.** In `app/lib/ui/machines/machine_form.dart`:
  - replace `import '../../data/repositories/machines_repository.dart';` with

```dart
import '../../data/models/machine_profile.dart';
import '../../data/repositories/machines_repository.dart';
import '../../data/services/backends_found.dart';
```

  - replace (the end of the session field and the gap before Test)

```dart
                MachineField.hcSession,
              ),
              const SizedBox(height: 16),
```

    with

```dart
                MachineField.hcSession,
              ),
              const SizedBox(height: 8),
              Text(
                'Agents from',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              SegmentedButton<MachineBackend>(
                key: const Key('backend-choice'),
                showSelectedIcon: false,
                segments: [
                  for (final b in MachineBackend.values)
                    ButtonSegment(value: b, label: Text(_backendLabel(b))),
                ],
                selected: {vm.backend},
                onSelectionChanged: (s) => vm.chooseBackend(s.first),
              ),
              const SizedBox(height: 16),
```

  - replace `              if (vm.keyChange case final change?) _keyChange(change),` with

```dart
              if (vm.found case final f?) _found(f),
              if (vm.keyChange case final change?) _keyChange(change),
```

  - insert just before the line `  /// Both keys in full, a warning, and a hold to trust the new one.`:

```dart
  static String _backendLabel(MachineBackend b) => switch (b) {
    MachineBackend.hc => 'herdr-core',
    MachineBackend.tmux => 'tmux',
    MachineBackend.both => 'Both',
  };

  /// What the Test found, and what to choose: proposed, never switched for the person.
  Widget _found(BackendsFound f) {
    final proposal = f.proposal;
    return Padding(
      key: const Key('found'),
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(MachineFormViewModel.foundText(f)),
          if (proposal == null)
            const Text('Or install tmux and start it, then choose tmux.')
          else if (proposal != vm.backend)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('use-proposal'),
                onPressed: () => vm.chooseBackend(proposal),
                child: Text('Use ${_backendLabel(proposal).toLowerCase()}'),
              ),
            ),
        ],
      ),
    );
  }

```

  Check: every test in the file passes:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machine_form_test.dart)
```

- [ ] 4. **Format and analyze.** Run
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/ui/machines/machine_form_view_model.dart)`
  (only this file) then `(cd app && flutter analyze)`: `No issues found!`. Fix issues in the
  code; never add `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machine_form_test.dart)
(cd app && flutter test)
(cd app && dart format --output=none --set-exit-if-changed lib/ui/machines/machine_form_view_model.dart)
(cd app && flutter analyze)
grep -q "Key('backend-choice')" app/lib/ui/machines/machine_form.dart
grep -q "Key('use-proposal')" app/lib/ui/machines/machine_form.dart
grep -q "'Or install tmux and start it, then choose tmux.'" app/lib/ui/machines/machine_form.dart
grep -q 'void chooseBackend(MachineBackend b)' app/lib/ui/machines/machine_form_view_model.dart
grep -q 'backend: _backend,' app/lib/ui/machines/machine_form_view_model.dart
grep -q 'the_form_shows_what_was_found_and_the_person_confirms' app/test/machine_form_test.dart
! grep -rn 'ignore:' app/lib/ui/machines/machine_form.dart app/lib/ui/machines/machine_form_view_model.dart
echo "plan 08e ok"
```
