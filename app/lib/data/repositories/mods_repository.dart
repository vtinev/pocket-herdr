import '../services/link.dart';
import '../services/pocketd_client.dart';
import '../wire/mods.dart';
import 'agents_repository.dart';

abstract interface class ModsBackend {
  Future<List<ModInfo>> list(String machineId);

  /// Runs its collect, with [arg] last when a button gave one, and the person's
  /// [options] in its environment.
  Future<ModOutput> run(
    String machineId,
    String name, {
    String? arg,
    Map<String, String> options = const {},
  });
}

/// Installing mods on a machine, from the gallery or from a git URL. Every call throws
/// [ModException]: `offline` when the machine is not ready, `tooOld` when its pocketd
/// does not know the call.
abstract interface class ModsInstaller {
  Future<List<GalleryStatus>> galleryStatus(String machineId);

  /// [expect]: the digest of the machine's copy, null when it has none.
  Future<void> galleryInstall(
    String machineId,
    String id, {
    required String? expect,
  });

  Future<void> galleryRemove(
    String machineId,
    String id, {
    required String expect,
  });

  /// Stages [url] on the machine; nothing is installed.
  Future<ModFetch> fetch(String machineId, String url);

  /// Installs exactly what [fetched] showed: its stage, at its commit.
  Future<void> install(String machineId, ModFetch fetched);
}

class ModsRepository implements ModsBackend, ModsInstaller {
  ModsRepository({required this.feed});

  final MachineFeed feed;

  /// How long a run waits for a machine that is connecting.
  static const connectWait = Duration(seconds: 15);

  Future<T> _on<T>(
    String machineId,
    Future<T> Function(PocketdClient c) call,
  ) async {
    // Opened from a widget the app's links are often still coming back: wait for it.
    if (feed.linkStates[machineId] == LinkState.connecting) {
      await feed.links
          .map((s) => s[machineId])
          .firstWhere((s) => s != LinkState.connecting)
          .timeout(connectWait, onTimeout: () => null);
    }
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
      // A pocketd older than the app: it does not know the method.
      if (e.code == -32601) {
        throw const ModException(
          ModErrorKind.tooOld,
          "This machine's pocketd is too old for this. Reconnect to update it.",
        );
      }
      throw ModException(switch (e.data?['kind']) {
        'not_found' => ModErrorKind.notFound,
        'timeout' => ModErrorKind.timeout,
        'exit' => ModErrorKind.exit,
        'bad_json' => ModErrorKind.badJson,
        _ => ModErrorKind.other,
      }, e.message);
    } on TypeError {
      // A mod printed a field of the wrong type: its page says so, nothing else breaks.
      throw const ModException(ModErrorKind.badJson, 'Wrong type in output.');
    }
  }

  @override
  Future<List<ModInfo>> list(String machineId) =>
      _on(machineId, (c) => c.mods());

  @override
  Future<ModOutput> run(
    String machineId,
    String name, {
    String? arg,
    Map<String, String> options = const {},
  }) => _on(machineId, (c) => c.runMod(name, arg: arg, options: options));

  @override
  Future<List<GalleryStatus>> galleryStatus(String machineId) =>
      _on(machineId, (c) => c.galleryStatus());

  @override
  Future<void> galleryInstall(
    String machineId,
    String id, {
    required String? expect,
  }) => _on(machineId, (c) => c.galleryInstall(id, expect: expect));

  @override
  Future<void> galleryRemove(
    String machineId,
    String id, {
    required String expect,
  }) => _on(machineId, (c) => c.galleryRemove(id, expect: expect));

  @override
  Future<ModFetch> fetch(String machineId, String url) =>
      _on(machineId, (c) => c.fetchMod(url));

  @override
  Future<void> install(String machineId, ModFetch fetched) =>
      _on(machineId, (c) => c.installMod(fetched.stage, fetched.commit));
}
