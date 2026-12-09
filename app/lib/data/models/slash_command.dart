/// One entry of an agent's `/` menu: a built-in command, a skill or a custom command.
class SlashCommand {
  const SlashCommand({
    required this.name,
    required this.description,
    required this.trigger,
    required this.source,
  });

  factory SlashCommand.fromJson(Map<String, Object?> json) => SlashCommand(
    name: json['name']! as String,
    description: json['description'] as String? ?? '',
    trigger: json['trigger'] as String? ?? '/',
    source: json['source'] as String? ?? '',
  );

  /// Without the trigger: `compact`, `ecc:plan`.
  final String name;
  final String description;

  /// `/`, or `$` for a Codex skill.
  final String trigger;

  /// `builtin`, `user`, `project`, or the plugin's name.
  final String source;

  /// Built-ins draw on the terminal (a panel, a picker) instead of the chat log.
  bool get builtin => source == 'builtin';

  String get typed => '$trigger$name';
}
