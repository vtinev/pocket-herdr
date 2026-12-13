import 'dart:io';
import 'dart:typed_data';

import '../services/link.dart';
import '../services/pocketd_client.dart';
import '../wire/fs.dart';
import 'agents_repository.dart';

/// Folders and files on a machine.
abstract interface class FilesBackend {
  Future<FsListing> list(String machineId, String path);
  Future<FsFile> read(String machineId, String path);
  Future<FsChunk> chunk(String machineId, String path, int offset);

  /// Saves [text] over the file if it is still [expect] (else [FsErrorKind.changed]).
  Future<FsVersion> write(
    String machineId,
    String path,
    String text,
    FsVersion expect,
  );
}

/// Copies a file from the machine into [out], piece by piece. False when
/// [cancelled]; [out] is then deleted, so a half file is never left behind.
Future<bool> download(
  FilesBackend files,
  String machineId,
  String path,
  File out, {
  void Function(int got, int size)? progress,
  bool Function()? cancelled,
}) async {
  final sink = out.openWrite();
  var got = 0;
  var ok = false;
  try {
    while (true) {
      final c = await files.chunk(machineId, path, got);
      sink.add(c.bytes);
      got += c.bytes.length;
      progress?.call(got, c.size);
      if (c.eof || c.bytes.isEmpty) break;
      if (cancelled?.call() ?? false) return false;
    }
    ok = true;
    return true;
  } finally {
    await sink.close();
    if (!ok && out.existsSync()) await out.delete();
  }
}

/// The whole file from the machine, in memory: for a preview. Refused past [max]
/// bytes, before more than one piece is fetched.
Future<Uint8List> readAll(
  FilesBackend files,
  String machineId,
  String path, {
  int max = 8 * 1024 * 1024,
}) async {
  final out = BytesBuilder(copy: false);
  while (true) {
    final c = await files.chunk(machineId, path, out.length);
    if (c.size > max) {
      throw const FsException(FsErrorKind.tooBig, 'Too big to preview');
    }
    out.add(c.bytes);
    if (c.eof || c.bytes.isEmpty) break;
  }
  return out.takeBytes();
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
        'changed' => FsErrorKind.changed,
        'too_big' => FsErrorKind.tooBig,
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

  @override
  Future<FsChunk> chunk(String machineId, String path, int offset) =>
      _on(machineId, (c) => c.fileChunk(path, offset));

  @override
  Future<FsVersion> write(
    String machineId,
    String path,
    String text,
    FsVersion expect,
  ) => _on(machineId, (c) => c.writeFile(path, text, expect));
}
