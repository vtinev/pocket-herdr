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
  });

  final String cwd;
  final String? kind;
  final String? template;
  final String? message;

  Map<String, Object?> toJson() => {
    'cwd': cwd,
    'kind': ?kind,
    'template': ?template,
    'message': ?message,
  };
}
