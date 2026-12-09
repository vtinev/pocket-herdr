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
  );

  /// Oldest first.
  final List<ChatEvent> events;

  /// Where the log read so far ends.
  final Cursor? cursor;

  /// Where the first event here begins; what "older" is asked relative to.
  final Cursor? start;
  final bool hasOlder;
  final bool stale;

  ChatState copyWith({
    List<ChatEvent>? events,
    Cursor? cursor,
    Cursor? start,
    bool? hasOlder,
    bool? stale,
  }) => ChatState(
    events: events ?? this.events,
    cursor: cursor ?? this.cursor,
    start: start ?? this.start,
    hasOlder: hasOlder ?? this.hasOlder,
    stale: stale ?? this.stale,
  );

  /// New events at the end of the chat. An event with the same type and id as one
  /// already here replaces it in place. A delta that ends at or before the cursor (same
  /// file) was already seen and changes nothing.
  ChatState apply(List<ChatEvent> incoming, Cursor to) {
    final at = cursor;
    if (at != null && at.file == to.file && to.offset <= at.offset) return this;
    return copyWith(events: _merge(events, incoming), cursor: to);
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
    );
  }

  /// The window a fresh subscription returns, merged over what is already here.
  ChatState snapshot({
    required List<ChatEvent> events,
    required Cursor cursor,
    required Cursor start,
    required bool hasOlder,
  }) {
    // Another log file is another conversation (a new session): never merge the two.
    final sameLog = this.cursor == null || this.cursor!.file == cursor.file;
    final keepOlder = sameLog && this.start != null && this.events.isNotEmpty;
    return ChatState(
      events: sameLog ? _merge(this.events, events) : events,
      cursor: cursor,
      start: keepOlder ? this.start : start,
      hasOlder: keepOlder ? this.hasOlder : hasOlder,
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
    );
  }

  Map<String, Object?> toJson() => {
    'events': [for (final e in events) e.toJson()],
    if (cursor != null) 'cursor': cursor!.toJson(),
    if (start != null) 'start': start!.toJson(),
    'has_older': hasOlder,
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
