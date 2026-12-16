import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../models/chat_state.dart';
import '../repositories/chat_repository.dart';
import '../wire/agent.dart';

/// The last known agents of each machine, so the list paints at once on start.
abstract interface class CacheStore {
  Future<Map<String, List<Agent>>> load();
  Future<void> save(Map<String, List<Agent>> agents);
}

/// Small settings the person chose (the sort, later themes).
abstract interface class PrefStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

/// Writes through a temporary file, so a crash never leaves half a file.
Future<void> _writeAtomic(File file, String text) async {
  final tmp = File('${file.path}.tmp');
  await tmp.writeAsString(text, flush: true);
  await tmp.rename(file.path);
}

class FileCacheStore implements CacheStore {
  FileCacheStore(Directory dir) : _file = File('${dir.path}/agents-cache.json');

  final File _file;

  // Decoding and encoding run off the UI isolate: the list may be long.
  @override
  Future<Map<String, List<Agent>>> load() async {
    final file = _file;
    try {
      return await Isolate.run(() async {
        final raw =
            jsonDecode(await file.readAsString()) as Map<String, Object?>;
        return {
          for (final e in raw.entries)
            e.key: [
              for (final a in e.value! as List)
                Agent.fromJson(a as Map<String, Object?>),
            ],
        };
      });
    } on Object {
      return {}; // missing or damaged: start empty, never fail the app
    }
  }

  @override
  Future<void> save(Map<String, List<Agent>> agents) async => _writeAtomic(
    _file,
    await Isolate.run(
      () => jsonEncode({
        for (final e in agents.entries)
          e.key: [for (final a in e.value) a.toJson()],
      }),
    ),
  );
}

class FilePrefStore implements PrefStore {
  FilePrefStore(Directory dir) : _file = File('${dir.path}/prefs.json');

  final File _file;

  Map<String, Object?>? _mem;
  Future<void> _chain = Future<void>.value();

  Future<Map<String, Object?>> _all() async {
    final have = _mem;
    if (have != null) return have;
    try {
      return _mem =
          jsonDecode(await _file.readAsString()) as Map<String, Object?>;
    } on Object {
      return _mem = {};
    }
  }

  @override
  Future<String?> read(String key) async {
    await _chain.catchError((Object _) {});
    return (await _all())[key] as String?;
  }

  // One write at a time: the map is kept in memory and each write waits for the last.
  @override
  Future<void> write(String key, String value) {
    final next = _chain.catchError((Object _) {}).then((_) async {
      final all = await _all();
      all[key] = value;
      await _writeAtomic(_file, jsonEncode(all));
    });
    _chain = next;
    return next;
  }
}

/// One file per chat, named from a hash of the key, so no machine or terminal name ever
/// reaches a path.
class FileChatCache implements ChatCache {
  FileChatCache(Directory dir) : _dir = Directory('${dir.path}/chats');

  final Directory _dir;

  File _file(String key) => File(
    '${_dir.path}/${key.hashCode.toUnsigned(32).toRadixString(16)}-${key.length}.json',
  );

  // A chat cache holds up to 300 events: decoding and encoding run off the UI isolate.
  @override
  Future<ChatState?> load(String key) async {
    final file = _file(key);
    try {
      return await Isolate.run(() async {
        final raw =
            jsonDecode(await file.readAsString()) as Map<String, Object?>;
        if (raw['key'] != key) return null;
        return ChatState.fromJson(raw['state']! as Map<String, Object?>);
      });
    } on Object {
      return null;
    }
  }

  @override
  Future<void> save(String key, ChatState state) async {
    await _dir.create(recursive: true);
    await _writeAtomic(
      _file(key),
      await Isolate.run(
        () => jsonEncode({'key': key, 'state': state.toJson()}),
      ),
    );
  }
}

// Top level, so the isolate's closure carries only these three values.
Future<String> _encodeLogo(String key, String name, Uint8List logo) =>
    Isolate.run(
      () => jsonEncode({'key': key, 'name': name, 'logo': base64Encode(logo)}),
    );

/// Project logos on disk, so the rows paint them at once on a cold start and offline.
abstract interface class LogoStore {
  /// Every stored logo by key.
  Future<Map<String, ({Uint8List logo, String name})>> loadAll();

  /// Stores (or refreshes) a key's logo; a logo over [FileLogoStore.maxBytes] is
  /// not kept.
  Future<void> save(String key, Uint8List logo, String name);
  Future<void> remove(String key);
}

/// One small file per logo, named from a hash of the key so no machine or folder
/// name reaches a path. At most [maxLogos] are kept: the least recently fetched go.
class FileLogoStore implements LogoStore {
  FileLogoStore(Directory dir, {DateTime Function()? clock})
    : _dir = Directory('${dir.path}/logos'),
      _clock = clock ?? DateTime.now;

  static const maxBytes = 64 * 1024;
  static const maxLogos = 100;

  final Directory _dir;
  final DateTime Function() _clock;
  Future<void> _chain = Future<void>.value();

  File _file(String key) => File(
    '${_dir.path}/${key.hashCode.toUnsigned(32).toRadixString(16)}-${key.length}.json',
  );

  @override
  Future<Map<String, ({Uint8List logo, String name})>> loadAll() async {
    final dir = _dir;
    try {
      return await Isolate.run(() async {
        final out = <String, ({Uint8List logo, String name})>{};
        await for (final f in dir.list()) {
          if (f is! File || !f.path.endsWith('.json')) continue;
          try {
            final raw =
                jsonDecode(await f.readAsString()) as Map<String, Object?>;
            out[raw['key']! as String] = (
              logo: base64Decode(raw['logo']! as String),
              name: raw['name']! as String,
            );
          } on Object {
            // A damaged file is skipped; the next fetch writes it again.
          }
        }
        return out;
      });
    } on Object {
      return {};
    }
  }

  // One write at a time, so the count stays within the cap.
  Future<void> _then(Future<void> Function() step) {
    final next = _chain.catchError((Object _) {}).then((_) => step());
    _chain = next;
    return next;
  }

  @override
  Future<void> save(String key, Uint8List logo, String name) {
    if (logo.length > maxBytes) return remove(key);
    return _then(() async {
      await _dir.create(recursive: true);
      final file = _file(key);
      final text = await _encodeLogo(key, name, logo);
      await _writeAtomic(file, text);
      // The file's time is when it was last fetched: the oldest go first.
      await file.setLastModified(_clock());
      final files = await _dir
          .list()
          .where((f) => f is File && f.path.endsWith('.json'))
          .cast<File>()
          .toList();
      if (files.length <= maxLogos) return;
      final dated = [for (final f in files) (f, await f.lastModified())]
        ..sort((a, b) => a.$2.compareTo(b.$2));
      for (final (f, _) in dated.take(files.length - maxLogos)) {
        await f.delete();
      }
    });
  }

  @override
  Future<void> remove(String key) => _then(() async {
    final file = _file(key);
    if (await file.exists()) await file.delete();
  });
}
