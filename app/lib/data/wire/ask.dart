enum AskKind {
  permission('permission'),
  question('question'),
  auth('auth');

  const AskKind(this.wire);
  final String wire;

  static AskKind parse(Object? s) =>
      values.firstWhere((v) => v.wire == s, orElse: () => permission);
}

enum Risk {
  normal('normal'),
  high('high');

  const Risk(this.wire);
  final String wire;

  /// A risk this app does not know is treated as high: the guard errs on the safe side.
  static Risk parse(Object? s) =>
      values.firstWhere((v) => v.wire == s, orElse: () => high);
}

class Choice {
  const Choice({required this.id, required this.label, required this.primary});

  factory Choice.fromJson(Map<String, Object?> json) => Choice(
    id: json['id']! as String,
    label: json['label']! as String,
    primary: json['primary']! as bool,
  );

  final String id;
  final String label;
  final bool primary;

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'primary': primary,
  };
}

/// What an agent is waiting for the person to decide.
class Ask {
  const Ask({
    required this.id,
    required this.kind,
    required this.subject,
    required this.choices,
    required this.risk,
    this.command,
  });

  factory Ask.fromJson(Map<String, Object?> json) => Ask(
    id: json['id']! as String,
    kind: AskKind.parse(json['kind']),
    subject: json['subject']! as String,
    command: json['command'] as String?,
    choices: [
      for (final c in json['choices']! as List)
        Choice.fromJson(c as Map<String, Object?>),
    ],
    risk: Risk.parse(json['risk']),
  );

  /// Names the prompt as it was on screen; pocketd refuses an answer if it changed.
  final String id;
  final AskKind kind;
  final String subject;
  final String? command;
  final List<Choice> choices;
  final Risk risk;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.wire,
    'subject': subject,
    if (command != null) 'command': command,
    'choices': [for (final c in choices) c.toJson()],
    'risk': risk.wire,
  };
}
