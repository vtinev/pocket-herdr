import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/models/machine_profile.dart';
import 'package:pocketdevdesk/data/services/machine_store.dart';

import 'support/memory_store.dart';

MachineProfile profile(String id, {MachineAuth? auth}) => MachineProfile(
  id: id,
  name: 'work $id',
  host: 'work.example.com',
  user: 'me',
  port: 2200,
  auth: auth ?? const KeyAuth(privateKeyPem: 'SECRET-PEM', passphrase: 'pp'),
  jumpHost: 'jump@bastion',
  hcSession: 'dev',
  hostKey: 'ssh-ed25519:ab',
);

void main() {
  test('profile_roundtrips_through_secure_storage_only', () async {
    final secrets = MemorySecretStore();
    final store = MachineStore(secrets);
    await store.save(profile('a'));
    await store.save(profile('b', auth: const PasswordAuth('hunter2')));

    final loaded = await MachineStore(secrets).load();
    expect(loaded.map((p) => p.toJson()), [
      profile('a').toJson(),
      profile('b', auth: const PasswordAuth('hunter2')).toJson(),
    ]);
    // Everything, secrets included, lives in the secure store and nowhere else.
    expect(secrets.entries.keys.every((k) => k.startsWith('machine.')), isTrue);
    expect(secrets.entries.values.join(), contains('SECRET-PEM'));
  });

  test('saving again replaces, removing deletes', () async {
    final secrets = MemorySecretStore();
    final store = MachineStore(secrets);
    await store.save(profile('a'));
    await store.save(profile('a').copyWith(name: 'renamed'));
    expect((await store.load()).single.name, 'renamed');
    await store.remove('a');
    expect(await store.load(), isEmpty);
    expect(secrets.entries, isEmpty);
  });

  test(
    'an entry that cannot be read is reported and kept, never dropped',
    () async {
      final secrets = MemorySecretStore();
      secrets.entries['machine.bad'] = jsonEncode({'v': 99});
      secrets.entries['machine.junk'] = 'not json';
      secrets.entries['unrelated'] = 'x';
      final store = MachineStore(secrets);
      await store.save(profile('ok'));
      expect((await store.load()).map((p) => p.id), ['ok']);
      expect(store.unreadable, unorderedEquals(['bad', 'junk']));
      expect(secrets.entries.containsKey('machine.bad'), isTrue);
      expect(secrets.entries.containsKey('unrelated'), isTrue);
    },
  );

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
}
