import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/machine_profile.dart';

/// Where secrets are kept. The device keystore in the app, memory in tests.
abstract interface class SecretStore {
  Future<Map<String, String>> readAll();
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecretStore implements SecretStore {
  const FlutterSecretStore([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;

  @override
  Future<Map<String, String>> readAll() => _storage.readAll();

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Saved machines. A profile holds a private key or a password, so it is written only to
/// the secret store, one entry per machine.
class MachineStore {
  MachineStore(this._secrets);

  static const _prefix = 'machine.';

  final SecretStore _secrets;

  /// Entries the last [load] could not read (a newer format, or damaged). They are kept in
  /// storage, never deleted, and shown to the person.
  List<String> unreadable = const [];

  Future<List<MachineProfile>> load() async {
    final all = await _secrets.readAll();
    final profiles = <MachineProfile>[];
    final bad = <String>[];
    for (final e in all.entries.where((e) => e.key.startsWith(_prefix))) {
      try {
        profiles.add(
          MachineProfile.fromJson(jsonDecode(e.value) as Map<String, Object?>),
        );
      } on Object {
        bad.add(e.key.substring(_prefix.length));
      }
    }
    unreadable = bad;
    return profiles..sort((a, b) => a.id.compareTo(b.id));
  }

  Future<void> save(MachineProfile profile) =>
      _secrets.write('$_prefix${profile.id}', jsonEncode(profile.toJson()));

  Future<void> remove(String id) => _secrets.delete('$_prefix$id');
}
