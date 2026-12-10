import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/models/machine_profile.dart';
import 'package:pocket_herdr/data/repositories/machines_repository.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/services/machine_store.dart';
import 'package:pocket_herdr/ui/machines/machine_form.dart';
import 'package:pocket_herdr/ui/machines/machine_form_view_model.dart';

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
}
