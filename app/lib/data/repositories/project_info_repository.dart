import '../services/link.dart';
import '../services/pocketd_client.dart';
import '../wire/project_info.dart';
import 'agents_repository.dart';

/// What the screens need of project info; tests fake it.
abstract interface class ProjectInfoBackend {
  ProjectInfo? cached(String machineId, String path);
  Future<ProjectInfo?> load(String machineId, String path);

  /// The id of a machine each time its link becomes ready, so a row that found
  /// it unreachable can ask again.
  Stream<String> get machineReady;
}

/// Branch and logo per (machine, folder): one request in flight, kept for ten
/// minutes. A failure is kept as nothing for the same time, so a broken folder
/// is not asked again at once and no error is ever shown.
class ProjectInfoRepository implements ProjectInfoBackend {
  ProjectInfoRepository({required this.feed, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static const ttl = Duration(minutes: 10);

  final MachineFeed feed;
  final DateTime Function() _clock;
  final _entries = <String, ({ProjectInfo? info, DateTime at})>{};
  final _inFlight = <String, Future<ProjectInfo?>>{};

  @override
  Stream<String> get machineReady => feed.links.expand(
    (states) => [
      for (final e in states.entries)
        if (e.value == LinkState.ready) e.key,
    ],
  );

  static String _key(String m, String p) => '$m\u0000$p';

  bool _fresh(({ProjectInfo? info, DateTime at}) e) =>
      _clock().difference(e.at) < ttl;

  @override
  ProjectInfo? cached(String machineId, String path) =>
      _entries[_key(machineId, path)]?.info;

  @override
  Future<ProjectInfo?> load(String machineId, String path) {
    final key = _key(machineId, path);
    final e = _entries[key];
    if (e != null && _fresh(e)) return Future.value(e.info);
    final c = feed.clientFor(machineId);
    if (c == null || feed.linkStates[machineId] != LinkState.ready) {
      // Offline: the last known value, or nothing; nothing is cached.
      return Future.value(e?.info);
    }
    return _inFlight[key] ??= _fetch(c, key, path).whenComplete(() {
      // A block: returning remove's future would make this wait on itself.
      _inFlight.remove(key);
    });
  }

  Future<ProjectInfo?> _fetch(PocketdClient c, String key, String path) async {
    ProjectInfo? info;
    try {
      info = await c.projectInfo(path);
    } on Object {
      // Keep what was known, so a radio blip does not blank the row.
      info = _entries[key]?.info;
    }
    _entries[key] = (info: info, at: _clock());
    return info;
  }
}
