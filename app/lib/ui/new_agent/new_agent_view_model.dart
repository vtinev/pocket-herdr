import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/repositories/launch_repository.dart';
import '../../data/services/link.dart';
import '../../data/wire/launch.dart';

/// An agent kind or a template, picked in New agent.
@immutable
class LaunchChoice {
  const LaunchChoice.agent(String this.kind) : template = null;
  const LaunchChoice.terminal() : kind = shellKind, template = null;
  const LaunchChoice.template(String name) : kind = null, template = name;

  /// The kind pocketd takes for a plain terminal.
  static const shellKind = 'shell';

  final String? kind;
  final String? template;

  bool get isTerminal => kind == shellKind;

  @override
  bool operator ==(Object other) =>
      other is LaunchChoice && other.kind == kind && other.template == template;

  @override
  int get hashCode => Object.hash(kind, template);
}

/// What was started, and the first message the chat sends once the agent is ready.
class StartedAgent {
  const StartedAgent({
    required this.machineId,
    required this.terminal,
    this.sendWhenReady,
  });

  final String machineId;
  final String terminal;
  final String? sendWhenReady;
}

class NewAgentViewModel extends ChangeNotifier {
  NewAgentViewModel({
    required this.launch,
    required this.machines,
    required this.agents,
    String? machineId,
    String? folder,
    this.remembered = const [],
  }) : machineId = machineId ?? (machines.isEmpty ? null : machines.first.$1) {
    _folder = folder;
  }

  final LaunchBackend launch;

  /// Folders the person picked before, machine and path, newest first.
  final List<(String, String)> remembered;

  /// Reachable machines, id and name.
  final List<(String, String)> machines;
  final List<MachineAgent> agents;

  String? machineId;

  /// Where the chosen machine starts agents, read when its kinds are.
  LaunchVia via = LaunchVia.hc;
  Kinds? kinds;
  Object? kindsError;
  bool starting = false;

  String? _folder;
  String? get folder => _folder;
  set folder(String? v) {
    _folder = v;
    _requestId = null;
    notifyListeners();
  }

  LaunchChoice? _choice;
  LaunchChoice? get choice => _choice;
  set choice(LaunchChoice? v) {
    _choice = v;
    _requestId = null;
    notifyListeners();
  }

  String message = '';

  /// A terminal has no one to tell: no first message.
  bool get takesMessage => !(_choice?.isTerminal ?? false);

  String get machineName =>
      machines.firstWhere((m) => m.$1 == machineId, orElse: () => ('', '')).$2;

  /// Folders picked before on this machine, newest first, then the projects its agents
  /// work in, most used first.
  List<String> get recentFolders {
    final counts = <String, int>{};
    for (final a in agents.where((a) => a.machineId == machineId)) {
      final f = a.agent.projectRoot ?? a.agent.cwd;
      counts[f] = (counts[f] ?? 0) + 1;
    }
    final used = counts.keys.toList()
      ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    return {
      for (final (m, p) in remembered)
        if (m == machineId) p,
      ...used,
    }.take(8).toList();
  }

  static const noLaunchText = "This machine can't start agents from the phone.";

  static const ovcharStoppedText =
      "Ovchar isn't running on this machine. Start it, then start agents here.";

  /// Why Start is off on this machine whatever is picked; `null` when it can start.
  String? get startOff => switch (via) {
    LaunchVia.none => noLaunchText,
    LaunchVia.ovcharStopped => ovcharStoppedText,
    _ => null,
  };

  /// Templates are herdr-core's: none when agents start in tmux or Ovchar.
  List<TemplateChoice> get templates => switch (via) {
    LaunchVia.tmux || LaunchVia.ovchar || LaunchVia.ovcharStopped => const [],
    _ => kinds?.templates ?? const [],
  };

  /// Who, where and what, before Start: `null` until a folder and a choice are picked.
  String? get summary {
    final c = _choice;
    final f = _folder;
    if (c == null || f == null) return null;
    final what = c.template != null
        ? 'the ${c.template} template'
        : c.isTerminal
        ? 'a login shell'
        : '`${c.kind}`';
    final owner = machineId == null ? null : launch.owner(machineId!);
    return [
      'Runs $what in $f on $machineName',
      if (owner != null) 'as $owner',
    ].join(' ');
  }

  bool startingOvchar = false;

  /// Starts Ovchar's supervisor; then agents start there.
  Future<void> startOvchar() async {
    final id = machineId;
    if (id == null || startingOvchar) return;
    startingOvchar = true;
    error = null;
    notifyListeners();
    try {
      await launch.startOvchar(id);
      via = launch.via(id);
    } on RpcException catch (e) {
      error = e.message;
    } on Object catch (e) {
      error = e is StateError ? e.message : "Couldn't start Ovchar.";
    } finally {
      startingOvchar = false;
      notifyListeners();
    }
  }

  /// One id for a start and its retries, so a retry after a lost answer starts nothing
  /// twice; a new one once the folder or choice changes, or it started.
  String? _requestId;

  static String _newRequestId() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
  }

  bool get canStart =>
      !starting &&
      startOff == null &&
      machineId != null &&
      _folder != null &&
      _choice != null;

  Future<void> load() async {
    final id = machineId;
    if (id == null) return;
    via = launch.via(id);
    kinds = null;
    kindsError = null;
    notifyListeners();
    try {
      kinds = await launch.kinds(id);
    } on Object catch (e) {
      kindsError = e;
    }
    notifyListeners();
  }

  Future<void> pickMachine(String id) async {
    machineId = id;
    _folder = null;
    _choice = null;
    _requestId = null;
    await load();
  }

  /// Starts it; null with [error] set when it could not.
  Future<StartedAgent?> start() async {
    if (!canStart) return null;
    starting = true;
    error = null;
    notifyListeners();
    final text = message.trim().isEmpty || !takesMessage
        ? null
        : message.trim();
    final c = _choice!;
    try {
      final terminal = await launch.start(
        machineId!,
        StartRequest(
          cwd: _folder!,
          kind: c.kind,
          template: c.template,
          // A template sends its first message itself; an agent gets it from the chat.
          message: c.template != null ? text : null,
          requestId: _requestId ??= _newRequestId(),
        ),
      );
      _requestId = null;
      return StartedAgent(
        machineId: machineId!,
        terminal: terminal,
        sendWhenReady: c.template != null ? null : text,
      );
    } on RpcException catch (e) {
      error = e.message;
    } on Object catch (e) {
      error = e is StateError ? e.message : "Couldn't start it.";
    } finally {
      starting = false;
      notifyListeners();
    }
    return null;
  }

  String? error;
}
