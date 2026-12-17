enum Role {
  user('user'),
  agent('agent');

  const Role(this.wire);
  final String wire;
  static Role parse(Object? s) =>
      values.firstWhere((v) => v.wire == s, orElse: () => agent);
}

enum ToolKind {
  read('read'),
  edit('edit'),
  bash('bash'),
  search('search'),
  web('web'),
  task('task'),
  other('other');

  const ToolKind(this.wire);
  final String wire;
  static ToolKind parse(Object? s) =>
      values.firstWhere((v) => v.wire == s, orElse: () => other);
}

enum ToolStatus {
  running('running'),
  ok('ok'),
  error('error');

  const ToolStatus(this.wire);
  final String wire;
  static ToolStatus parse(Object? s) =>
      values.firstWhere((v) => v.wire == s, orElse: () => running);
}

enum PlanStatus {
  pending('pending'),
  active('active'),
  done('done');

  const PlanStatus(this.wire);
  final String wire;
  static PlanStatus parse(Object? s) =>
      values.firstWhere((v) => v.wire == s, orElse: () => pending);
}

class PlanItem {
  const PlanItem({required this.text, required this.status});

  factory PlanItem.fromJson(Map<String, Object?> json) => PlanItem(
    text: json['text']! as String,
    status: PlanStatus.parse(json['status']),
  );

  final String text;
  final PlanStatus status;

  Map<String, Object?> toJson() => {'text': text, 'status': status.wire};
}

/// One thing in a chat. A later event with the same [key] replaces the earlier one.
sealed class ChatEvent {
  const ChatEvent();

  /// An event type a newer pocketd sends that this app does not know is `null`: skipped.
  static ChatEvent? tryFromJson(Map<String, Object?> json) {
    try {
      return ChatEvent.fromJson(json);
    } on FormatException {
      return null;
    }
  }

  factory ChatEvent.fromJson(Map<String, Object?> json) =>
      switch (json['type']) {
        'message' => ChatMessage(
          id: json['id']! as String,
          role: Role.parse(json['role']),
          text: json['text']! as String,
        ),
        'thinking' => ChatThinking(
          id: json['id']! as String,
          text: json['text']! as String,
        ),
        'tool' => ChatTool(
          id: json['id']! as String,
          name: json['name']! as String,
          kind: ToolKind.parse(json['kind']),
          title: json['title']! as String,
          status: ToolStatus.parse(json['status']),
          summary: json['summary'] as String?,
          diff: json['diff'] as String?,
          outputTail: json['output_tail'] as String?,
          truncated: json['truncated']! as bool,
        ),
        'plan' => ChatPlan(
          id: json['id']! as String,
          items: [
            for (final i in json['items']! as List)
              PlanItem.fromJson(i as Map<String, Object?>),
          ],
        ),
        'subagent' => ChatSubagent(
          id: json['id']! as String,
          parentToolId: json['parent_tool_id']! as String,
          title: json['title']! as String,
          model: json['model'] as String?,
        ),
        'notice' => ChatNotice(
          id: json['id']! as String,
          text: json['text']! as String,
          detail: json['detail'] as String?,
          markdown: json['markdown'] as bool? ?? false,
        ),
        final other => throw FormatException('unknown chat event type: $other'),
      };

  String get type;
  String get id;

  String get key => '$type:$id';

  Map<String, Object?> toJson();
}

class ChatMessage extends ChatEvent {
  const ChatMessage({required this.id, required this.role, required this.text});

  @override
  final String id;
  final Role role;
  final String text;

  @override
  String get type => 'message';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'id': id,
    'role': role.wire,
    'text': text,
  };
}

class ChatThinking extends ChatEvent {
  const ChatThinking({required this.id, required this.text});

  @override
  final String id;
  final String text;

  @override
  String get type => 'thinking';

  @override
  Map<String, Object?> toJson() => {'type': type, 'id': id, 'text': text};
}

class ChatTool extends ChatEvent {
  const ChatTool({
    required this.id,
    required this.name,
    required this.kind,
    required this.title,
    required this.status,
    required this.truncated,
    this.summary,
    this.diff,
    this.outputTail,
  });

  @override
  final String id;
  final String name;
  final ToolKind kind;
  final String title;
  final ToolStatus status;
  final String? summary;
  final String? diff;
  final String? outputTail;
  final bool truncated;

  @override
  String get type => 'tool';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'id': id,
    'name': name,
    'kind': kind.wire,
    'title': title,
    'status': status.wire,
    if (summary != null) 'summary': summary,
    if (diff != null) 'diff': diff,
    if (outputTail != null) 'output_tail': outputTail,
    'truncated': truncated,
  };
}

class ChatPlan extends ChatEvent {
  const ChatPlan({required this.id, required this.items});

  @override
  final String id;
  final List<PlanItem> items;

  @override
  String get type => 'plan';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'id': id,
    'items': [for (final i in items) i.toJson()],
  };
}

class ChatSubagent extends ChatEvent {
  const ChatSubagent({
    required this.id,
    required this.parentToolId,
    required this.title,
    this.model,
  });

  @override
  final String id;
  final String parentToolId;
  final String title;
  final String? model;

  @override
  String get type => 'subagent';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'id': id,
    'parent_tool_id': parentToolId,
    'title': title,
    if (model != null) 'model': model,
  };
}

/// Something that happened to the conversation, not said in it: a compaction, a
/// command's output ([detail]).
class ChatNotice extends ChatEvent {
  const ChatNotice({
    required this.id,
    required this.text,
    this.detail,
    this.markdown = false,
  });

  @override
  final String id;
  final String text;
  final String? detail;

  /// [detail] is prose to render (another agent's report), not raw output.
  final bool markdown;

  @override
  String get type => 'notice';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'id': id,
    'text': text,
    if (detail != null) 'detail': detail,
    if (markdown) 'markdown': true,
  };
}
