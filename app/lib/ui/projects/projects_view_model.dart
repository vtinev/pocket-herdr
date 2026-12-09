import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/wire/agent.dart';

/// A folder agents work in, on one machine.
class Project {
  const Project({
    required this.machineId,
    required this.machineName,
    required this.path,
    required this.agents,
  });

  final String machineId;
  final String machineName;
  final String path;
  final List<MachineAgent> agents;

  String get name =>
      path.split('/').where((p) => p.isNotEmpty).lastOrNull ?? path;

  int get needsYou =>
      agents.where((a) => a.agent.phase == Phase.needsYou).length;
  bool get stale => agents.every((a) => a.stale);
}

class ProjectsViewModel extends ChangeNotifier {
  ProjectsViewModel({required this.source});

  final AgentsSource source;
  StreamSubscription<List<MachineAgent>>? _sub;
  List<Project> projects = const [];

  void start() {
    _sub = source.agents.listen((all) {
      final byKey = <(String, String), List<MachineAgent>>{};
      for (final a in all) {
        final path = a.agent.projectRoot ?? a.agent.cwd;
        (byKey[(a.machineId, path)] ??= []).add(a);
      }
      projects =
          [
            for (final e in byKey.entries)
              Project(
                machineId: e.key.$1,
                machineName: e.value.first.machineName,
                path: e.key.$2,
                agents: e.value,
              ),
          ]..sort(
            (a, b) => a.machineName == b.machineName
                ? a.path.compareTo(b.path)
                : a.machineName.compareTo(b.machineName),
          );
      notifyListeners();
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }
}
