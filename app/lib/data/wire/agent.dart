import 'ask.dart';

enum AgentKind {
  claude('claude'),
  codex('codex'),
  omp('omp'),
  agy('agy'),
  opencode('opencode'),
  pi('pi'),
  gemini('gemini'),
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
    this.activity,
    this.ask,
  });

  factory Agent.fromJson(Map<String, Object?> json) => Agent(
    terminal: json['terminal']! as String,
    kind: AgentKind.parse(json['kind']),
    title: json['title']! as String,
    cwd: json['cwd']! as String,
    projectRoot: json['project_root'] as String?,
    phase: Phase.parse(json['phase']),
    phaseSinceMs: json['phase_since_ms']! as int,
    activity: json['activity'] as String?,
    ask: json['ask'] == null
        ? null
        : Ask.fromJson(json['ask']! as Map<String, Object?>),
    hasChat: json['has_chat']! as bool,
  );

  /// herdr-core terminal address, e.g. `t2p`. Unique per machine.
  final String terminal;
  final AgentKind kind;
  final String title;
  final String cwd;
  final String? projectRoot;
  final Phase phase;
  final int phaseSinceMs;
  final String? activity;
  final Ask? ask;
  final bool hasChat;

  Map<String, Object?> toJson() => {
    'terminal': terminal,
    'kind': kind.wire,
    'title': title,
    'cwd': cwd,
    if (projectRoot != null) 'project_root': projectRoot,
    'phase': phase.wire,
    'phase_since_ms': phaseSinceMs,
    if (activity != null) 'activity': activity,
    if (ask != null) 'ask': ask!.toJson(),
    'has_chat': hasChat,
  };
}
