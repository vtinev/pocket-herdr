import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/models/machine_profile.dart';
import 'package:pocketdevdesk/data/repositories/machines_repository.dart';
import 'package:pocketdevdesk/data/services/backends_found.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/services/machine_store.dart';
import 'package:pocketdevdesk/ui/machines/machine_form.dart';
import 'package:pocketdevdesk/ui/machines/machine_form_view_model.dart';
import 'package:pocketdevdesk/ui/machines/wsl_help.dart';
import 'package:pocketdevdesk/ui/machines/backend_icon.dart';
import 'package:pocketdevdesk/ui/ai/ai.dart';
import 'package:pocketdevdesk/ui/shell/hold_button.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';

import 'support/fakes.dart';
import 'support/memory_store.dart';

class _Link extends FakeLink {
  _Link(this.failure);
  final LinkFailure? failure;

  @override
  Future<void> connect(MachineProfile profile) async {
    if (failure != null) throw LinkError(failure!, 'x');
  }

  @override
  String? get observedHostKey => 'ssh-ed25519:aa';
}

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

MachineFormViewModel viewModel({
  LinkFailure? failure,
  MachineProfile? editing,
}) => MachineFormViewModel(
  repository: MachinesRepository(
    store: MachineStore(MemorySecretStore()),
    linkFactory: () => _Link(failure),
  ),
  editing: editing,
);

void fillValid(MachineFormViewModel vm) {
  vm
    ..name = 'Desk'
    ..host = 'desk.local'
    ..portText = '22'
    ..user = 'me'
    ..useAuth(AuthMode.password)
    ..password = 'pw';
}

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

void main() {
  test('port_out_of_range_is_rejected', () {
    final vm = viewModel()..portText = '0';
    expect(vm.errorFor(MachineField.port), isNotNull);
    for (final bad in ['65536', '-1', 'ssh', '', '22.5', '99999999999']) {
      vm.portText = bad;
      expect(vm.errorFor(MachineField.port), isNotNull, reason: bad);
    }
    for (final ok in ['1', '22', '65535']) {
      vm.portText = ok;
      expect(vm.errorFor(MachineField.port), isNull, reason: ok);
    }
  });

  test('an address with a scheme or path is rejected with a hint', () {
    final vm = viewModel();
    for (final bad in [
      'http://192.168.50.33',
      'ssh://host',
      'host/path',
      'host:22',
      'a b',
      '',
    ]) {
      vm.host = bad;
      expect(vm.errorFor(MachineField.host), isNotNull, reason: bad);
    }
    vm.host = 'http://192.168.50.33';
    expect(vm.errorFor(MachineField.host), contains('without http://'));
    for (final ok in [
      '192.168.50.33',
      'my-pc.local',
      'host.example.com',
      'fe80::1',
    ]) {
      vm.host = ok;
      expect(vm.errorFor(MachineField.host), isNull, reason: ok);
    }
  });

  test('the hc session is validated like the helper validates it', () {
    final vm = viewModel();
    for (final bad in ['', 'a/b', '../x', 'a b', 'x' * 65, 'sess.ion']) {
      vm.hcSession = bad;
      expect(vm.errorFor(MachineField.hcSession), isNotNull, reason: bad);
    }
    for (final ok in ['default', 'dev-1', 'my_session', 'x' * 64]) {
      vm.hcSession = ok;
      expect(vm.errorFor(MachineField.hcSession), isNull, reason: ok);
    }
  });

  test(
    'save is refused until the form is valid, and says which fields',
    () async {
      final vm = viewModel();
      expect(vm.valid, isFalse);
      expect(await vm.save(), isNull);
      expect(
        vm.invalidFields,
        containsAll([
          MachineField.name,
          MachineField.host,
          MachineField.user,
          MachineField.auth,
        ]),
      );
      fillValid(vm);
      expect(vm.valid, isTrue);
      final saved = await vm.save();
      expect(saved!.name, 'Desk');
      expect(vm.repository.machines.single.id, saved.id);
    },
  );

  test('form_keeps_typed_values_after_failed_test', () async {
    final vm = viewModel(failure: LinkFailure.authFailed);
    fillValid(vm);
    vm.jumpHost = 'jump@bastion';
    await vm.runTest();
    expect(vm.testFailure, LinkFailure.authFailed);
    expect(vm.testFailureText, isNotEmpty);
    expect(
      (vm.name, vm.host, vm.portText, vm.user, vm.password, vm.jumpHost),
      ('Desk', 'desk.local', '22', 'me', 'pw', 'jump@bastion'),
    );
    // A failed test does not block saving: the person may be fixing the machine next.
    expect(await vm.save(), isNotNull);
  });

  test('a good test remembers the host key and saving keeps it', () async {
    final vm = viewModel();
    fillValid(vm);
    await vm.runTest();
    expect(vm.testFailure, isNull);
    final saved = (await vm.save())!;
    expect(saved.hostKey, 'ssh-ed25519:aa');
  });

  test('a_key_tested_at_another_address_is_not_pinned', () async {
    final vm = viewModel();
    fillValid(vm);
    await vm.runTest();
    vm.host = 'other.local';
    expect((await vm.save())!.hostKey, isNull);
    vm.host = 'desk.local';
    vm.jumpHost = 'me@bastion';
    expect((await vm.save())!.hostKey, isNull, reason: 'another route');
    vm.jumpHost = '';
    expect((await vm.save())!.hostKey, 'ssh-ed25519:aa');
  });

  test('a_failed_test_forgets_the_key_of_the_test_before', () async {
    LinkFailure? failure;
    final vm = MachineFormViewModel(
      repository: MachinesRepository(
        store: MachineStore(MemorySecretStore()),
        linkFactory: () => _Link(failure),
      ),
    );
    fillValid(vm);
    await vm.runTest();
    expect((await vm.save())!.hostKey, 'ssh-ed25519:aa');
    failure = LinkFailure.unreachable;
    await vm.runTest();
    expect((await vm.save())!.hostKey, isNull);
  });

  test(
    'generating a key shows the public line and makes the form valid',
    () async {
      final vm = viewModel()
        ..name = 'Desk'
        ..host = 'desk.local'
        ..portText = '22'
        ..user = 'me';
      await vm.generateKey();
      expect(vm.publicKeyLine, startsWith('ssh-ed25519 '));
      expect(vm.valid, isTrue);
      expect((await vm.save())!.auth, isA<KeyAuth>());
    },
  );

  test('importing text that is not a key is rejected, not saved', () {
    final vm = viewModel();
    fillValid(vm);
    vm
      ..useAuth(AuthMode.importKey)
      ..privateKeyText = 'hello';
    expect(vm.errorFor(MachineField.auth), isNotNull);
    expect(vm.valid, isFalse);
  });

  testWidgets(
    'the WSL steps stay closed until asked, and open when unreachable',
    (tester) async {
      final vm = viewModel(failure: LinkFailure.unreachable);
      await tester.pumpWidget(MaterialApp(home: MachineForm(viewModel: vm)));
      expect(find.text('Connecting to WSL on Windows?'), findsOneWidget);
      expect(find.text(WslHelp.firewallCommand), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('wsl-help-toggle')));
      await tester.tap(find.byKey(const Key('wsl-help-toggle')));
      await tester.pumpAndSettle();
      expect(find.text(WslHelp.firewallCommand), findsOneWidget);
      await tester.tap(find.byKey(const Key('wsl-help-toggle')));
      await tester.pumpAndSettle();
      expect(find.text(WslHelp.firewallCommand), findsNothing);

      fillValid(vm);
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('test-button')));
      await tester.tap(find.byKey(const Key('test-button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('WSL on Windows needs'), findsOneWidget);
      expect(find.text(WslHelp.firewallCommand), findsOneWidget);
    },
  );

  testWidgets('the form shows the failure and keeps what was typed', (
    tester,
  ) async {
    final vm = viewModel(failure: LinkFailure.hcMissing);
    await tester.pumpWidget(MaterialApp(home: MachineForm(viewModel: vm)));
    await tester.enterText(find.byKey(const Key('field-name')), 'Desk');
    await tester.enterText(find.byKey(const Key('field-host')), 'desk.local');
    await tester.enterText(find.byKey(const Key('field-user')), 'me');
    await tester.tap(find.text('Password'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('field-password')));
    await tester.enterText(find.byKey(const Key('field-password')), 'pw');
    await tester.ensureVisible(find.byKey(const Key('test-button')));
    await tester.tap(find.byKey(const Key('test-button')));
    await tester.pumpAndSettle();
    expect(
      find.text('Install herdr-core on this machine, then test again.'),
      findsOneWidget,
    );
    String typed(String key) =>
        tester.widget<TextField>(find.byKey(Key(key))).controller!.text;
    expect(typed('field-name'), 'Desk');
    expect(typed('field-host'), 'desk.local');
    expect(typed('field-user'), 'me');
  });

  test('a_new_jump_host_is_not_trusted_with_the_old_ones_key', () async {
    const pinned = MachineProfile(
      id: 'm',
      name: 'Desk',
      host: 'desk.local',
      user: 'me',
      auth: PasswordAuth('pw'),
      jumpHost: 'me@bastion',
      jumpHostKey: 'ssh-ed25519:jj',
    );
    final same = viewModel(editing: pinned);
    expect((await same.save())!.jumpHostKey, 'ssh-ed25519:jj');
    final moved = viewModel(editing: pinned)..jumpHost = 'me@other';
    expect((await moved.save())!.jumpHostKey, isNull);
  });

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
      await tester.enterText(
        find.byKey(const Key('field-host')),
        'other.local',
      );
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

    test('ovchar_says_whether_its_sessions_outlive_a_logout', () {
      final f = BackendsFound.parse(
        '{"hc":{"installed":false},"tmux":{"installed":false},'
        '"ovchar":{"running":false,"logout":"ends",'
        '"logout_reason":"logind kills user processes at logout."}}',
      );
      expect(
        MachineFormViewModel.ovcharLogoutText(f),
        'Ovchar sessions end when you log out. '
        'logind kills user processes at logout.',
      );
      expect(
        MachineFormViewModel.ovcharLogoutText(
          BackendsFound.parse('{"ovchar":{"logout":"keeps"}}'),
        ),
        'Ovchar sessions keep running after you log out.',
      );
      expect(MachineFormViewModel.ovcharLogoutText(BackendsFound.none), isNull);
    });

    test('what_was_found_reads_as_one_line', () {
      expect(MachineFormViewModel.foundText(hcOnly), 'Found herdr-core.');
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
      final choice = tester.widget<BackendChoice>(
        find.byKey(const Key('backend-choice')),
      );
      expect(choice.selected, MachineBackend.tmux);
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

    testWidgets('each_source_shows_its_icon_and_name_and_ovchar_is_marked', (
      tester,
    ) async {
      final vm = viewModel();
      await tester.pumpWidget(MaterialApp(home: MachineForm(viewModel: vm)));
      for (final b in MachineBackend.values) {
        final row = find.byKey(Key('backend-${b.flag}'));
        await tester.ensureVisible(row);
        expect(
          find.descendant(of: row, matching: find.byType(BackendIcon)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: row, matching: find.text(b.label)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: row, matching: find.byType(AiExperimentalPill)),
          b == MachineBackend.ovchar ? findsOneWidget : findsNothing,
        );
      }
      await tester.tap(find.byKey(const Key('backend-ovchar')));
      await tester.pumpAndSettle();
      expect(vm.backend, MachineBackend.ovchar);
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
}
