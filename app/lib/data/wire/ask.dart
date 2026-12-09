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
  const Choice({
    required this.id,
    required this.label,
    required this.primary,
    this.detail,
    this.unavailable,
    this.checked = false,
  });

  factory Choice.fromJson(Map<String, Object?> json) => Choice(
    id: json['id']! as String,
    label: json['label']! as String,
    primary: json['primary']! as bool,
    detail: json['detail'] as String?,
    unavailable: json['unavailable'] as String?,
    checked: json['checked'] as bool? ?? false,
  );

  final String id;
  final String label;
  final bool primary;

  /// A line under the label: what the option means. Absent from older pocketd.
  final String? detail;

  /// Why the phone cannot answer this choice; the card shows it dimmed with this reason.
  final String? unavailable;

  /// A multi-select option's box as the screen shows it.
  final bool checked;

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'primary': primary,
    if (detail != null) 'detail': detail,
    if (unavailable != null) 'unavailable': unavailable,
    if (checked) 'checked': true,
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
    this.multi = false,
    this.tabs = const [],
    this.tab,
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
    multi: json['multi'] as bool? ?? false,
    tabs: [for (final t in json['tabs'] as List? ?? const []) t as String],
    tab: json['tab'] as String?,
  );

  /// Names the prompt as it was on screen; pocketd refuses an answer if it changed.
  final String id;
  final AskKind kind;
  final String subject;
  final String? command;
  final List<Choice> choices;
  final Risk risk;

  /// Several choices are ticked, then submitted together.
  final bool multi;

  /// The tab bar of a call with several questions, and the tab showing now.
  final List<String> tabs;
  final String? tab;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.wire,
    'subject': subject,
    if (command != null) 'command': command,
    'choices': [for (final c in choices) c.toJson()],
    'risk': risk.wire,
    if (multi) 'multi': true,
    if (tabs.isNotEmpty) 'tabs': tabs,
    if (tab != null) 'tab': tab,
  };
}
