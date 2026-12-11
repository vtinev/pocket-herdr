import '../wire/chat_event.dart';
import '../wire/cursor.dart';

/// What a chat shows. Immutable: every change is a new state, so the screen only rebuilds
/// when something really changed.
class ChatState {
  const ChatState({
    this.events = const [],
    this.cursor,
    this.start,
    this.hasOlder = false,
    this.stale = false,
    this.model,
    this.live,
  });

  factory ChatState.fromJson(Map<String, Object?> json) => ChatState(
    events: [
      for (final e in json['events']! as List)
        ?ChatEvent.tryFromJson(e as Map<String, Object?>),
    ],
    cursor: json['cursor'] == null
        ? null
        : Cursor.fromJson(json['cursor']! as Map<String, Object?>),
    start: json['start'] == null
        ? null
        : Cursor.fromJson(json['start']! as Map<String, Object?>),
    hasOlder: json['has_older'] as bool? ?? false,
    stale: true, // a saved copy is never live
    model: json['model'] as String?,
  );

  /// Oldest first.
  final List<ChatEvent> events;

  /// Where the log read so far ends.
  final Cursor? cursor;

  /// Where the first event here begins; what "older" is asked relative to.
  final Cursor? start;
  final bool hasOlder;
  final bool stale;

  /// The model the agent answers with, as its log last said (`claude-opus-5-5`).
  final String? model;

  /// What the agent's screen shows that its log has not caught up with yet (a step
  /// still running). Never saved: a saved copy is never live.
  final String? live;

  ChatState withLive(String? live) => ChatState(
    events: events,
    cursor: cursor,
    start: start,
    hasOlder: hasOlder,
    stale: stale,
    model: model,
    live: live,
  );

  ChatState copyWith({
    List<ChatEvent>? events,
    Cursor? cursor,
    Cursor? start,
    bool? hasOlder,
    bool? stale,
    String? model,
  }) => ChatState(
    events: events ?? this.events,
    cursor: cursor ?? this.cursor,
    start: start ?? this.start,
    hasOlder: hasOlder ?? this.hasOlder,
    stale: stale ?? this.stale,
    model: model ?? this.model,
    live: live,
  );

  /// New events at the end of the chat. An event with the same type and id as one
  /// already here replaces it in place. A delta that ends at or before the cursor (same
  /// file) was already seen and changes nothing.
  ChatState apply(List<ChatEvent> incoming, Cursor to, {String? model}) {
    final at = cursor;
    if (at != null && at.file == to.file && to.offset <= at.offset) return this;
    if (at != null && at.file != to.file) {
      // The agent moved to another log: another conversation, never merged with this one.
      return ChatState(
        events: incoming,
        cursor: to,
        stale: stale,
        model: model,
        live: live,
      );
    }
    return copyWith(events: _merge(events, incoming), cursor: to, model: model);
  }

  /// Older events at the top. Events already here are kept as they are (they are newer).
  ChatState prepend(List<ChatEvent> older, bool hasOlder, {Cursor? start}) {
    final known = {for (final e in events) e.key};
    return ChatState(
      events: [
        for (final e in older)
          if (!known.contains(e.key)) e,
        ...events,
      ],
      cursor: cursor,
      start: start ?? this.start,
      hasOlder: hasOlder,
      stale: stale,
      model: model,
      live: live,
    );
  }

  /// The window a fresh subscription returns, merged over what is already here.
  ChatState snapshot({
    required List<ChatEvent> events,
    required Cursor cursor,
    required Cursor start,
    required bool hasOlder,
    String? model,
  }) {
    // Another log file is another conversation (a new session): never merge the two.
    final sameLog = this.cursor == null || this.cursor!.file == cursor.file;
    // Only what came after our cursor continues what is shown. Without a cursor the
    // answer is a whole fresh window: it is the truth, the saved copy only painted early.
    final continues = this.cursor != null && sameLog;
    final keepOlder = continues && this.start != null && this.events.isNotEmpty;
    return ChatState(
      events: continues ? _merge(this.events, events) : events,
      cursor: cursor,
      start: keepOlder ? this.start : start,
      hasOlder: keepOlder ? this.hasOlder : hasOlder,
      model: model ?? (sameLog ? this.model : null),
    );
  }

  /// The newest [max] events, as kept in the cache. The older start is forgotten with them.
  ChatState trimmed(int max) {
    if (events.length <= max) return this;
    return ChatState(
      // The cursor goes too: resuming past dropped events would leave a hole, so the next
      // open takes a fresh window.
      events: events.sublist(events.length - max),
      hasOlder: false,
      stale: stale,
      model: model,
    );
  }

  Map<String, Object?> toJson() => {
    'events': [for (final e in events) e.toJson()],
    if (cursor != null) 'cursor': cursor!.toJson(),
    if (start != null) 'start': start!.toJson(),
    'has_older': hasOlder,
    if (model != null) 'model': model,
  };

  static List<ChatEvent> _merge(
    List<ChatEvent> base,
    List<ChatEvent> incoming,
  ) {
    final out = [...base];
    final index = {for (var i = 0; i < out.length; i++) out[i].key: i};
    for (final e in incoming) {
      final i = index[e.key];
      if (i != null) {
        out[i] = e;
      } else {
        index[e.key] = out.length;
        out.add(e);
      }
    }
    return out;
  }
}
