import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/wire/fs.dart' show formatSize;

import '../../data/models/chat_state.dart';
import '../../data/models/slash_command.dart';
import '../../data/repositories/agents_repository.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/repositories/files_repository.dart';
import '../../data/services/pocketd_client.dart';
import '../../data/wire/agent.dart';
import '../../data/wire/ask.dart';
import '../../data/wire/chat_event.dart';
import '../../data/wire/cursor.dart';
import '../home/answerer.dart';
import '../shell/toast.dart';

/// One agent's chat: its events, the draft being typed, and what the person can do.
/// A photo on its way to, or already beside, the agent.
class Attachment {
  Attachment({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;

  /// Where it is on the machine; null while uploading.
  String? path;

  bool get uploading => path == null;
}

class ChatViewModel extends ChangeNotifier {
  ChatViewModel({
    required this.backend,
    this.files,
    required this.source,
    required MachineAgent initial,
    required this.toasts,
    Answerer? answerer,
    String? sendWhenReady,
  }) : _item = initial,
       _sendWhenReady = sendWhenReady {
    if (sendWhenReady != null) draft = sendWhenReady;
    _answerer = answerer ?? Answerer(source: source, toasts: toasts);
    _answerer.addListener(notifyListeners);
  }

  final ChatBackend backend;

  /// Files on the agent's machine, for its folder and the paths in its chat.
  final FilesBackend? files;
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

  /// A new agent's first message: sent once it is idle (past a trust prompt, say).
  String? _sendWhenReady;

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
        if (_sendWhenReady != null &&
            agent.phase == Phase.idle &&
            !_item.stale &&
            !sending) {
          _sendWhenReady = null;
          unawaited(send());
        }
      }
    });
  }

  void _open() {
    if (!agent.hasChat) return;
    _chat = backend
        .open(machineId, terminal)
        .listen(
          (s) {
            // Older pages of another log belong to another session.
            final was = state.cursor?.file;
            if (was != null && s.cursor != null && s.cursor!.file != was) {
              _older = const [];
              _olderStart = null;
              _olderHasOlder = true;
            }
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
  String? get errorText => error == null ? null : reasonOf(error!);

  @override
  void dispose() {
    _answerer.removeListener(notifyListeners);
    _answerer.removeListener(notifyListeners);
    unawaited(_chat?.cancel());
    unawaited(_agents?.cancel());
    super.dispose();
  }

  /// What went wrong, in words for a toast.
  static String reasonOf(Object e) => switch (e) {
    RpcException(:final message) => message,
    HcNotRunning() => 'herdr-core is not running there',
    PromptShowing(:final message) => message,
    ScreenChanged() => 'the screen changed, look again',
    StateError(:final message) => message,
    _ => 'the connection failed',
  };

  /// The agent's `/` menu, asked for the first time the person types a trigger.
  List<SlashCommand>? commands;
  bool _loadingCommands = false;

  /// A word being typed at the very start: `/cav` or `$rev`, nothing after it yet.
  static final _typingCommand = RegExp(r'^[/$][^\s]*$');

  /// The draft as the person types it.
  void edit(String text) {
    draft = text;
    if (_typingCommand.hasMatch(text) && commands == null) {
      unawaited(_loadCommands());
    }
    notifyListeners();
  }

  Future<void> _loadCommands() async {
    if (_loadingCommands || _item.stale) return;
    _loadingCommands = true;
    try {
      commands = await backend.listCommands(machineId, terminal);
    } on Object {
      // No menu is no loss: the person can still type the command.
    } finally {
      _loadingCommands = false;
      notifyListeners();
    }
  }

  /// What the draft's first word could complete to; empty when it is not a command.
  List<SlashCommand> get suggestions {
    final list = commands;
    if (list == null || !_typingCommand.hasMatch(draft)) return const [];
    final trigger = draft[0];
    final q = draft.substring(1).toLowerCase();
    final matching = list.where(
      (c) => c.trigger == trigger && c.name.toLowerCase().contains(q),
    );
    // Names that start with what was typed come first; a full match closes the list.
    final starts = matching.where((c) => c.name.toLowerCase().startsWith(q));
    final rest = matching.where((c) => !c.name.toLowerCase().startsWith(q));
    final out = [...starts, ...rest];
    if (out.length == 1 && out.single.name.toLowerCase() == q) return const [];
    return out.take(30).toList();
  }

  /// Puts [command] in the draft, ready for its arguments.
  void pick(SlashCommand command) {
    draft = '${command.typed} ';
    notifyListeners();
  }

  /// The built-in a sent line runs, whose answer is drawn on the terminal, not logged.
  SlashCommand? _panelFor(String text) {
    final word = text.split(RegExp(r'\s')).first;
    return commands?.where((c) => c.builtin && c.typed == word).firstOrNull;
  }

  /// hc takes at most this much in one file.
  static const maxAttachBytes = 8 * 1024 * 1024;

  /// Photos waiting to go with the next message, shown above the input.
  final List<Attachment> attachments = [];

  /// Something to send, and no photo still uploading.
  bool get canSend =>
      !sending &&
      !attachments.any((a) => a.uploading) &&
      (draft.trim().isNotEmpty || attachments.isNotEmpty);

  /// Puts a photo beside the agent at once; its path goes with the next message.
  /// Never sends.
  Future<void> attach(Uint8List bytes, String name) async {
    if (bytes.length > maxAttachBytes) {
      toasts.show(
        'Too big to attach: ${formatSize(bytes.length)} (8 MB at most)',
      );
      return;
    }
    final a = Attachment(name: name, bytes: bytes);
    attachments.add(a);
    notifyListeners();
    try {
      a.path = await backend.put(machineId, terminal, name, bytes);
    } on Object catch (e) {
      attachments.remove(a);
      toasts.show('Not attached: ${reasonOf(e)}');
    } finally {
      notifyListeners();
    }
  }

  void removeAttachment(Attachment a) {
    attachments.remove(a);
    notifyListeners();
  }

  /// Presses navigation keys for a command's panel.
  Future<void> press(List<String> keys) async {
    try {
      await backend.pressKeys(machineId, terminal, keys);
    } on Object catch (e) {
      toasts.show('Not pressed: ${reasonOf(e)}');
    }
  }

  /// Send the draft. It stays in [draft] until the agent has it, and comes back
  /// (still there) with the reason when it fails. Returns the built-in it ran, if any:
  /// its panel is on the terminal screen.
  Future<SlashCommand?> send() async {
    if (!canSend) return null;
    final typed = draft.trim();
    // The agent reads a photo by its path, after what the person wrote.
    final sent = [
      typed,
      for (final a in attachments) a.path!,
    ].where((p) => p.isNotEmpty).toList();
    final text = sent.join(' ');
    sending = true;
    notifyListeners();
    try {
      if (_item.stale) {
        throw StateError('${_item.machineName} is not reachable.');
      }
      await backend.send(machineId, terminal, text);
      draft = '';
      attachments.clear();
      return _panelFor(text);
    } on Object catch (e) {
      // pocketd's words stand alone when it could not tell: it may have been sent.
      toasts.show(e is Unconfirmed ? e.message : 'Not sent: ${reasonOf(e)}');
      return null;
    } finally {
      sending = false;
      notifyListeners();
    }
  }

  Future<void> stop() async {
    try {
      await backend.interrupt(machineId, terminal);
    } on Object catch (e) {
      toasts.show("Couldn't stop it: ${reasonOf(e)}");
    }
  }

  /// Sets the agent's title. The new title shows when hc reports it back.
  Future<bool> rename(String title) async {
    try {
      await backend.rename(machineId, terminal, title);
      return true;
    } on Object catch (e) {
      toasts.show("Couldn't rename: ${reasonOf(e)}");
      return false;
    }
  }

  /// Ends the agent's program. True when the agent is gone afterwards, including
  /// when it was already gone, so the screen can leave.
  Future<bool> end() async {
    try {
      await backend.end(machineId, terminal);
      toasts.show('Ended');
      return true;
    } on RpcException catch (e) {
      if (e.data?['kind'] != 'not_found') {
        toasts.show("Couldn't end it: ${e.message}");
        return false;
      }
      toasts.show('That agent is already gone');
      return true;
    } on Object catch (e) {
      toasts.show("Couldn't end it: ${reasonOf(e)}");
      return false;
    }
  }

  Future<void> answer(String choiceId) => _answerer.answer(_item, choiceId);

  Future<void> answerMany(List<String> choiceIds) =>
      _answerer.answerMany(_item, choiceIds);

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
      toasts.show("Couldn't load older messages: ${reasonOf(e)}");
    } finally {
      loadingOlder = false;
      notifyListeners();
    }
  }
}
