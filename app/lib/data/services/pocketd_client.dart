import '../models/model_choice.dart';
import '../wire/mods.dart';
import '../wire/project_info.dart';
import '../wire/launch.dart';
import '../wire/fs.dart';
import '../wire/preview.dart';
import '../wire/project_context.dart';
import '../models/slash_command.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../wire/agent.dart';
import '../wire/chat_event.dart';
import '../wire/cursor.dart';
import 'link.dart';

export 'link.dart' show RpcException;

/// pocketd could not serve us because app and machine run different versions.
class VersionMismatch implements Exception {
  const VersionMismatch(this.pocketdVersion);
  final String pocketdVersion;
}

/// The prompt on screen is no longer the one the person answered. Nothing was pressed.
class PromptChanged implements Exception {
  const PromptChanged();
}

/// The terminal no longer shows what the phone showed. Nothing was sent.
class ScreenChanged implements Exception {
  const ScreenChanged();
}

/// A prompt is showing that its card answers (or someone types at the desk): the line or
/// key was not sent. [message] says what to do.
class PromptShowing implements Exception {
  const PromptShowing(this.message);
  final String message;
}

/// A terminal screen as read, with the hash pocketd gives it: sent back with a key or a
/// line so pocketd can refuse them if the screen has moved on.
class Screen {
  const Screen(this.text, this.hash);
  final String text;
  final String? hash;
}

/// The keys went but the screen never showed them landing: the prompt is still there, in a
/// state the person has not seen.
class Unconfirmed implements Exception {
  const Unconfirmed([
    this.message = "Couldn't confirm; look again",
    this.logOffset,
    this.logFile,
  ]);

  /// The log [logOffset] is into.
  final String? logFile;

  /// For a message: where the agent's log stood before it was typed, so "Send again"
  /// can ask whether it arrived after all.
  final int? logOffset;

  /// pocketd's words: it says what it could not confirm and what to do next.
  final String message;
}

/// How a sent line is known to have reached the agent.
enum SendOutcome {
  /// Its log has it.
  seen,

  /// The agent shows it queued behind its turn; the log gets it when the turn ends.
  queued,

  /// No log to watch: the screen showed it leave the input box.
  trusted,
}

class SendResult {
  const SendResult(this.outcome, {this.logOffset, this.logFile});
  final String? logFile;
  final SendOutcome outcome;

  /// Where the agent's log stood before the line was typed.
  final int? logOffset;
}

/// The agent is not asking anything now. Nothing was pressed.
class NoPrompt implements Exception {
  const NoPrompt();
}

/// Another agent runs at this address now (pocketd code -32044): nothing was done.
/// Shown as "A new agent started here"; never retried by itself.
class AgentChanged implements Exception {
  const AgentChanged();
}

class HcNotRunning implements Exception {
  const HcNotRunning(this.socket);
  final String? socket;
}

class AgentsChanged {
  const AgentsChanged({required this.upsert, required this.removed});
  final List<Agent> upsert;
  final List<String> removed;
}

class ChatWindow {
  const ChatWindow({
    required this.sub,
    required this.events,
    required this.cursor,
    required this.start,
    required this.hasOlder,
    this.model,
  });
  final String sub;
  final List<ChatEvent> events;

  /// Where the log ends: hand it back to resume after a drop.
  final Cursor cursor;

  /// Where the first event here begins: hand it to [PocketdClient.older].
  final Cursor start;
  final bool hasOlder;
  final String? model;
}

class ChatDelta {
  const ChatDelta({
    required this.events,
    required this.cursor,
    this.sub = '',
    this.model,
  });

  final String? model;

  /// The subscription this belongs to.
  final String sub;
  final List<ChatEvent> events;
  final Cursor cursor;
}

class OlderPage {
  const OlderPage({
    required this.events,
    required this.start,
    required this.hasOlder,
  });
  final List<ChatEvent> events;
  final Cursor start;
  final bool hasOlder;
}

/// What a viewed terminal's screen stream says, in order.
sealed class ScreenUpdate {
  const ScreenUpdate();
}

/// The terminal's size when the view began: the emulator takes it before any bytes.
class ScreenStart extends ScreenUpdate {
  const ScreenStart(this.cols, this.rows);
  final int cols;
  final int rows;
}

/// Raw terminal output up to [seq] (a running count of frames).
/// The lines above the screen when the stream began, oldest first: a live attach
/// redraws only the screen, so without them there is nothing to scroll up to.
class ScreenHistory extends ScreenUpdate {
  const ScreenHistory(this.lines);
  final List<String> lines;
}

class ScreenBytes extends ScreenUpdate {
  const ScreenBytes(this.seq, this.bytes);
  final int seq;
  final Uint8List bytes;
}

class ScreenResized extends ScreenUpdate {
  const ScreenResized(this.cols, this.rows);
  final int cols;
  final int rows;
}

/// The hash pocketd gives the screen as it stood after frame [seq].
class ScreenHash extends ScreenUpdate {
  const ScreenHash(this.seq, this.hash);
  final int seq;
  final String hash;
}

/// pocketd started the picture over (a full redraw follows).
class ScreenReset extends ScreenUpdate {
  const ScreenReset(this.reason);
  final String reason;
}

/// The terminal ended, or pocketd stopped streaming it.
class ScreenClosed extends ScreenUpdate {
  const ScreenClosed(this.reason);
  final String reason;
}

/// The phone's view of one machine's pocketd.
class PocketdClient {
  PocketdClient(this._link);

  final Link _link;

  static const _window = 300;

  Future<Map<String, Object?>> _call(
    String method,
    Map<String, Object?> params,
  ) async {
    try {
      return await _link.call(method, params);
    } on RpcException catch (e) {
      throw switch (e.code) {
        -32010 => VersionMismatch(
          (e.data?['pocketd_version'] as String?) ?? '',
        ),
        -32020 => const PromptChanged(),
        -32021 => const NoPrompt(),
        -32022 => Unconfirmed(
          e.message,
          (e.data?['log_offset'] as num?)?.toInt(),
          e.data?['log_file'] as String?,
        ),
        -32023 => const ScreenChanged(),
        -32024 => PromptShowing(e.message),
        -32030 => HcNotRunning(e.data?['socket'] as String?),
        -32044 => const AgentChanged(),
        _ => e,
      };
    }
  }

  List<ChatEvent> _events(Object? raw) => [
    for (final e in raw! as List)
      ?ChatEvent.tryFromJson(e as Map<String, Object?>),
  ];

  /// Sources that are not answering (`hc`, `ovchar`), as pocketd last said: at hello,
  /// then with each agents update.
  List<String> get down => _down ?? _strings(_link.hello?['down']) ?? const [];
  List<String>? _down;

  static List<String>? _strings(Object? v) =>
      v is List ? [for (final s in v) s as String] : null;

  Future<List<Agent>> subscribeAgents() async {
    final r = await _call('agents.subscribe', {});
    _down = _strings(r['down']) ?? _down;
    return [
      for (final a in r['agents']! as List)
        Agent.fromJson(a as Map<String, Object?>),
    ];
  }

  Stream<AgentsChanged> get agentChanges =>
      _link.notifications.where((n) => n.method == 'agents.changed').map((n) {
        _down = _strings(n.params['down']) ?? _down;
        return AgentsChanged(
          upsert: [
            for (final a in n.params['upsert']! as List)
              Agent.fromJson(a as Map<String, Object?>),
          ],
          removed: [for (final t in n.params['removed']! as List) t as String],
        );
      });

  /// [subagent] is the tool call that started a subagent: its own thread, not the agent's.
  Future<ChatWindow> subscribeChat(
    String terminal, {
    Cursor? cursor,
    String? subagent,
  }) async {
    final r = await _call('chat.subscribe', {
      'terminal': terminal,
      'subagent': ?subagent,
      'window': _window,
      'cursor': ?cursor?.toJson(),
    });
    return ChatWindow(
      sub: r['sub']! as String,
      events: _events(r['events']),
      cursor: Cursor.fromJson(r['cursor']! as Map<String, Object?>),
      start: Cursor.fromJson(r['start']! as Map<String, Object?>),
      hasOlder: r['has_older']! as bool,
      model: r['model'] as String?,
    );
  }

  /// Every chat delta of every subscription on this link. Listen before subscribing, then
  /// keep the ones with your [ChatDelta.sub]: nothing between the reply and the listener is lost.
  /// What each subscription's agent shows on screen ahead of its log: (sub, text), the
  /// text null once nothing is.
  Stream<(String, String?)> get allChatLive => _link.notifications
      .where((n) => n.method == 'chat.live')
      .map((n) => (n.params['sub']! as String, n.params['text'] as String?));

  Stream<ChatDelta> get allChatEvents => _link.notifications
      .where((n) => n.method == 'chat.events')
      .map(
        (n) => ChatDelta(
          sub: n.params['sub']! as String,
          events: _events(n.params['events']),
          cursor: Cursor.fromJson(n.params['cursor']! as Map<String, Object?>),
          model: n.params['model'] as String?,
        ),
      );

  Future<OlderPage> older(
    String terminal,
    Cursor before, {
    String? subagent,
  }) async {
    final r = await _call('chat.older', {
      'terminal': terminal,
      'subagent': ?subagent,
      'before': before.toJson(),
      'limit': _window,
    });
    return OlderPage(
      events: _events(r['events']),
      start: Cursor.fromJson(r['start']! as Map<String, Object?>),
      hasOlder: r['has_older']! as bool,
    );
  }

  Future<void> unsubscribeChat(String sub) =>
      _call('chat.unsubscribe', {'sub': sub});

  /// Types a line into the agent. With [retry], a line the log has had since [since]
  /// is not typed again, and one still in the input box only gets its Enter.
  Future<SendResult> send(
    String terminal,
    String text, {
    String? screenHash,
    bool retry = false,
    int? since,
    String? sinceFile,
    String? runId,
  }) async {
    final r = await _call('agent.send', {
      'terminal': terminal,
      'text': text,
      'screen_hash': ?screenHash,
      if (retry) 'retry': true,
      'since': ?since,
      'since_file': ?sinceFile,
      'run_id': ?runId,
    });
    return SendResult(
      switch (r['sent']) {
        'seen' => SendOutcome.seen,
        'queued' => SendOutcome.queued,
        _ => SendOutcome.trusted,
      },
      logOffset: (r['log_offset'] as num?)?.toInt(),
      logFile: r['log_file'] as String?,
    );
  }

  Future<void> interrupt(String terminal, {String? runId}) =>
      _call('agent.interrupt', {'terminal': terminal, 'run_id': ?runId});

  /// Runs [cli] with [model] on this machine over the session's chat; its answer.
  Future<String> summarize(
    String terminal, {
    required String cli,
    required String model,
  }) async =>
      (await _call('agent.summarize', {
            'terminal': terminal,
            'cli': cli,
            'model': model,
          }))['text']
          as String? ??
      '';

  /// Formatted `User:` / `Agent:` transcript for on-phone or custom-endpoint summary.
  Future<String> transcript(String terminal, {int maxChars = 12000}) async =>
      (await _call('agent.transcript', {
            'terminal': terminal,
            'max_chars': maxChars,
          }))['text']
          as String? ??
      '';

  /// Bounded read-only snapshot of a project folder for on-phone / custom-endpoint Q&A.
  Future<ProjectContext> projectContext(
    String path,
    String query, {
    int maxBytes = 16000,
  }) async => ProjectContext.fromJson(
    await _call('project.context', {
      'path': path,
      'query': query,
      'max_bytes': maxBytes,
    }),
  );

  /// Answers a question about a project using a CLI on the machine.
  Future<ProjectAnswer> projectAsk(
    String path,
    String query, {
    required String cli,
    required String model,
  }) async {
    final r = await _call('project.ask', {
      'path': path,
      'query': query,
      'cli': cli,
      'model': model,
    });
    return ProjectAnswer(
      text: (r['text'] as String?) ?? '',
      sources: [
        for (final s in (r['sources'] as List?) ?? const [])
          if (s is String) s,
      ],
    );
  }

  Future<void> end(String terminal, {String? runId}) =>
      _call('agent.end', {'terminal': terminal, 'run_id': ?runId});

  Future<void> answer(
    String terminal,
    String askId,
    String choiceId, {
    String? runId,
  }) => _answer({
    'terminal': terminal,
    'ask_id': askId,
    'choice_id': choiceId,
    'run_id': ?runId,
  });

  /// A multi-select question: the choices to end up ticked, then Submit.
  Future<void> answerMany(
    String terminal,
    String askId,
    List<String> choiceIds, {
    String? runId,
  }) => _answer({
    'terminal': terminal,
    'ask_id': askId,
    'choice_ids': choiceIds,
    'run_id': ?runId,
  });

  Future<void> _answer(Map<String, Object?> params) async {
    try {
      await _call('ask.answer', params);
    } on RpcException catch (e) {
      // The agent was ended: its prompt is gone, not a failure to retry.
      if (e.code == -32040) throw const NoPrompt();
      rethrow;
    }
  }

  /// The agent's `/` menu: its built-ins, skills and custom commands.
  /// The models the agent's own picker offers (pocketd opens and closes it).
  Future<List<ModelChoice>> models(String terminal) async {
    final r = await _call('agent.models', {'terminal': terminal});
    return [
      for (final m in r['models']! as List<Object?>)
        ModelChoice.fromJson(m! as Map<String, Object?>),
    ];
  }

  /// Picks [id] in the agent's picker, for this session only; the label it now runs on.
  Future<String> setModel(String terminal, String id, {String? runId}) async {
    final r = await _call('agent.set_model', {
      'terminal': terminal,
      'id': id,
      'run_id': ?runId,
    });
    return r['model']! as String;
  }

  Future<List<SlashCommand>> commands(String terminal) async {
    final r = await _call('commands.list', {'terminal': terminal});
    return [
      for (final c in r['commands']! as List)
        SlashCommand.fromJson(c as Map<String, Object?>),
    ];
  }

  /// Navigation keys for a command's panel; pocketd refuses them while a prompt waits.
  Future<void> keys(
    String terminal,
    List<String> keys, {
    String? screenHash,
    String? runId,
  }) => _call('agent.keys', {
    'terminal': terminal,
    'keys': keys,
    'screen_hash': ?screenHash,
    'run_id': ?runId,
  });

  /// Text typed straight into a plain shell, as it is: no Enter (that is a key).
  Future<void> type(String terminal, String text, {String? runId}) => _call(
    'agent.type',
    {'terminal': terminal, 'text': text, 'run_id': ?runId},
  );

  /// A file beside the agent (a photo), as base64; returns its path there.
  Future<String> put(
    String terminal,
    String name,
    String base64, {
    String? runId,
  }) async =>
      (await _call('agent.put', {
            'terminal': terminal,
            'name': name,
            'data': base64,
            'run_id': ?runId,
          }))['path']!
          as String;

  /// Where this machine starts new agents, as its pocketd said at hello.
  LaunchVia get launchVia => _link.hello?['backend'] == 'ovchar'
      ? (down.contains('ovchar') ? LaunchVia.ovcharStopped : LaunchVia.ovchar)
      : LaunchVia.fromHello(_link.hello);

  /// The machine's user, as its pocketd said at hello: who new agents run as.
  String? get user => _link.hello?['user'] as String?;

  /// Starts Ovchar's supervisor on the machine; one already running is fine.
  Future<void> startOvchar() async {
    await _call('supervisor.start', {});
    _down = [...down]..remove('ovchar');
  }

  /// The agents installed there and hc's templates.
  Future<Kinds> kinds() async =>
      Kinds.fromJson(await _call('agents.kinds', {}));

  /// Starts an agent; returns its terminal.
  Future<String> start(StartRequest r) async =>
      (await _call('agent.start', r.toJson()))['terminal']! as String;

  Future<FsListing> listFolder(String path) async =>
      FsListing.fromJson(await _call('fs.list', {'path': path}));

  Future<FsFile> readFile(String path) async =>
      FsFile.fromJson(await _call('fs.read', {'path': path}));

  /// The loopback ports the machine's own programs listen on, sorted by port. Empty from
  /// a pocketd older than `preview.ports`: then the person types a port.
  Future<List<PreviewPort>> previewPorts() async {
    final Map<String, Object?> r;
    try {
      r = await _call('preview.ports', {});
    } on RpcException catch (e) {
      if (e.code == -32601) return const [];
      rethrow;
    }
    return [
      for (final p in r['ports'] as List? ?? const [])
        ?PreviewPort.tryFromJson((p as Map).cast<String, Object?>()),
    ];
  }

  /// The mods in the machine's mods folder.
  Future<List<ModInfo>> mods() async => [
    for (final m in (await _call('mods.list', {}))['mods']! as List)
      ModInfo.fromJson(m as Map<String, Object?>),
  ];

  /// Runs a mod's collect; what it printed.
  Future<ModOutput> runMod(
    String name, {
    String? arg,
    Map<String, String> options = const {},
  }) async => ModOutput.fromJson(
    (await _call('mods.run', {
      'name': name,
      'arg': ?arg,
      if (options.isNotEmpty) 'options': options,
    }))['blocks'],
  );

  /// The gallery mods on this machine: the version offered and what is installed.
  Future<List<GalleryStatus>> galleryStatus() async => [
    for (final m in (await _call('gallery.status', {}))['mods']! as List)
      GalleryStatus.fromJson(m as Map<String, Object?>),
  ];

  /// Installs or updates gallery mod [id]. [expect] is the digest of the copy on the
  /// machine, null when there is none; pocketd refuses when it no longer matches.
  Future<void> galleryInstall(String id, {required String? expect}) =>
      _call('gallery.install', {'id': id, 'expect': expect});

  /// Removes gallery mod [id], only while its digest is still [expect].
  Future<void> galleryRemove(String id, {required String expect}) =>
      _call('gallery.remove', {'id': id, 'expect': expect});

  /// Clones [url] into a stage on the machine. Nothing is installed or run.
  Future<ModFetch> fetchMod(String url) async =>
      ModFetch.fromJson(await _call('mods.fetch', {'url': url}));

  /// Installs a fetched stage, only while the machine still has [commit] for it.
  Future<void> installMod(String stage, String commit) =>
      _call('mods.install', {'stage': stage, 'commit': commit});

  /// A folder's git branch and logo.
  Future<ProjectInfo> projectInfo(String path) async =>
      ProjectInfo.fromJson(await _call('project.info', {'path': path}));

  /// Saves [text] over the file, only if it is still [expect]; its new version.
  Future<FsVersion> writeFile(
    String path,
    String text,
    FsVersion expect,
  ) async => FsVersion.fromJson(
    await _call('fs.write', {
      'path': path,
      'text': text,
      'expect': expect.toJson(),
    }),
  );

  /// One piece of any file, for saving it on the phone.
  Future<FsChunk> fileChunk(String path, int offset) async => FsChunk.fromJson(
    await _call('fs.chunk', {'path': path, 'offset': offset}),
  );

  /// The screen plus [lines] of history above it.
  Future<String> readScreen(String terminal, {int lines = 200}) async =>
      (await _call('screen.read', {
            'terminal': terminal,
            'lines': lines,
          }))['text']!
          as String;

  /// The screen with its hash, for a view that sends keys or lines back.
  Future<Screen> readShown(String terminal) async {
    final r = await _call('screen.read', {'terminal': terminal, 'lines': 200});
    return Screen(r['text']! as String, r['screen_hash'] as String?);
  }

  /// A terminal's screen as it is drawn, live: subscribes when listened to, unsubscribes
  /// when cancelled. Notifications that beat the reply are held until the sub is known.
  Stream<ScreenUpdate> screen(String terminal) {
    StreamSubscription<RpcNotification>? notes;
    String? sub;
    var cancelled = false;
    final held = <RpcNotification>[];
    late final StreamController<ScreenUpdate> out;

    ScreenUpdate? parse(RpcNotification n) {
      final p = n.params;
      return switch (n.method) {
        'screen.data' => ScreenBytes(
          (p['seq']! as num).toInt(),
          // The link decodes the base64 off the UI isolate; this is the test link's way.
          p['bytes'] as Uint8List? ?? base64Decode(p['b64']! as String),
        ),
        'screen.resize' => ScreenResized(
          (p['cols']! as num).toInt(),
          (p['rows']! as num).toInt(),
        ),
        'screen.hash' => ScreenHash(
          (p['seq']! as num).toInt(),
          p['hash']! as String,
        ),
        'screen.reset' => ScreenReset((p['reason'] as String?) ?? ''),
        'screen.closed' => ScreenClosed((p['reason'] as String?) ?? ''),
        _ => null,
      };
    }

    void route(RpcNotification n) {
      if (n.params['sub'] != sub) return;
      final u = parse(n);
      if (u != null && !out.isClosed) out.add(u);
    }

    out = StreamController<ScreenUpdate>(
      onListen: () async {
        notes = _link.notifications
            .where((n) => n.method.startsWith('screen.'))
            .listen((n) => sub == null ? held.add(n) : route(n));
        try {
          // Read first, so the history is in hand before any of the stream's bytes.
          // shortcut: plain text, so the history has no colours; the screen keeps them.
          final above = await readScreen(terminal)
              .then<String?>((t) => t, onError: (_) => null);
          final r = await _call('screen.subscribe', {'terminal': terminal});
          sub = r['sub']! as String;
          if (cancelled) {
            unawaited(
              _call('screen.unsubscribe', {
                'sub': sub!,
              }).catchError((_) => <String, Object?>{}),
            );
            return;
          }
          final rows = (r['rows']! as num).toInt();
          out.add(ScreenStart((r['cols']! as num).toInt(), rows));
          final lines = above?.split('\n') ?? const <String>[];
          if (lines.length > rows) {
            out.add(ScreenHistory(lines.sublist(0, lines.length - rows)));
          }
          held.forEach(route);
          held.clear();
        } on Object catch (e) {
          if (!out.isClosed) out.addError(e);
        }
      },
      onCancel: () async {
        cancelled = true;
        await notes?.cancel();
        final s = sub;
        if (s != null) {
          try {
            await _call('screen.unsubscribe', {'sub': s});
          } on Object {
            // The link is gone: so is the subscription.
          }
        }
      },
    );
    return out.stream;
  }
}
