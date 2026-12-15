import '../services/cache_store.dart';
import '../services/link.dart';
import '../wire/preview.dart';
import 'agents_repository.dart';

/// What the preview sheet needs from a machine.
abstract interface class PreviewBackend {
  /// The machine's listening loopback ports. Throws [PreviewException] when it is not
  /// connected.
  Future<List<PreviewPort>> ports(String machineId);

  /// The last ports opened on that machine, newest first, at most [PreviewRepository.keep].
  Future<List<int>> recent(String machineId);

  /// Puts [port] first in that machine's recent ports.
  Future<void> remember(String machineId, int port);
}

class PreviewRepository implements PreviewBackend {
  PreviewRepository({required this.feed, required this.prefs});

  final MachineFeed feed;
  final PrefStore prefs;

  /// How many recent ports are kept per machine.
  static const keep = 5;

  static String _key(String machineId) => 'preview.recent.$machineId';

  @override
  Future<List<PreviewPort>> ports(String machineId) async {
    final client = feed.clientFor(machineId);
    if (client == null) {
      throw const PreviewException('The machine is not connected.');
    }
    return client.previewPorts();
  }

  @override
  Future<List<int>> recent(String machineId) async {
    final text = await prefs.read(_key(machineId)) ?? '';
    return [for (final p in text.split(',')) ?parsePreviewPort(p)];
  }

  @override
  Future<void> remember(String machineId, int port) async {
    final ports = [port, ...(await recent(machineId)).where((p) => p != port)];
    await prefs.write(_key(machineId), ports.take(keep).join(','));
  }
}
