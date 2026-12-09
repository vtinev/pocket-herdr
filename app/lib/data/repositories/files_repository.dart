import '../services/link.dart';
import '../services/pocketd_client.dart';
import '../wire/fs.dart';
import 'agents_repository.dart';

/// Folders and files on a machine.
abstract interface class FilesBackend {
  Future<FsListing> list(String machineId, String path);
  Future<FsFile> read(String machineId, String path);
}

class FilesRepository implements FilesBackend {
  FilesRepository({required this.feed});

  final MachineFeed feed;

  Future<T> _on<T>(
    String machineId,
    Future<T> Function(PocketdClient client) call,
  ) async {
    final c = feed.clientFor(machineId);
    if (c == null || feed.linkStates[machineId] != LinkState.ready) {
      throw const FsException(
        FsErrorKind.offline,
        'This machine is not reachable.',
      );
    }
    try {
      return await call(c);
    } on RpcException catch (e) {
      throw FsException(switch (e.data?['kind']) {
        'not_found' => FsErrorKind.notFound,
        'is_dir' => FsErrorKind.isDir,
        'denied' => FsErrorKind.denied,
        _ => FsErrorKind.other,
      }, e.message);
    }
  }

  @override
  Future<FsListing> list(String machineId, String path) =>
      _on(machineId, (c) => c.listFolder(path));

  @override
  Future<FsFile> read(String machineId, String path) =>
      _on(machineId, (c) => c.readFile(path));
}
