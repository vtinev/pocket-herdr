import '../services/link.dart';
import '../services/pocketd_client.dart';
import '../wire/mods.dart';
import 'agents_repository.dart';

abstract interface class ModsBackend {
  Future<List<ModInfo>> list(String machineId);

  /// Runs its collect, with [arg] last when a button gave one.
  Future<ModOutput> run(String machineId, String name, {String? arg});
}

class ModsRepository implements ModsBackend {
  ModsRepository({required this.feed});

  final MachineFeed feed;

  Future<T> _on<T>(
    String machineId,
    Future<T> Function(PocketdClient c) call,
  ) async {
    final c = feed.clientFor(machineId);
    if (c == null || feed.linkStates[machineId] != LinkState.ready) {
      throw const ModException(
        ModErrorKind.offline,
        'This machine is not reachable.',
      );
    }
    try {
      return await call(c);
    } on RpcException catch (e) {
      throw ModException(switch (e.data?['kind']) {
        'not_found' => ModErrorKind.notFound,
        'timeout' => ModErrorKind.timeout,
        'exit' => ModErrorKind.exit,
        'bad_json' => ModErrorKind.badJson,
        _ => ModErrorKind.other,
      }, e.message);
    }
  }

  @override
  Future<List<ModInfo>> list(String machineId) =>
      _on(machineId, (c) => c.mods());

  @override
  Future<ModOutput> run(String machineId, String name, {String? arg}) =>
      _on(machineId, (c) => c.runMod(name, arg: arg));
}
