import '../models/model_choice.dart';
import '../models/slash_command.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import '../models/chat_state.dart';
import '../services/link.dart';
import '../services/pocketd_client.dart';
import '../wire/cursor.dart';
import 'agents_repository.dart';

/// The last chat state per agent, so a chat paints at once.
abstract interface class ChatCache {
  Future<ChatState?> load(String key);
  Future<void> save(String key, ChatState state);
}

/// What the chat view model needs.
abstract interface class ChatBackend {
  /// [subagent] opens that subagent's own thread (the tool call that started it).
  Stream<ChatState> open(String machineId, String terminal, {String? subagent});
  Future<SendResult> send(
    String machineId,
    String terminal,
    String text, {
    String? screenHash,
    bool retry = false,
    int? since,
    String? sinceFile,
    String? runId,
  });
  Future<void> interrupt(String machineId, String terminal, {String? runId});
  Future<void> end(String machineId, String terminal, {String? runId});
  Future<OlderPage> loadOlder(
    String machineId,
    String terminal,
    Cursor before, {
    String? subagent,
  });
  Future<String> readScreen(String machineId, String terminal, {int lines});
  Future<List<SlashCommand>> listCommands(String machineId, String terminal);
  Future<List<ModelChoice>> models(String machineId, String terminal);
  Future<String> setModel(
    String machineId,
    String terminal,
    String id, {
    String? runId,
  });
  Future<void> pressKeys(
    String machineId,
    String terminal,
    List<String> keys, {
    String? screenHash,
    String? runId,
  });

  /// Text typed straight into a plain shell: no Enter.
  Future<void> typeText(
    String machineId,
    String terminal,
    String text, {
    String? runId,
  });

  /// A short markdown summary of the session, written by [cli] with [model] on its machine.
  Future<String> summarize(
    String machineId,
    String terminal, {
    required String cli,
    required String model,
  });

  /// The screen and its hash, to send keys or a line back against.
  Future<Screen> readShown(String machineId, String terminal);

  /// A terminal's screen drawn live; subscribes when listened to, stops when cancelled.
  Stream<ScreenUpdate> screen(String machineId, String terminal);

  /// Puts a file beside the agent and returns where it landed.
  Future<String> put(
    String machineId,
    String terminal,
    String name,
    Uint8List bytes, {
    String? runId,
  });
}

class ChatRepository implements ChatBackend {
  ChatRepository({required this.feed, required this.cache});

  /// Events kept per agent in the cache.
  static const keep = 300;

  final MachineFeed feed;
  final ChatCache cache;

  PocketdClient _client(String machineId) {
    final c = feed.clientFor(machineId);
    if (c == null || feed.linkStates[machineId] != LinkState.ready) {
      throw StateError('This machine is not reachable.');
    }
    return c;
  }

  @override
  Stream<ChatState> open(
    String machineId,
    String terminal, {
    String? subagent,
  }) {
    late final StreamController<ChatState> out;
    _Session? session;
    out = StreamController<ChatState>(
      onListen: () {
        session = _Session(this, machineId, terminal, subagent, out)..start();
      },
      onCancel: () => session?.close(),
    );
    return out.stream;
  }

  @override
  Future<SendResult> send(
    String machineId,
    String terminal,
    String text, {
    String? screenHash,
    bool retry = false,
    int? since,
    String? sinceFile,
    String? runId,
  }) => _client(machineId).send(
    terminal,
    text,
    screenHash: screenHash,
    retry: retry,
    since: since,
    sinceFile: sinceFile,
    runId: runId,
  );

  @override
  Stream<ScreenUpdate> screen(String machineId, String terminal) =>
      _client(machineId).screen(terminal);

  @override
  Future<Screen> readShown(String machineId, String terminal) =>
      _client(machineId).readShown(terminal);

  @override
  Future<void> interrupt(String machineId, String terminal, {String? runId}) =>
      _client(machineId).interrupt(terminal, runId: runId);

  @override
  Future<void> end(String machineId, String terminal, {String? runId}) =>
      _client(machineId).end(terminal, runId: runId);

  @override
  Future<OlderPage> loadOlder(
    String machineId,
    String terminal,
    Cursor before, {
    String? subagent,
  }) => _client(machineId).older(terminal, before, subagent: subagent);

  @override
  Future<String> readScreen(
    String machineId,
    String terminal, {
    int lines = 200,
  }) => _client(machineId).readScreen(terminal, lines: lines);

  @override
  Future<List<SlashCommand>> listCommands(String machineId, String terminal) =>
      _client(machineId).commands(terminal);

  @override
  Future<List<ModelChoice>> models(String machineId, String terminal) =>
      _client(machineId).models(terminal);

  @override
  Future<String> setModel(
    String machineId,
    String terminal,
    String id, {
    String? runId,
  }) => _client(machineId).setModel(terminal, id, runId: runId);

  @override
  Future<String> put(
    String machineId,
    String terminal,
    String name,
    Uint8List bytes, {
    String? runId,
  }) async {
    final client = _client(machineId);
    // Up to 8 MB: encoded off the UI isolate.
    final b64 = await Isolate.run(() => base64Encode(bytes));
    return client.put(terminal, name, b64, runId: runId);
  }

  @override
  Future<void> pressKeys(
    String machineId,
    String terminal,
    List<String> keys, {
    String? screenHash,
    String? runId,
  }) =>
      _client(machineId)
          .keys(terminal, keys, screenHash: screenHash, runId: runId);

  @override
  Future<void> typeText(
    String machineId,
    String terminal,
    String text, {
    String? runId,
  }) => _client(machineId).type(terminal, text, runId: runId);

  @override
  Future<String> summarize(
    String machineId,
    String terminal, {
    required String cli,
    required String model,
  }) => _client(machineId).summarize(terminal, cli: cli, model: model);
}

/// One open chat: cached copy first, then live, stale again if the link drops, resumed
/// from the cursor when it comes back.
class _Session {
  _Session(this.repo, this.machineId, this.terminal, this.subagent, this.out);

  final ChatRepository repo;
  final String machineId;
  final String terminal;
  final String? subagent;
  final StreamController<ChatState> out;

  String get _key => subagent == null
      ? '$machineId/$terminal'
      : '$machineId/$terminal/sub/$subagent';

  ChatState _state = const ChatState(stale: true);
  StreamSubscription<Map<String, LinkState>>? _links;
  StreamSubscription<ChatDelta>? _deltas;
  StreamSubscription<(String, String?)>? _live;
  PocketdClient? _client;
  String? _sub;
  bool _busy = false;

  /// The link changed while a subscribe was in flight: look again when it ends.
  bool _again = false;
  bool _closed = false;

  Future<void> start() async {
    final cached = await repo.cache.load(_key);
    if (_closed) return;
    if (cached != null) {
      _state = cached.copyWith(stale: true);
      out.add(_state);
    }
    _links = repo.feed.links.listen((_) => _attempt());
    await _attempt();
  }

  void _emit(ChatState s) {
    _state = s;
    if (!_closed) out.add(s);
  }

  Future<void> _attempt() async {
    if (_closed) return;
    if (_busy) {
      _again = true;
      return;
    }
    final ready = repo.feed.linkStates[machineId] == LinkState.ready;
    final client = repo.feed.clientFor(machineId);
    if (!ready || client == null) {
      if (_sub != null || !_state.stale) {
        await _drop();
        _emit(_state.copyWith(stale: true));
        unawaited(_save());
      }
      return;
    }
    if (_sub != null && identical(_client, client)) return;
    _busy = true;
    try {
      await _drop();
      // Listen before asking, and keep only our subscription's deltas once we know its id.
      final early = <ChatDelta>[];
      String? mine;
      await _deltas?.cancel();
      _deltas = client.allChatEvents.listen((d) {
        if (mine == null) {
          early.add(d);
        } else if (d.sub == mine) {
          _emit(
            _state
                .apply(d.events, d.cursor, model: d.model)
                .copyWith(stale: false),
          );
        }
      });
      final earlyLive = <(String, String?)>[];
      await _live?.cancel();
      _live = client.allChatLive.listen((l) {
        final (sub, text) = l;
        if (mine == null) {
          earlyLive.add(l);
        } else if (sub == mine) {
          _emit(_state.withLive(text));
        }
      });
      final w = await client.subscribeChat(
        terminal,
        cursor: _state.cursor,
        subagent: subagent,
      );
      if (_closed) {
        _quiet(client.unsubscribeChat(w.sub));
        return;
      }
      mine = w.sub;
      _sub = w.sub;
      _client = client;
      var next = _state.snapshot(
        events: w.events,
        cursor: w.cursor,
        start: w.start,
        hasOlder: w.hasOlder,
        model: w.model,
      );
      for (final d in early.where((d) => d.sub == mine)) {
        next = next.apply(d.events, d.cursor, model: d.model);
      }
      final live = earlyLive.where((l) => l.$1 == mine).lastOrNull;
      _emit(live == null ? next : next.withLive(live.$2));
      unawaited(_save());
    } on Object catch (e) {
      await _deltas?.cancel();
      _deltas = null;
      await _live?.cancel();
      _live = null;
      if (!_closed) out.addError(e);
    } finally {
      _busy = false;
      // A reconnect during the subscribe (say, after a new pocketd was uploaded) left
      // this chat on a connection that went quiet: follow the link as it is now.
      if (_again) {
        _again = false;
        unawaited(_attempt());
      }
    }
  }

  Future<void> _drop() async {
    await _deltas?.cancel();
    _deltas = null;
    await _live?.cancel();
    _live = null;
    // Without the link nothing on screen is known any more.
    if (_state.live != null) _state = _state.withLive(null);
    _sub = null;
    _client = null;
  }

  Future<void> _save() =>
      repo.cache.save(_key, _state.trimmed(ChatRepository.keep));

  Future<void> close() async {
    _closed = true;
    await _links?.cancel();
    final sub = _sub;
    final client = _client;
    await _drop();
    if (sub != null && client != null) {
      _quiet(client.unsubscribeChat(sub));
    }
    await _save();
  }
}

/// Fire and forget: a failed unsubscribe changes nothing for the person.
void _quiet(Future<void> f) =>
    unawaited(f.then<void>((_) {}, onError: (Object _) {}));
