/// One model an agent's own picker offers.
class ModelChoice {
  const ModelChoice({
    required this.id,
    required this.label,
    this.note = '',
    this.current = false,
  });

  factory ModelChoice.fromJson(Map<String, Object?> json) => ModelChoice(
    id: json['id']! as String,
    label: json['label']! as String,
    note: json['note'] as String? ?? '',
    current: json['current'] as bool? ?? false,
  );

  /// What picks it: its label, or for OpenCode its `provider/model` id.
  final String id;
  final String label;
  final String note;

  /// The picker marks it as the one in use (Claude and Codex say; OpenCode does not).
  final bool current;
}
