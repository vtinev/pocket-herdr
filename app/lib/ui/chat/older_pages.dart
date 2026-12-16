import '../../data/models/chat_state.dart';
import '../../data/services/pocketd_client.dart';
import '../../data/wire/chat_event.dart';
import '../../data/wire/cursor.dart';

/// Older pages the person scrolled to, kept above every live update of a chat or a
/// subagent thread so a new event never takes them away.
class OlderPages {
  List<ChatEvent> _events = const [];
  Cursor? _start;
  bool _hasOlder = true;

  void clear() {
    _events = const [];
    _start = null;
    _hasOlder = true;
  }

  /// [live] with the kept pages above it. Pages of another log ([wasFile] was the log
  /// shown) belong to another session and go.
  ChatState over(ChatState live, {String? wasFile}) {
    if (wasFile != null &&
        live.cursor != null &&
        live.cursor!.file != wasFile) {
      clear();
    }
    return _events.isEmpty
        ? live
        : live.prepend(_events, _hasOlder && live.hasOlder, start: _start);
  }

  /// Keeps [page] and returns [shown] with it on top.
  ChatState add(ChatState shown, OlderPage page) {
    _events = [
      ...page.events,
      ..._events.where((e) => !page.events.any((p) => p.key == e.key)),
    ];
    _start = page.start;
    _hasOlder = page.hasOlder;
    return shown.prepend(page.events, page.hasOlder, start: page.start);
  }
}
