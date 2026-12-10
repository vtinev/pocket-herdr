import 'dart:convert';

import 'cache_store.dart';

/// What the person typed to each agent and has not sent, kept across app runs.
/// Typing changes memory only; [save] writes it down, on leaving a chat or the app.
class Drafts {
  Drafts(this._prefs);

  static const _key = 'chat.drafts';
  final PrefStore _prefs;
  final _texts = <String, String>{};
  bool _dirty = false;

  /// The last write, for tests and for a caller that must wait on it.
  Future<void> saved = Future.value();

  Future<void> load() async {
    try {
      final raw = await _prefs.read(_key);
      if (raw == null) return;
      _texts.addAll((jsonDecode(raw) as Map).cast<String, String>());
    } on Object {
      // A broken file costs drafts, never the app.
    }
  }

  static String keyOf(String machineId, String terminal) =>
      '$machineId\n$terminal';

  String? operator [](String key) => _texts[key];

  void operator []=(String key, String text) {
    final had = _texts[key];
    if (text.trim().isEmpty) {
      _texts.remove(key);
    } else {
      _texts[key] = text;
    }
    if (had != _texts[key]) _dirty = true;
  }

  void save() {
    if (!_dirty) return;
    _dirty = false;
    final text = jsonEncode(_texts);
    saved = saved.then((_) => _prefs.write(_key, text));
  }
}
