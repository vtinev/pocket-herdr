import 'dart:async';
import 'dart:typed_data';

import 'package:pocketdevdesk/data/repositories/files_repository.dart';
import 'package:pocketdevdesk/data/wire/fs.dart';

/// Folders and files by absolute path; anything else is not found.
class FakeFiles implements FilesBackend {
  final dirs = <String, List<FsEntry>>{};
  final files = <String, FsFile>{};
  final reads = <String>[];

  /// Where a path really leads (`~` and such), as pocketd resolves it.
  final resolved = <String, String>{};

  /// When set, `list` waits for it, so a test can act before a listing arrives.
  Completer<void>? listGate;

  /// Whole files for download, served [piece] bytes at a time.
  final blobs = <String, Uint8List>{};
  int piece = 4;
  final chunkCalls = <int>[];

  @override
  Future<FsChunk> chunk(String machineId, String path, int offset) async {
    chunkCalls.add(offset);
    final b = blobs[path];
    if (b == null) throw const FsException(FsErrorKind.notFound, 'nope');
    final end = (offset + piece).clamp(0, b.length);
    return FsChunk(
      bytes: Uint8List.sublistView(b, offset, end),
      size: b.length,
      eof: end >= b.length,
    );
  }

  /// Saves made: path, text, the version expected.
  final writes = <(String, String, FsVersion)>[];

  /// When set, the next save fails with it.
  FsException? writeError;

  @override
  Future<FsVersion> write(
    String machineId,
    String path,
    String text,
    FsVersion expect,
  ) async {
    writes.add((path, text, expect));
    if (writeError case final e?) {
      writeError = null;
      throw e;
    }
    final f = files[path]!;
    if (f.version != expect) {
      throw const FsException(FsErrorKind.changed, 'changed');
    }
    final v = FsVersion(text.length, f.mtime! + 1);
    files[path] = f.saved(text, v);
    return v;
  }

  @override
  Future<FsListing> list(String machineId, String path) async {
    await listGate?.future;
    final real = resolved[path] ?? path;
    final d = dirs[real];
    if (d == null) throw const FsException(FsErrorKind.notFound, 'nope');
    return FsListing(path: real, entries: d, truncated: false);
  }

  @override
  Future<FsFile> read(String machineId, String path) async {
    reads.add(path);
    if (dirs.containsKey(path)) {
      throw const FsException(FsErrorKind.isDir, 'folder');
    }
    final f = files[path];
    if (f == null) throw const FsException(FsErrorKind.notFound, 'nope');
    return f;
  }
}

FsFile textFile(
  String path,
  String text, {
  bool truncated = false,
  int? mtime = 1,
}) => FsFile(
  path: path,
  size: text.length,
  text: text,
  binary: false,
  image: false,
  truncated: truncated,
  mtime: mtime,
);
