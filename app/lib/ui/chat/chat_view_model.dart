import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;

import '../../data/services/drafts.dart';
import '../../data/services/incoming_share.dart';
import '../../data/wire/fs.dart' show FsErrorKind, FsException, formatSize;

import '../../data/models/chat_state.dart';
import '../../data/models/model_choice.dart';
import '../../data/models/slash_command.dart';
import '../../data/repositories/agents_repository.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/repositories/files_repository.dart';
import '../../data/services/link.dart' show LinkError;
import '../../data/services/pocketd_client.dart';
import '../../data/wire/agent.dart';
import '../../data/wire/ask.dart';
import '../../data/wire/chat_event.dart';
import '../home/answerer.dart';
import '../shell/toast.dart';
import 'model_label.dart';
import 'older_pages.dart';

/// One agent's chat: its events, the draft being typed, and what the person can do.
/// A photo or file on its way to, or already beside, the agent.
class Attachment {
  Attachment({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;

  /// Where it is on the machine; null while uploading.
  String? path;

  bool get uploading => path == null;
}

/// Where a message the person sent stands, until the agent's own copy shows.
enum OutgoingState { sending, queued, refused, unsure }

/// A message on its way: shown at once, gone when the agent's log echoes it.
class Outgoing {
  Outgoing({
    required this.id,
    required this.text,
    this.typed = '',
    this.photos = const [],
    this.runId,
  });

  final String id;

  /// What goes to the agent: the typed words, then the photos' paths.
  final String text;

  /// What the person typed, and the photos with it: what a refusal gives back.
  final String typed;
  final List<Attachment> photos;

  /// The run it was typed for: its first try and every retry go to that run only.
  final String? runId;
  OutgoingState state = OutgoingState.sending;

  /// Why it was refused, in pocketd's words.
  String? reason;

  /// Where the agent's log stood before it was typed, for "Send again", and which log.
  int? logOffset;
  String? logFile;
}

/// The words of a message, as the agent's log may echo it: spacing and photo paths
/// (which an agent can turn into `[Image #1]`) do not count.
String _words(String s) => s
    .split(RegExp(r'\s+'))
    .where(
      (w) =>
          w.isNotEmpty &&
          !RegExp(r'^\[Image$|^#\d+\]$').hasMatch(w) &&
          !RegExp(
            r'^[/~].*\.(png|jpe?g|gif|webp)$',
            caseSensitive: false,
          ).hasMatch(w),
    )
    .join(' ');

class ChatViewModel extends ChangeNotifier {
  ChatViewModel({
    required this.backend,
    this.files,
    required this.source,
    required MachineAgent initial,
    required this.toasts,
    Answerer? answerer,
    String? sendWhenReady,
    Drafts? drafts,
  }) : _item = initial,
       _run = initial.agent.runId,
       _sendWhenReady = sendWhenReady,
       _drafts = drafts {
    final kept = _takeDraft(drafts, initial, sendWhenReady);
    _draft = sendWhenReady ?? kept;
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
  final Drafts? _drafts;
  String _draft = '';

  /// The text in the box; kept in [Drafts] so it outlives the app, stamped with the
  /// run, conversation and title of the agent it is typed to.
  String get draft => _draft;
  set draft(String text) {
    // A first message waiting for the agent goes only as it was written: once the
    // text changes, it waits for a tap like any draft.
    if (_sendWhenReady != null && text != _sendWhenReady) _sendWhenReady = null;
    _draft = text;
    _drafts?.setCurrent(
      Drafts.keyOf(machineId, terminal),
      text,
      DraftStamp(runId: agent.runId, file: _seenFile, title: agent.title),
    );
  }

  /// The conversation (log file) the last live chat window showed.
  String? _seenFile;

  /// A draft of another run, parked until the first live chat window says whether it
  /// is still this conversation.
  Draft? _matching;

  /// The draft the composer starts with. A draft of another run is parked FIRST, so
  /// text typed meanwhile never overwrites it.
  String _takeDraft(
    Drafts? drafts,
    MachineAgent initial,
    String? sendWhenReady,
  ) {
    if (drafts == null) return '';
    final key = Drafts.keyOf(initial.machineId, initial.agent.terminal);
    final current = drafts.entry(key).current;
    if (current == null) return '';
    if (sendWhenReady != null) {
      drafts.park(key);
      return '';
    }
    final run = current.stamp.runId;
    if (run == null || run == initial.agent.runId) return current.text;
    drafts.park(key);
    _matching = current;
    return '';
  }

  /// The first live chat window (or none to be had) decides a parked draft: the same
  /// conversation fills a still empty composer; anything else leaves it to the
  /// Restore row.
  void _settleMatching(String? file) {
    final waiting = _matching;
    if (waiting == null) return;
    _matching = null;
    final was = waiting.stamp.file;
    // An empty file is pocketd's "no log found": it matches nothing.
    if (was != null && was.isNotEmpty && was == file && _draft.trim().isEmpty) {
      final back = restoreOffer;
      if (back != null) {
        _drafts?.removeWaiting(Drafts.keyOf(machineId, terminal), back);
        draft = back.text;
      }
    }
    notifyListeners();
  }

  /// The newest draft waiting to be restored here, for the Restore row; null when none
  /// waits or a parked draft is still being matched.
  Draft? get restoreOffer {
    if (_matching != null) return null;
    return _offers.lastOrNull;
  }

  /// How many more drafts wait behind [restoreOffer].
  int get moreWaiting {
    final n = _offers.length;
    return n < 2 ? 0 : n - 1;
  }

  /// The drafts waiting here, oldest first, but for the text of messages this chat
  /// still shows in its outbox: those are offered there.
  List<Draft> get _offers => [
    for (final d
        in _drafts?.entry(Drafts.keyOf(machineId, terminal)).waiting ??
            const <Draft>[])
      if (!_kept.values.any((k) => identical(k, d))) d,
  ];

  /// Puts the newest waiting draft in the composer, below any text already there,
  /// stamped for this agent.
  void restoreDraft() {
    final back = restoreOffer;
    if (back == null) return;
    _drafts?.removeWaiting(Drafts.keyOf(machineId, terminal), back);
    draft = _draft.trim().isEmpty ? back.text : '$_draft\n${back.text}';
    notifyListeners();
  }

  /// Drops the newest waiting draft for good (behind a hold on screen).
  void discardDraft() {
    final back = restoreOffer;
    if (back == null) return;
    _drafts?.removeWaiting(Drafts.keyOf(machineId, terminal), back);
    notifyListeners();
  }

  /// The text of each unsure or refused message, by its id, kept as a waiting draft
  /// so it outlives the app; gone once the message arrives or is taken back.
  final _kept = <String, Draft>{};

  void _keep(Outgoing out) {
    final drafts = _drafts;
    if (drafts == null || _kept.containsKey(out.id)) return;
    if (out.typed.trim().isEmpty) return;
    final kept = Draft(
      text: out.typed,
      stamp: DraftStamp(runId: out.runId, file: _seenFile, title: agent.title),
    );
    drafts.addWaiting(Drafts.keyOf(machineId, terminal), kept);
    _kept[out.id] = kept;
    drafts.save();
  }

  void _unkeep(Outgoing out) {
    final kept = _kept.remove(out.id);
    if (kept != null) {
      _drafts?.removeWaiting(Drafts.keyOf(machineId, terminal), kept);
    }
  }

  bool sending = false;
  bool loadingOlder = false;

  /// Messages sent from here that the agent's log has not echoed yet, oldest first.
  final List<Outgoing> outbox = [];
  int _nextOutgoing = 0;

  /// User messages already matched to the outbox, by event key: each echo counts once.
  final Set<String> _echoed = {};

  StreamSubscription<ChatState>? _chat;
  StreamSubscription<List<MachineAgent>>? _agents;

  late final Answerer _answerer;

  /// A new agent's first message: sent once it is idle (past a trust prompt, say).
  String? _sendWhenReady;

  /// The run this chat is bound to: the agent's at open, then each agent that replaced it.
  String? _run;

  bool _ended = false;
  bool _replaced = false;

  static const endedText = 'This agent has ended';
  static const replacedText = 'A new agent started here';

  /// The agent at this address is gone, or only a shell is left: nothing can be sent.
  bool get ended => _ended;

  /// The line about the agent itself, above the composer; null when there is nothing to say.
  /// An agent whose backend can't take messages says why here.
  String? get agentNotice =>
      _ended ? endedText : (_replaced ? replacedText : agent.whyNot('send'));

  /// A live list without this terminal: another agent of this machine is live in it, or it
  /// has none of this machine's and the chat last saw its agent live.
  bool _freshWithout(List<MachineAgent> all) {
    final mine = all.where((a) => a.machineId == machineId);
    return mine.any((a) => !a.stale) || (mine.isEmpty && !_item.stale);
  }

  /// A live entry for this address: the same run, a first run, another agent, or a shell
  /// left behind.
  void _follow(Agent now) {
    final run = now.runId;
    if (run == null || _run == null || run == _run) {
      _run ??= run;
      _ended = false;
      return;
    }
    _run = run;
    if (now.kind == AgentKind.shell) {
      _agentEnded();
      return;
    }
    _ended = false;
    _replaced = true;
    _refuseWaiting(replacedText);
  }

  void _agentEnded() {
    _ended = true;
    _replaced = false;
    _refuseWaiting(endedText);
    _drafts?.save();
    notifyListeners();
  }

  /// Nothing waiting goes to an agent that is not the one it was meant for.
  void _refuseWaiting(String reason) {
    _sendWhenReady = null;
    for (final o in outbox) {
      if (o.state == OutgoingState.sending || o.state == OutgoingState.queued) {
        o.state = OutgoingState.refused;
        o.reason = reason;
        _keep(o);
      }
    }
  }

  // Older pages the person scrolled to. Kept here so a live update never takes them away.
  final _older = OlderPages();

  MachineAgent get item => _item;
  Agent get agent => _item.agent;
  String get machineId => _item.machineId;
  String get terminal => _item.agent.terminal;

  /// The prompt the agent waits on, until it is answered or found gone.
  Ask? get pinnedAsk => _answerer.askFor(_item);
  bool get answering => _answerer.isAnswering(_item);

  /// Why the last answer to [pinnedAsk] was refused, until the prompt changes.
  String? get refusal => _answerer.refusalFor(_item);

  /// Stop is offered while the agent works, the copy is live and its backend can stop it.
  bool get canStop =>
      agent.phase == Phase.working && !_item.stale && agent.can('interrupt');

  void start() {
    _paused = false;
    unawaited(_chat?.cancel());
    unawaited(_agents?.cancel());
    _open();
    _agents = source.agents.listen((all) {
      final now = all
          .where(
            (a) => a.machineId == machineId && a.agent.terminal == terminal,
          )
          .firstOrNull;
      if (now == null) {
        if (_freshWithout(all)) _agentEnded();
      } else {
        // First: a replaced or ended agent drops the waiting first message.
        if (!now.stale) _follow(now.agent);
        _item = now;
        notifyListeners();
        if (_sendWhenReady != null &&
            agent.phase == Phase.idle &&
            !_item.stale &&
            !sending) {
          unawaited(send());
        }
      }
      // Left while a first message waited: nothing more to watch once it went.
      if (_paused && _sendWhenReady == null) unawaited(_agents?.cancel());
    });
  }

  bool _paused = false;

  /// Whether this paused chat can be dropped and built again later without losing
  /// anything: no text that is not on disk yet, no photos, no first message waiting,
  /// no message on its way or unresolved, nothing in flight, no parked draft being
  /// matched.
  bool get canEvict =>
      (_draft.trim().isEmpty || (_drafts != null && !_drafts.dirty)) &&
      attachments.isEmpty &&
      _sendWhenReady == null &&
      outbox.isEmpty &&
      !sending &&
      !loadingOlder &&
      !_loadingCommands &&
      !answering &&
      _matching == null;

  /// The app went to the background: the chat stream goes, the page stays.
  void suspend() {
    _drafts?.save();
    unawaited(_chat?.cancel());
    _chat = null;
  }

  /// Back in front: the chat stream again, from the page kept.
  void unsuspend() {
    if (_chat == null && !_paused) _open();
  }

  /// The chat was left: its stream and events go; the draft, photos, outbox and a
  /// first message still waiting stay, and that message still goes once the agent is
  /// ready.
  void pause() {
    _drafts?.save();
    _paused = true;
    unawaited(_chat?.cancel());
    _chat = null;
    state = const ChatState(stale: true);
    _older.clear();
    _previews.clear();
    if (_sendWhenReady == null) unawaited(_agents?.cancel());
  }

  void _open() {
    if (!agent.hasChat) {
      _settleMatching(null);
      return;
    }
    _chat = backend
        .open(machineId, terminal)
        .listen(
          (s) {
            _settleOutbox(s);
            state = _older.over(s, wasFile: state.cursor?.file);
            error = null;
            if (!s.stale) {
              final file = s.cursor?.file;
              if (file != null && file.isNotEmpty) _seenFile = file;
              _settleMatching(s.cursor?.file);
            }
            notifyListeners();
          },
          onError: (Object e) {
            error = e;
            _settleMatching(null);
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

  bool _disposed = false;

  /// A send can answer after the chat was left: nobody is listening any more.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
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
    AgentChanged() => 'A new agent started here',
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

  /// Photos and files waiting to go with the next message, shown above the input.
  final List<Attachment> attachments = [];

  /// Something to send, and no photo still uploading.
  bool get canSend =>
      !_ended &&
      agent.can('send') &&
      !sending &&
      !attachments.any((a) => a.uploading) &&
      (draft.trim().isNotEmpty || attachments.isNotEmpty);

  /// A picked photo or file: one too big is refused before it is read.
  Future<void> attachFile(XFile f) async {
    final size = await f.length();
    if (size > maxAttachBytes) return _tooBig(size);
    await attach(await f.readAsBytes(), f.name);
  }

  void _tooBig(int size) =>
      toasts.show('Too big to attach: ${formatSize(size)} (8 MB at most)');

  /// Puts a photo or file beside the agent at once; its path goes with the next
  /// message. Never sends.
  Future<void> attach(Uint8List bytes, String name) async {
    if (bytes.length > maxAttachBytes) return _tooBig(bytes.length);
    // Its path goes into the message unquoted: a space would split it in two.
    name = name.replaceAll(RegExp(r'\s+'), '_');
    final a = Attachment(name: name, bytes: bytes);
    attachments.add(a);
    notifyListeners();
    try {
      a.path = await backend.put(
        machineId,
        terminal,
        name,
        bytes,
        runId: agent.runId,
      );
    } on Object catch (e) {
      attachments.remove(a);
      toasts.show('Not attached: ${reasonOf(e)}');
    } finally {
      notifyListeners();
    }
  }

  /// Puts a share into the composer: its text into the draft, its files beside the agent
  /// as attachments. Never sends. Returns false, and leaves everything as it was (the
  /// share stays pending), when this chat can't take it or the person declines to add it
  /// to a draft they already have. [confirmMerge] is asked only then.
  Future<bool> acceptShare(
    ShareReceipt r, {
    required Future<bool> Function() confirmMerge,
    required Future<void> Function(String id) acknowledge,
  }) async {
    if (_ended || !agent.can('send')) {
      toasts.show("This chat can't take it: ${agentNotice ?? endedText}");
      return false;
    }
    if (_draft.trim().isNotEmpty &&
        r.text.trim().isNotEmpty &&
        !await confirmMerge()) {
      return false;
    }
    // Only ever draft text: never parsed, run or fetched.
    if (r.text.trim().isNotEmpty) {
      draft = _draft.trim().isEmpty
          ? r.text
          : '${_draft.trimRight()}\n\n${r.text}';
    }
    final notAdded = [...r.rejected];
    final read = <(String, Uint8List)>[];
    for (final item in r.items) {
      try {
        final bytes = await File(item.path).readAsBytes();
        if (bytes.length > maxAttachBytes) {
          notAdded.add(Rejected(name: item.name, reason: 'Over 8 MB'));
        } else {
          read.add((item.name, bytes));
        }
      } on Object {
        notAdded.add(Rejected(name: item.name, reason: "Couldn't read it"));
      }
    }
    // The chat holds the bytes now: the staged copies can go.
    await acknowledge(r.id);
    for (final (name, bytes) in read) {
      await attach(bytes, name);
    }
    if (notAddedText(notAdded) case final t?) toasts.show(t);
    notifyListeners();
    return true;
  }

  final _previews = <String, Future<Uint8List>>{};

  /// A file's bytes from the agent's machine for a preview, fetched once per chat.
  /// A failure is not kept: the next look tries again.
  Future<Uint8List> fileBytes(String path) {
    final f = files;
    if (f == null) {
      return Future.error(const FsException(FsErrorKind.other, 'Offline'));
    }
    final cached = _previews[path];
    if (cached != null) return cached;
    final read = readAll(f, machineId, path);
    _previews[path] = read;
    read.then<void>((_) {}, onError: (Object _) => _previews.remove(path));
    return read;
  }

  void removeAttachment(Attachment a) {
    attachments.remove(a);
    notifyListeners();
  }

  static const unsureKeys =
      "Couldn't tell if the keys landed — look at the screen";

  /// Presses navigation keys for a command's panel.
  Future<void> press(List<String> keys) async {
    try {
      await backend.pressKeys(machineId, terminal, keys, runId: agent.runId);
    } on Unconfirmed catch (e) {
      // The keys may have landed: never "not pressed".
      toasts.show(e.message);
    } on LinkError {
      // Dropped mid-call: the keys may have landed.
      toasts.show(unsureKeys);
    } on Object catch (e) {
      toasts.show('Not pressed: ${reasonOf(e)}');
    }
  }

  /// Send the draft: it leaves the box at once and shows as a message on its way,
  /// until the agent's log echoes it. Refused, it comes back to an empty box (with the
  /// reason); unsure, it stays out with "Check screen" and "Send again", so nothing is
  /// ever sent twice. Returns the built-in it ran, if any: its panel is on the terminal
  /// screen.
  /// Whether this agent's model can be switched from the phone (its picker is known).
  bool get canSwitchModel => const {
    AgentKind.claude,
    AgentKind.codex,
    AgentKind.opencode,
    AgentKind.agy,
  }.contains(agent.kind);

  /// `/model` typed on its own opens the model sheet instead of reaching the agent,
  /// whose picker the phone could only show as a screen. True when it was taken.
  bool takeModelCommand() {
    final typed = draft.trim();
    if (!canSwitchModel || attachments.isNotEmpty) return false;
    if (typed != '/model' && typed != '/models') return false;
    _sendWhenReady = null;
    draft = '';
    notifyListeners();
    return true;
  }

  /// The models the agent's own picker offers.
  Future<List<ModelChoice>> models() {
    if (_item.stale) {
      return Future.error(StateError('${_item.machineName} is not reachable.'));
    }
    return backend.models(machineId, terminal);
  }

  /// A model just picked, and the log's model when it was: shown until the log names
  /// another (Claude names it only with its next reply).
  (String, String?)? _picked;

  /// The model the header shows.
  String? get shownModel {
    final picked = _picked;
    if (picked != null && picked.$2 == state.model) return picked.$1;
    final model = state.model;
    return model == null ? null : modelLabel(model);
  }

  /// Switches to [choice] for this session. Throws what went wrong, for the sheet to say.
  Future<void> setModel(ModelChoice choice) async {
    if (_item.stale) {
      throw StateError('${_item.machineName} is not reachable.');
    }
    final label = await backend.setModel(
      machineId,
      terminal,
      choice.id,
      runId: agent.runId,
    );
    _picked = (label, state.model);
    toasts.show('Now on $label');
    notifyListeners();
  }

  Future<SlashCommand?> send() async {
    // Sent by hand or on its own (or emptied): a later draft never goes without a tap.
    _sendWhenReady = null;
    _replaced = false;
    if (!canSend) return null;
    final typed = draft.trim();
    // The agent reads a photo by its path, after what the person wrote.
    final sent = [
      typed,
      for (final a in attachments) a.path!,
    ].where((p) => p.isNotEmpty).toList();
    final text = sent.join(' ');
    final out = Outgoing(
      id: 'o${_nextOutgoing++}',
      text: text,
      typed: typed,
      photos: List.of(attachments),
      runId: agent.runId,
    );
    // Before the answer comes (it may never, on a dropped link): the chat's own end of
    // the log is at or before where this message will land.
    out.logOffset = state.cursor?.offset;
    out.logFile = state.cursor?.file;
    // Messages already in the chat are not this one's echo, whatever their words.
    for (final e in state.events) {
      if (e is ChatMessage && e.role == Role.user) _echoed.add(e.key);
    }
    outbox.add(out);
    draft = '';
    attachments.clear();
    sending = true;
    notifyListeners();
    try {
      if (_item.stale) {
        throw StateError('${_item.machineName} is not reachable.');
      }
      final r = await backend.send(machineId, terminal, text, runId: out.runId);
      _arrived(out, r);
      return _panelFor(text);
    } on Object catch (e) {
      _failed(out, e);
      return null;
    } finally {
      sending = false;
      notifyListeners();
    }
  }

  /// "Send again" on an unsure message: pocketd types nothing if the log has it, and
  /// only Enter if it still sits in the agent's box.
  Future<void> resend(String id) async {
    final out = outbox.where((o) => o.id == id).firstOrNull;
    if (out == null || sending) return;
    out.state = OutgoingState.sending;
    out.reason = null;
    sending = true;
    notifyListeners();
    try {
      final r = await backend.send(
        machineId,
        terminal,
        out.text,
        runId: out.runId,
        retry: true,
        since: out.logOffset,
        sinceFile: out.logFile,
      );
      _arrived(out, r);
    } on Object catch (e) {
      // Refused meanwhile (its agent was replaced or ended): it stays refused.
      if (out.state != OutgoingState.refused) {
        // The first try may have landed: a retry is never given back to the box.
        out.state = OutgoingState.unsure;
        // Said under the message itself, with its actions: no toast on top.
        out.reason = e is Unconfirmed ? e.message : reasonOf(e);
        _keep(out);
      }
    } finally {
      sending = false;
      notifyListeners();
    }
  }

  /// Takes a refused or unsure message back into an empty box.
  void takeBack(String id) {
    final out = outbox.where((o) => o.id == id).firstOrNull;
    if (out == null || draft.trim().isNotEmpty || attachments.isNotEmpty) {
      return;
    }
    outbox.remove(out);
    _unkeep(out);
    _giveBack(out);
    notifyListeners();
  }

  void _giveBack(Outgoing out) {
    draft = out.typed;
    attachments.addAll(out.photos);
  }

  void _arrived(Outgoing out, SendResult r) {
    if (out.state == OutgoingState.refused) return;
    if (r.logOffset != null) {
      out.logOffset = r.logOffset;
      out.logFile = r.logFile;
    }
    // It got there: its text needs no keeping.
    _unkeep(out);
    switch (r.outcome) {
      // Its echo takes its place; until then it stays, now known to be there.
      case SendOutcome.seen:
        if (!outbox.contains(out)) return;
      case SendOutcome.queued:
        out.state = OutgoingState.queued;
      // No log will echo it: nothing to wait for.
      case SendOutcome.trusted:
        outbox.remove(out);
    }
  }

  void _failed(Outgoing out, Object e) {
    if (out.state == OutgoingState.refused) return;
    if (e is Unconfirmed || e is LinkError) {
      // It may have gone: never back into the box, where a tap would send it twice.
      out.state = OutgoingState.unsure;
      if (e is Unconfirmed && e.logOffset != null) {
        out.logOffset = e.logOffset;
        out.logFile = e.logFile;
      }
      // Said under the message itself, with its actions: no toast on top.
      out.reason = e is Unconfirmed
          ? e.message
          : "Couldn't tell if it was sent";
      _keep(out);
      return;
    }
    toasts.show('Not sent: ${reasonOf(e)}');
    if (draft.trim().isEmpty && attachments.isEmpty) {
      outbox.remove(out);
      _giveBack(out);
    } else {
      out.state = OutgoingState.refused;
      out.reason = reasonOf(e);
      _keep(out);
    }
  }

  /// The agent's log echoed a message: the oldest matching one on its way is done.
  void _settleOutbox(ChatState s) {
    if (outbox.isEmpty) return;
    for (final e in s.events) {
      if (e is! ChatMessage || e.role != Role.user || _echoed.contains(e.key)) {
        continue;
      }
      final words = _words(e.text);
      final out = outbox
          .where(
            (o) => o.state != OutgoingState.refused && _words(o.text) == words,
          )
          .firstOrNull;
      if (out != null) {
        _echoed.add(e.key);
        outbox.remove(out);
        _unkeep(out);
      }
    }
  }

  Future<void> stop() async {
    try {
      await backend.interrupt(machineId, terminal, runId: agent.runId);
    } on Object catch (e) {
      toasts.show("Couldn't stop it: ${reasonOf(e)}");
    }
  }

  /// Ends the agent's program. True when the agent is gone afterwards, including
  /// when it was already gone, so the screen can leave.
  Future<bool> end() async {
    try {
      await backend.end(machineId, terminal, runId: agent.runId);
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
    if (loadingOlder ||
        !state.hasOlder ||
        before == null ||
        !agent.can('history')) {
      return;
    }
    loadingOlder = true;
    notifyListeners();
    try {
      final page = await backend.loadOlder(machineId, terminal, before);
      state = _older.add(state, page);
    } on Object catch (e) {
      toasts.show("Couldn't load older messages: ${reasonOf(e)}");
    } finally {
      loadingOlder = false;
      notifyListeners();
    }
  }
}
