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
    this.backend = 'hc',
    this.place,
    this.capabilities,
    this.unavailableReasons = const {},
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
      backend: json['backend'] as String? ?? 'hc',
      place: json['place'] as String?,
      capabilities: switch (json['capabilities']) {
        final List<Object?> names => names.whereType<String>().toSet(),
        _ => null,
      },
      unavailableReasons: switch (json['unavailable_reasons']) {
        final Map<String, Object?> m => {
          for (final e in m.entries)
            if (e.value case final String reason) e.key: reason,
        },
        _ => const {},
      },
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

  /// Where this agent runs: `hc` (herdr-core, also when pocketd leaves it out) or `tmux`.
  final String backend;

  /// Which tmux pane it is, as tmux's status line names it: `session:window.pane`.
  final String? place;

  /// What tells a tmux pane apart from a herdr-core terminal in the same folder:
  /// `tmux 1:0.0`, or `tmux` without its place; `null` for herdr-core.
  String? get paneLabel => backend != 'tmux'
      ? null
      : place == null
      ? 'tmux'
      : 'tmux $place';

  /// What the phone may do with this agent; `null` means everything (herdr-core).
  final Set<String>? capabilities;

  /// Why a capability is missing, by name, as pocketd words it.
  final Map<String, String> unavailableReasons;

  /// Every capability name this app knows; any other name grants nothing.
  static const capabilityNames = {
    'screen',
    'history',
    'keys',
    'send',
    'answer',
    'launch',
    'interrupt',
    'end',
    'model',
  };

  /// Whether the phone may [capability] this agent.
  bool can(String capability) =>
      capabilityNames.contains(capability) &&
      (capabilities == null || capabilities!.contains(capability));

  /// Why [capability] is not available, or `null` when it is.
  String? whyNot(String capability) => can(capability)
      ? null
      : unavailableReasons[capability] ?? 'Not available for this agent';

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
    if (backend != 'hc') 'backend': backend,
    if (place != null) 'place': place,
    if (capabilities != null) 'capabilities': capabilities!.toList(),
    if (unavailableReasons.isNotEmpty)
      'unavailable_reasons': unavailableReasons,
  };
}
