import 'package:pocketdevdesk/data/services/machine_store.dart';

/// The secure storage, in memory. What a real device keeps in its keystore.
class MemorySecretStore implements SecretStore {
  final entries = <String, String>{};

  @override
  Future<Map<String, String>> readAll() async => Map.of(entries);

  @override
  Future<void> write(String key, String value) async => entries[key] = value;

  @override
  Future<void> delete(String key) async => entries.remove(key);
}
