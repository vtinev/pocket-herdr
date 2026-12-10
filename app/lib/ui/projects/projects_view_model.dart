import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/services/cache_store.dart';
import '../../data/wire/agent.dart';

/// A folder agents work in, on one machine.
class Project {
  const Project({
    required this.machineId,
    required this.machineName,
    required this.path,
    required this.agents,
    this.remembered = false,
    this.machineLive = true,
  });

  final String machineId;
  final String machineName;
  final String path;
  final List<MachineAgent> agents;

  /// Opened by the person, so it stays without agents until they forget it.
  final bool remembered;

  /// Whether the machine is reachable now; what a folder without agents can say.
  final bool machineLive;

  String get name =>
      path.split('/').where((p) => p.isNotEmpty).lastOrNull ?? path;

  int get needsYou =>
      agents.where((a) => a.agent.phase == Phase.needsYou).length;

  /// With agents: all of them are saved copies. Without: its machine is not live,
  /// so the branch shown is the last one known.
  bool get stale =>
      agents.isEmpty ? !machineLive : agents.every((a) => a.stale);
}

class ProjectsViewModel extends ChangeNotifier {
  ProjectsViewModel({
    required this.source,
    this.prefs,
    this.machines,
    this.liveMachines,
  });

  final AgentsSource source;
  final PrefStore? prefs;

  /// Id and name of each machine, to name a folder no agent works in.
  final List<(String, String)> Function()? machines;

  /// The machines that are reachable now. Without it every machine counts as reachable.
  final Set<String> Function()? liveMachines;

  static const _key = 'projects.opened';
  static const maxOpened = 30;

  StreamSubscription<List<MachineAgent>>? _sub;
  List<MachineAgent> _agents = const [];

  /// Newest first.
  List<(String, String)> _opened = [];

  /// Folders opened or started in from the phone, machine and path, newest first.
  List<(String, String)> get remembered => List.unmodifiable(_opened);
  List<Project> projects = const [];

  /// A trailing slash is the same folder.
  static String _norm(String path) => path.length > 1 && path.endsWith('/')
      ? path.substring(0, path.length - 1)
      : path;

  Future<void> load() async {
    final raw = await prefs?.read(_key);
    if (raw != null) {
      try {
        _opened = [
          for (final e in jsonDecode(raw) as List)
            ((e as Map)['machine'] as String, _norm(e['path'] as String)),
        ];
      } on Object {
        _opened = [];
      }
    }
    _rebuild();
  }

  Future<void> remember(String machineId, String path) async {
    final key = (machineId, _norm(path));
    _opened = [key, ..._opened.where((e) => e != key)];
    if (_opened.length > maxOpened) _opened = _opened.sublist(0, maxOpened);
    _rebuild();
    await _save();
  }

  /// A folder with live agents stays a project; it is only no longer remembered.
  Future<void> forget(String machineId, String path) async {
    final key = (machineId, _norm(path));
    _opened = [
      for (final e in _opened)
        if (e != key) e,
    ];
    _rebuild();
    await _save();
  }

  Future<void> _save() async => prefs?.write(
    _key,
    jsonEncode([
      for (final (m, p) in _opened) {'machine': m, 'path': p},
    ]),
  );

  void start() {
    _sub = source.agents.listen((all) {
      _agents = all;
      _rebuild();
    });
  }

  void _rebuild() {
    final byKey = <(String, String), List<MachineAgent>>{};
    for (final a in _agents) {
      // Plain terminals have their own section on the board.
      if (a.agent.kind == AgentKind.shell) continue;
      final path = _norm(a.agent.projectRoot ?? a.agent.cwd);
      (byKey[(a.machineId, path)] ??= []).add(a);
    }
    final names = <String, String>{
      for (final (id, name) in machines?.call() ?? const <(String, String)>[])
        id: name,
    };
    for (final a in _agents) {
      names[a.machineId] = a.machineName;
    }
    // A folder remembered on a machine that was removed stays in the prefs (it
    // returns with the machine) but is not shown: it would be a dead end.
    final known = machines == null ? null : names.keys.toSet();
    for (final e in _opened) {
      if (known == null || known.contains(e.$1)) byKey.putIfAbsent(e, () => []);
    }
    final live = liveMachines?.call();
    projects =
        [
          for (final e in byKey.entries)
            Project(
              machineId: e.key.$1,
              machineName: names[e.key.$1] ?? e.key.$1,
              path: e.key.$2,
              agents: e.value,
              remembered: _opened.contains(e.key),
              machineLive: live == null || live.contains(e.key.$1),
            ),
        ]..sort((a, b) {
          if (a.machineName != b.machineName) {
            return a.machineName.compareTo(b.machineName);
          }
          if (a.agents.isEmpty != b.agents.isEmpty) {
            return a.agents.isEmpty ? 1 : -1;
          }
          return a.path.compareTo(b.path);
        });
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }
}
