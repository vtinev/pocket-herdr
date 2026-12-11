import 'dart:convert';
import 'dart:typed_data';

enum FsKind {
  dir,
  file,
  link;

  static FsKind parse(Object? v) =>
      FsKind.values.firstWhere((k) => k.name == v, orElse: () => FsKind.file);
}

/// One row of a folder listing.
class FsEntry {
  const FsEntry({
    required this.name,
    required this.kind,
    required this.size,
    required this.hidden,
  });

  factory FsEntry.fromJson(Map<String, Object?> j) => FsEntry(
    name: j['name']! as String,
    kind: FsKind.parse(j['kind']),
    size: (j['size'] as num?)?.toInt(),
    hidden: j['hidden'] as bool? ?? false,
  );

  final String name;
  final FsKind kind;
  final int? size;
  final bool hidden;
}

class FsListing {
  const FsListing({
    required this.path,
    required this.entries,
    required this.truncated,
  });

  factory FsListing.fromJson(Map<String, Object?> j) => FsListing(
    path: j['path']! as String,
    entries: [
      for (final e in j['entries']! as List)
        FsEntry.fromJson(e as Map<String, Object?>),
    ],
    truncated: j['truncated'] as bool? ?? false,
  );

  final String path;
  final List<FsEntry> entries;
  final bool truncated;
}

/// A file's content: [text], picture [bytes], or neither when it is binary.
class FsFile {
  const FsFile({
    required this.path,
    required this.size,
    required this.binary,
    required this.image,
    required this.truncated,
    this.text,
    this.bytes,
    this.mtime,
  });

  factory FsFile.fromJson(Map<String, Object?> j) => FsFile(
    path: j['path']! as String,
    size: (j['size']! as num).toInt(),
    binary: j['binary'] as bool? ?? false,
    image: j['image'] as bool? ?? false,
    truncated: j['truncated'] as bool? ?? false,
    text: j['text'] as String?,
    bytes: switch (j['base64']) {
      final String b => base64Decode(b),
      _ => null,
    },
    mtime: (j['mtime'] as num?)?.toInt(),
  );

  final String path;
  final int size;
  final bool binary;
  final bool image;
  final bool truncated;
  final String? text;
  final Uint8List? bytes;

  /// When it last changed (nanoseconds); none from a pocketd that cannot save.
  final int? mtime;

  /// What a save expects to find, so it never overwrites someone else's change.
  FsVersion? get version => mtime == null ? null : FsVersion(size, mtime!);

  /// This file with [text] saved, as [v].
  FsFile saved(String text, FsVersion v) => FsFile(
    path: path,
    size: v.size,
    binary: false,
    image: false,
    truncated: false,
    text: text,
    mtime: v.mtime,
  );
}

/// A file's size and last change, as read: what a save expects to still find.
class FsVersion {
  const FsVersion(this.size, this.mtime);

  factory FsVersion.fromJson(Map<String, Object?> j) =>
      FsVersion((j['size']! as num).toInt(), (j['mtime']! as num).toInt());

  final int size;
  final int mtime;

  Map<String, Object?> toJson() => {'size': size, 'mtime': mtime};

  @override
  bool operator ==(Object other) =>
      other is FsVersion && other.size == size && other.mtime == mtime;

  @override
  int get hashCode => Object.hash(size, mtime);
}

/// `changed`: the file is not the version the save expected.
enum FsErrorKind { notFound, isDir, denied, offline, changed, tooBig, other }

class FsException implements Exception {
  const FsException(this.kind, this.message);

  final FsErrorKind kind;
  final String message;

  @override
  String toString() => 'FsException($kind: $message)';
}

/// `2.0 KB`, `3.2 MB`: sizes the way a person reads them.
String formatSize(int bytes) {
  if (bytes < 1000) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var v = bytes / 1000;
  var i = 0;
  while (v >= 1000 && i < units.length - 1) {
    v /= 1000;
    i++;
  }
  return '${v.toStringAsFixed(1)} ${units[i]}';
}

/// One download piece of a file.
class FsChunk {
  const FsChunk({required this.bytes, required this.size, required this.eof});

  factory FsChunk.fromJson(Map<String, Object?> j) => FsChunk(
    bytes: base64Decode(j['data']! as String),
    size: j['size']! as int,
    eof: j['eof']! as bool,
  );

  final Uint8List bytes;
  final int size;
  final bool eof;
}
