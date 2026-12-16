import 'dart:convert';

import 'cache_store.dart';

/// Which agent a draft was typed for: its run, its conversation (log file) and its
/// title, as the chat knew them at the last edit. All null for a legacy draft.
class DraftStamp {
  const DraftStamp({this.runId, this.file, this.title});

  final String? runId;
  final String? file;
  final String? title;
}

/// Text typed to an agent and not sent.
class Draft {
  const Draft({required this.text, this.stamp = const DraftStamp()});

  final String text;
  final DraftStamp stamp;
}

/// What is kept at one address: the draft in the composer and the drafts waiting to
/// be restored, oldest first.
class DraftEntry {
  const DraftEntry({this.current, this.waiting = const []});

  final Draft? current;
  final List<Draft> waiting;

  bool get isEmpty => current == null && waiting.isEmpty;
}

/// What the person typed to each agent and has not sent, kept across app runs.
/// Typing changes memory only; [save] writes it down, on leaving a chat or the app.
class Drafts {
  Drafts(this._prefs);

  static const _key = 'chat.drafts';
  final PrefStore _prefs;
  final _entries = <String, DraftEntry>{};

  /// Bumped on every change. [_written] is the last revision on disk, [_queued] the
  /// last one handed to a write.
  int _revision = 0;
  int _written = 0;
  int _queued = 0;

  /// The last write, for tests and for a caller that must wait on it. Never fails.
  Future<void> saved = Future.value();

  /// Told when a write fails; the app shows a toast. The next [save] tries again.
  void Function(Object error)? onSaveFailed;

  /// Something changed that is not on disk yet.
  bool get dirty => _revision != _written;

  Future<void> load() async {
    try {
      final raw = await _prefs.read(_key);
      if (raw == null) return;
      final all = jsonDecode(raw) as Map<String, Object?>;
      for (final e in all.entries) {
        final entry = _decodeEntry(e.value);
        if (entry != null && !entry.isEmpty) _entries[e.key] = entry;
      }
    } on Object {
      // A broken file costs drafts, never the app.
    }
  }

  static String keyOf(String machineId, String terminal) =>
      '$machineId\n$terminal';

  /// The drafts kept at [key]; an empty entry when there are none.
  DraftEntry entry(String key) => _entries[key] ?? const DraftEntry();

  /// The composer's text at [key], stamped for the agent it is typed to. Blank text
  /// clears the current draft; the waiting ones stay.
  void setCurrent(String key, String text, DraftStamp stamp) {
    _put(
      key,
      DraftEntry(
        current: text.trim().isEmpty ? null : Draft(text: text, stamp: stamp),
        waiting: entry(key).waiting,
      ),
    );
  }

  /// Moves the current draft to the end of the waiting list. Nothing when there is none.
  void park(String key) {
    final old = entry(key);
    final current = old.current;
    if (current == null) return;
    _put(key, DraftEntry(waiting: [...old.waiting, current]));
  }

  /// Takes the newest waiting draft out of the list and returns it; null when none
  /// waits. The current draft is left as it is: the caller decides where the text goes.
  Draft? restoreNewest(String key) {
    final waiting = entry(key).waiting;
    if (waiting.isEmpty) return null;
    discardNewest(key);
    return waiting.last;
  }

  /// Adds [draft] at the end of the waiting list. Blank text adds nothing.
  void addWaiting(String key, Draft draft) {
    if (draft.text.trim().isEmpty) return;
    final old = entry(key);
    _put(
      key,
      DraftEntry(current: old.current, waiting: [...old.waiting, draft]),
    );
  }

  /// Takes this very [draft] out of the waiting list. Nothing when it is not there.
  void removeWaiting(String key, Draft draft) {
    final old = entry(key);
    if (!old.waiting.any((d) => identical(d, draft))) return;
    _put(
      key,
      DraftEntry(
        current: old.current,
        waiting: [
          for (final d in old.waiting)
            if (!identical(d, draft)) d,
        ],
      ),
    );
  }

  /// Drops the newest waiting draft for good. Nothing when none waits.
  void discardNewest(String key) {
    final old = entry(key);
    if (old.waiting.isEmpty) return;
    _put(
      key,
      DraftEntry(
        current: old.current,
        waiting: old.waiting.sublist(0, old.waiting.length - 1),
      ),
    );
  }

  void _put(String key, DraftEntry next) {
    final before = jsonEncode(_encodeEntry(entry(key)));
    if (next.isEmpty) {
      _entries.remove(key);
    } else {
      _entries[key] = DraftEntry(
        current: next.current,
        waiting: List.unmodifiable(next.waiting),
      );
    }
    if (jsonEncode(_encodeEntry(entry(key))) != before) _revision++;
  }

  /// Writes the drafts down when something changed since the last write handed out.
  /// Writes run one after another; a failed one is tried again by the next call.
  void save() {
    if (_revision == _queued) return;
    final revision = _revision;
    _queued = revision;
    final text = jsonEncode({
      for (final e in _entries.entries) e.key: _encodeEntry(e.value),
    });
    saved = saved.then((_) async {
      try {
        await _prefs.write(_key, text);
        _written = revision;
      } on Object catch (e) {
        // A newer write already queued carries this one's changes too.
        if (_queued == revision) _queued = _written;
        onSaveFailed?.call(e);
      }
    });
  }

  static Map<String, Object?> _encodeDraft(Draft d) => {
    't': d.text,
    if (d.stamp.runId != null) 'r': d.stamp.runId,
    if (d.stamp.file != null) 'f': d.stamp.file,
    if (d.stamp.title != null) 'n': d.stamp.title,
  };

  static Map<String, Object?> _encodeEntry(DraftEntry e) => {
    ...(e.current == null ? const {'t': ''} : _encodeDraft(e.current!)),
    if (e.waiting.isNotEmpty) 'w': [for (final d in e.waiting) _encodeDraft(d)],
  };

  static Draft? _decodeDraft(Object? v) {
    if (v is! Map) return null;
    final text = v['t'];
    if (text is! String || text.trim().isEmpty) return null;
    return Draft(
      text: text,
      stamp: DraftStamp(
        runId: v['r'] as String?,
        file: v['f'] as String?,
        title: v['n'] as String?,
      ),
    );
  }

  /// A plain string is a legacy draft: the current one, with an empty stamp.
  static DraftEntry? _decodeEntry(Object? v) {
    if (v is String) {
      return v.trim().isEmpty ? null : DraftEntry(current: Draft(text: v));
    }
    if (v is! Map) return null;
    final w = v['w'];
    return DraftEntry(
      current: _decodeDraft(v),
      waiting: List.unmodifiable([
        if (w is List)
          for (final d in w) ?_decodeDraft(d),
      ]),
    );
  }
}
