import 'dart:convert';
import 'dart:typed_data';

import 'package:pocketdevdesk/data/models/model_choice.dart';
import 'package:pocketdevdesk/data/models/slash_command.dart';

import 'dart:async';

import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/repositories/chat_repository.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/data/wire/chat_event.dart';
import 'package:pocketdevdesk/data/wire/cursor.dart';

ChatMessage userMsg(String id, String text) =>
    ChatMessage(id: id, role: Role.user, text: text);
ChatMessage agentMsg(String id, String text) =>
    ChatMessage(id: id, role: Role.agent, text: text);
ChatTool tool(
  String id, {
  ToolStatus status = ToolStatus.ok,
  ToolKind kind = ToolKind.bash,
  String title = 'ls',
  String? diff,
  String? out,
  bool truncated = false,
  String name = 'Bash',
}) => ChatTool(
  id: id,
  name: name,
  kind: kind,
  title: title,
  status: status,
  diff: diff,
  outputTail: out,
  truncated: truncated,
);

Cursor cur(int offset, [String file = 'a.jsonl']) =>
    Cursor(file: file, offset: offset);

class MemoryChatCache implements ChatCache {
  final data = <String, ChatState>{};
  @override
  Future<ChatState?> load(String key) async => data[key];
  @override
  Future<void> save(String key, ChatState state) async => data[key] = state;
}

class FakeBackend implements ChatBackend {
  final controller = StreamController<ChatState>.broadcast();
  final sent = <String>[];
  Object? sendError;
  int interrupts = 0;
  final ends = <(String, String)>[];
  Object? endError;
  final runs = <(String, String?)>[];

  /// When set, `end` waits for it, so a test can act while an end is in flight.
  Completer<void>? endGate;
  OlderPage? older;
  String screenText = 'screen text';

  int opens = 0;

  /// Subagent threads by the tool call that started them, and which were opened.
  final threads = <String, ChatState>{};
  final openedThreads = <String>[];
  Object? threadError;

  @override
  Stream<ChatState> open(
    String machineId,
    String terminal, {
    String? subagent,
  }) {
    if (subagent != null) {
      openedThreads.add(subagent);
      if (threadError != null) return Stream.error(threadError!);
      return Stream.value(threads[subagent] ?? const ChatState());
    }
    opens++;
    return controller.stream;
  }

  /// When set, `send` waits for it, so a test can look while a send is in flight.
  Completer<void>? sendGate;
  SendResult sendResult = const SendResult(SendOutcome.seen, logOffset: 42);

  /// `(retry, since)` of every send.
  final sendRetries = <(bool, int?)>[];
  final sendSinceFiles = <String?>[];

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
  }) async {
    runs.add(('send', runId));
    sendRetries.add((retry, since));
    sendSinceFiles.add(sinceFile);
    await sendGate?.future;
    if (sendError != null) throw sendError!;
    sent.add(text);
    sentHashes.add(screenHash);
    return sendResult;
  }

  final sentHashes = <String?>[];
  final keyHashes = <String?>[];

  /// What pocketd says of the screen: its hash. Change it to move the screen on.
  String screenHash = 'h1';

  /// Holds screen reads until completed, to see what the view allows meanwhile.
  Completer<void>? readGate;

  /// Thrown by the next key or line, as pocketd does for a screen that moved on.
  Object? pressError;

  /// Holds keys until completed, to let the screen move on meanwhile.
  Completer<void>? pressGate;

  /// Every screen stream is fed by this: push [ScreenUpdate]s to move a view on. A new
  /// stream first gets the start, [screenText] as bytes and [screenHash], unless [autoScreen]
  /// is off.
  final screenCtrl = StreamController<ScreenUpdate>.broadcast();
  bool autoScreen = true;
  int screenSubs = 0;
  int screenCancels = 0;
  int _screenSeq = 0;

  /// Draws [text] as the next frame and hashes it with [hash] (or [screenHash]).
  void showScreen(String text, {String? hash}) {
    screenCtrl
      ..add(ScreenBytes(++_screenSeq, _bytes(text)))
      ..add(ScreenHash(_screenSeq, hash ?? screenHash));
  }

  Uint8List _bytes(String text) =>
      Uint8List.fromList(utf8.encode(text.replaceAll('\n', '\r\n')));

  @override
  Stream<ScreenUpdate> screen(String machineId, String terminal) {
    late final StreamController<ScreenUpdate> out;
    StreamSubscription<ScreenUpdate>? fwd;
    out = StreamController<ScreenUpdate>(
      onListen: () {
        screenSubs++;
        _screenSeq = 0;
        if (autoScreen) {
          out
            ..add(const ScreenStart(80, 24))
            ..add(ScreenBytes(++_screenSeq, _bytes(screenText)))
            ..add(ScreenHash(_screenSeq, screenHash));
        }
        fwd = screenCtrl.stream.listen(out.add);
      },
      onCancel: () async {
        screenCancels++;
        await fwd?.cancel();
      },
    );
    return out.stream;
  }

  @override
  Future<Screen> readShown(String machineId, String terminal) async {
    screenReads++;
    await readGate?.future;
    return Screen(screenText, screenHash);
  }

  @override
  Future<void> interrupt(
    String machineId,
    String terminal, {
    String? runId,
  }) async {
    runs.add(('interrupt', runId));
    interrupts++;
  }

  @override
  Future<void> end(String machineId, String terminal, {String? runId}) async {
    runs.add(('end', runId));
    await endGate?.future;
    if (endError != null) throw endError!;
    ends.add((machineId, terminal));
  }

  @override
  Future<OlderPage> loadOlder(
    String machineId,
    String terminal,
    Cursor before, {
    String? subagent,
  }) async => older!;
  @override
  Future<String> readScreen(
    String machineId,
    String terminal, {
    int lines = 200,
  }) async {
    screenReads++;
    return screenText;
  }

  int screenReads = 0;

  final puts = <(String, int)>[];
  Object? putError;

  /// Holds uploads until completed, to see what the person sees meanwhile.
  Completer<void>? putGate;

  @override
  Future<String> put(
    String machineId,
    String terminal,
    String name,
    Uint8List bytes, {
    String? runId,
  }) async {
    runs.add(('put', runId));
    if (putGate != null) await putGate!.future;
    if (putError != null) throw putError!;
    puts.add((name, bytes.length));
    return '/files/$terminal/$name';
  }

  List<ModelChoice> modelList = const [];
  Object? modelsError;
  Object? setModelError;
  Completer<void>? setModelGate;
  final modelsSet = <String>[];

  @override
  Future<List<ModelChoice>> models(String machineId, String terminal) async {
    if (modelsError != null) throw modelsError!;
    return modelList;
  }

  @override
  Future<String> setModel(
    String machineId,
    String terminal,
    String id, {
    String? runId,
  }) async {
    runs.add(('setModel', runId));
    await setModelGate?.future;
    if (setModelError != null) throw setModelError!;
    modelsSet.add(id);
    return modelList.firstWhere((m) => m.id == id).label;
  }

  List<SlashCommand> commands = const [];
  int commandLoads = 0;
  final keys = <List<String>>[];

  @override
  Future<List<SlashCommand>> listCommands(
    String machineId,
    String terminal,
  ) async {
    commandLoads++;
    return commands;
  }

  @override
  Future<void> pressKeys(
    String machineId,
    String terminal,
    List<String> keys, {
    String? screenHash,
    String? runId,
  }) async {
    runs.add(('pressKeys', runId));
    await pressGate?.future;
    if (pressError != null) throw pressError!;
    this.keys.add(keys);
    keyHashes.add(screenHash);
  }

  final typed = <String>[];

  @override
  Future<void> typeText(
    String machineId,
    String terminal,
    String text, {
    String? runId,
  }) async => typed.add(text);

  /// Each summarize call as `cli/model`.
  final summaries = <String>[];
  String summaryText = '**Done**\n- a thing';
  Object? summaryError;

  @override
  Future<String> summarize(
    String machineId,
    String terminal, {
    required String cli,
    required String model,
  }) async {
    summaries.add('$cli/$model');
    if (summaryError != null) throw summaryError!;
    return summaryText;
  }
}
