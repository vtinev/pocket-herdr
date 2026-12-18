/// Where pocketd starts a new agent, from hello's `launch`.
enum LaunchVia {
  /// herdr-core, with its templates.
  hc,

  /// A new tmux window; tmux has no templates.
  tmux,

  /// An Ovchar session, kept by pocketd's own supervisor; no templates.
  ovchar,

  /// Ovchar, whose supervisor is not running: the person starts it first.
  ovcharStopped,

  /// Nowhere: this machine cannot start agents from the phone.
  none;

  /// A hello without `launch` (or no hello yet) is a pocketd from before tmux: herdr-core.
  static LaunchVia fromHello(Map<String, Object?>? hello) {
    if (hello == null || !hello.containsKey('launch')) return hc;
    return switch (hello['launch']) {
      'hc' => hc,
      'tmux' => tmux,
      'ovchar' => ovchar,
      null when hello['backend'] == 'ovchar' => ovcharStopped,
      _ => none,
    };
  }
}

/// An agent installed on a machine that the phone can start.
class AgentChoice {
  const AgentChoice({required this.kind, required this.label});

  factory AgentChoice.fromJson(Map<String, Object?> j) =>
      AgentChoice(kind: j['kind']! as String, label: j['label']! as String);

  final String kind;
  final String label;
}

/// An hc template: a named agent setup with its own first message.
class TemplateChoice {
  const TemplateChoice({required this.name, required this.description});

  factory TemplateChoice.fromJson(Map<String, Object?> j) => TemplateChoice(
    name: j['name']! as String,
    description: j['description'] as String? ?? '',
  );

  final String name;
  final String description;
}

class Kinds {
  const Kinds({required this.agents, required this.templates});

  factory Kinds.fromJson(Map<String, Object?> j) => Kinds(
    agents: [
      for (final a in j['agents']! as List)
        AgentChoice.fromJson(a as Map<String, Object?>),
    ],
    templates: [
      for (final t in j['templates']! as List)
        TemplateChoice.fromJson(t as Map<String, Object?>),
    ],
  );

  final List<AgentChoice> agents;
  final List<TemplateChoice> templates;
}

/// What to start: exactly one of [kind] or [template].
class StartRequest {
  const StartRequest({
    required this.cwd,
    this.kind,
    this.template,
    this.message,
    this.requestId,
  });

  final String cwd;
  final String? kind;
  final String? template;
  final String? message;

  /// The same for a retry of this start: Ovchar answers the session it already started.
  final String? requestId;

  Map<String, Object?> toJson() => {
    'cwd': cwd,
    'kind': ?kind,
    'template': ?template,
    'message': ?message,
    'request_id': ?requestId,
  };
}
