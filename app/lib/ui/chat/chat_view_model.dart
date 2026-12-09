import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/models/chat_state.dart';
import '../../data/repositories/agents_repository.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/services/pocketd_client.dart';
import '../../data/wire/agent.dart';
import '../../data/wire/ask.dart';
import '../../data/wire/chat_event.dart';
import '../../data/wire/cursor.dart';
import '../home/answerer.dart';
import '../shell/toast.dart';

/// One agent's chat: its events, the draft being typed, and what the person can do.
class ChatViewModel extends ChangeNotifier {
  ChatViewModel({
    required this.backend,
    required this.source,
    required MachineAgent initial,
    required this.toasts,
    Answerer? answerer,
  }) : _item = initial {
    _answerer = answerer ?? Answerer(source: source, toasts: toasts);
    _answerer.addListener(notifyListeners);
  }

  final ChatBackend backend;
  final AgentsSource source;
  final Toasts toasts;

  MachineAgent _item;
  ChatState state = const ChatState(stale: true);
  Object? error;
  String draft = '';
  bool sending = false;
  bool loadingOlder = false;

  StreamSubscription<ChatState>? _chat;
  StreamSubscription<List<MachineAgent>>? _agents;

  late final Answerer _answerer;

  // Older pages the person scrolled to. Kept here so a live update never takes them away.
  List<ChatEvent> _older = const [];
  Cursor? _olderStart;
  bool _olderHasOlder = true;

  MachineAgent get item => _item;
  Agent get agent => _item.agent;
  String get machineId => _item.machineId;
  String get terminal => _item.agent.terminal;

  /// The prompt the agent waits on, until it is answered or found gone.
  Ask? get pinnedAsk => _answerer.askFor(_item);
  bool get answering => _answerer.isAnswering(_item);

  /// Stop is offered while the agent works and the copy is live.
  bool get canStop => agent.phase == Phase.working && !_item.stale;

  void start() {
    _open();
    _agents = source.agents.listen((all) {
      final now = all.where(
        (a) => a.machineId == machineId && a.agent.terminal == terminal,
      );
      if (now.isNotEmpty) {
        _item = now.first;
        notifyListeners();
      }
    });
  }

  void _open() {
    if (!agent.hasChat) return;
    _chat = backend
        .open(machineId, terminal)
        .listen(
          (s) {
            state = _older.isEmpty
                ? s
                : s.prepend(
                    _older,
                    _olderHasOlder && s.hasOlder,
                    start: _olderStart,
                  );
            error = null;
            notifyListeners();
          },
          onError: (Object e) {
            error = e;
            notifyListeners();
          },
        );
  }

  /// Try opening a chat that failed.
  void reopen() {
    unawaited(_chat?.cancel());
    error = null;
    _open();
    notifyListeners();
  }

  /// Why the chat could not open, in words for the person.
  String? get errorText => error == null ? null : _reason(error!);

  @override
  void dispose() {
    _answerer.removeListener(notifyListeners);
    _answerer.removeListener(notifyListeners);
    unawaited(_chat?.cancel());
    unawaited(_agents?.cancel());
    super.dispose();
  }

  static String _reason(Object e) => switch (e) {
    RpcException(:final message) => message,
    HcNotRunning() => 'herdr-core is not running there',
    StateError(:final message) => message,
    _ => 'the connection failed',
  };

  /// Send the draft. It stays in [draft] until the agent has it, and comes back
  /// (still there) with the reason when it fails.
  Future<void> send() async {
    final text = draft.trim();
    if (text.isEmpty || sending) return;
    sending = true;
    notifyListeners();
    try {
      if (_item.stale) {
        throw StateError('${_item.machineName} is not reachable.');
      }
      await backend.send(machineId, terminal, text);
      draft = '';
    } on Object catch (e) {
      toasts.show('Not sent: ${_reason(e)}');
    } finally {
      sending = false;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    try {
      await backend.interrupt(machineId, terminal);
    } on Object catch (e) {
      toasts.show("Couldn't stop it: ${_reason(e)}");
    }
  }

  Future<void> answer(String choiceId) => _answerer.answer(_item, choiceId);

  /// Older events, when the person scrolls to the top.
  Future<void> loadOlder() async {
    final before = state.start;
    if (loadingOlder || !state.hasOlder || before == null) return;
    loadingOlder = true;
    notifyListeners();
    try {
      final page = await backend.loadOlder(machineId, terminal, before);
      _older = [
        ...page.events,
        ..._older.where((e) => !page.events.any((p) => p.key == e.key)),
      ];
      _olderStart = page.start;
      _olderHasOlder = page.hasOlder;
      _older = [
        ...page.events,
        ..._older.where((e) => !page.events.any((p) => p.key == e.key)),
      ];
      _olderStart = page.start;
      _olderHasOlder = page.hasOlder;
      state = state.prepend(page.events, page.hasOlder, start: page.start);
    } on Object catch (e) {
      toasts.show("Couldn't load older messages: ${_reason(e)}");
    } finally {
      loadingOlder = false;
      notifyListeners();
    }
  }
}
