import 'dart:convert';
import 'dart:io';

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

  @override
  Future<Map<String, List<Agent>>> load() async {
    try {
      final raw =
          jsonDecode(await _file.readAsString()) as Map<String, Object?>;
      return {
        for (final e in raw.entries)
          e.key: [
            for (final a in e.value! as List)
              Agent.fromJson(a as Map<String, Object?>),
          ],
      };
    } on Object {
      return {}; // missing or damaged: start empty, never fail the app
    }
  }

  @override
  Future<void> save(Map<String, List<Agent>> agents) => _writeAtomic(
    _file,
    jsonEncode({
      for (final e in agents.entries)
        e.key: [for (final a in e.value) a.toJson()],
    }),
  );
}

class FilePrefStore implements PrefStore {
  FilePrefStore(Directory dir) : _file = File('${dir.path}/prefs.json');

  final File _file;

  Future<Map<String, Object?>> _all() async {
    try {
      return jsonDecode(await _file.readAsString()) as Map<String, Object?>;
    } on Object {
      return {};
    }
  }

  @override
  Future<String?> read(String key) async => (await _all())[key] as String?;

  @override
  Future<void> write(String key, String value) async =>
      _writeAtomic(_file, jsonEncode({...await _all(), key: value}));
}
