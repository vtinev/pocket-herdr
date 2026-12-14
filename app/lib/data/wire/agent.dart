import 'ask.dart';

enum AgentKind {
  claude('claude'),
  codex('codex'),
  omp('omp'),
  agy('agy'),
  opencode('opencode'),
  pi('pi'),
  gemini('gemini'),

  /// A plain terminal: the machine's own shell, no agent.
  shell('shell'),
  other('other');

  const AgentKind(this.wire);
  final String wire;

  /// A kind from a newer pocketd shows as `other` instead of breaking the list.
  static AgentKind parse(Object? s) =>
      values.firstWhere((v) => v.wire == s, orElse: () => other);
}

enum Phase {
  needsYou('needs_you'),
  working('working'),
  idle('idle'),
  done('done'),
  error('error'),
  unknown('unknown');

  const Phase(this.wire);
  final String wire;

  static Phase parse(Object? s) =>
      values.firstWhere((v) => v.wire == s, orElse: () => unknown);
}

class Agent {
  const Agent({
    required this.terminal,
    required this.kind,
    required this.title,
    required this.cwd,
    required this.phase,
    required this.phaseSinceMs,
    required this.hasChat,
    this.projectRoot,
    this.workspace,
    this.activity,
    this.activeMs,
    this.ask,
    this.runId,
  });

  factory Agent.fromJson(Map<String, Object?> json) {
    final kind = AgentKind.parse(json['kind']);
    final phase = Phase.parse(json['phase']);
    return Agent(
      terminal: json['terminal']! as String,
      kind: kind,
      title: json['title']! as String,
      cwd: json['cwd']! as String,
      projectRoot: json['project_root'] as String?,
      workspace: json['workspace'] as String?,
      // A plain terminal is never waiting on the person, whatever a record says.
      phase: kind == AgentKind.shell && phase == Phase.needsYou
          ? Phase.idle
          : phase,
      phaseSinceMs: json['phase_since_ms']! as int,
      activity: json['activity'] as String?,
      activeMs: json['active_ms'] as int?,
      ask: json['ask'] == null
          ? null
          : Ask.fromJson(json['ask']! as Map<String, Object?>),
      hasChat: json['has_chat']! as bool,
      runId: json['run_id'] as String?,
    );
  }

  /// herdr-core terminal address, e.g. `t2p`. Unique per machine.
  final String terminal;
  final AgentKind kind;
  final String title;
  final String cwd;
  final String? projectRoot;

  /// herdr-app's workspace this terminal sits in, when it has one.
  final String? workspace;

  /// The project as herdr-app names it: its workspace, else the folder's name.
  String get projectName {
    final w = workspace;
    if (w != null && w.isNotEmpty) return w;
    final name = (projectRoot ?? cwd)
        .replaceAll(RegExp(r'/+$'), '')
        .split('/')
        .last;
    return name.isEmpty ? '/' : name;
  }

  final Phase phase;
  final int phaseSinceMs;
  final String? activity;

  /// When its log was last written (epoch ms), where pocketd knows it.
  final int? activeMs;
  final Ask? ask;
  final bool hasChat;

  /// The agent process this is: `p<pid>-<started_ms>`, or `t<created_ms>` for a shell.
  /// Absent when pocketd cannot tell.
  final String? runId;

  Map<String, Object?> toJson() => {
    'terminal': terminal,
    'kind': kind.wire,
    'title': title,
    'cwd': cwd,
    if (projectRoot != null) 'project_root': projectRoot,
    if (workspace != null) 'workspace': workspace,
    'phase': phase.wire,
    'phase_since_ms': phaseSinceMs,
    if (activity != null) 'activity': activity,
    if (activeMs != null) 'active_ms': activeMs,
    if (ask != null) 'ask': ask!.toJson(),
    'has_chat': hasChat,
    if (runId != null) 'run_id': runId,
  };
}
