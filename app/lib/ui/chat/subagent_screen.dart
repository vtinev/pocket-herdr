import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/models/chat_state.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/wire/chat_event.dart';
import '../../data/services/link.dart' show RpcException;
import '../shell/toast.dart';
import '../theme/tokens.dart';
import 'chat_view_model.dart';
import 'widgets/chat_item.dart';
import 'widgets/saved_copy_banner.dart';
import 'widgets/tool_group.dart';
import 'older_pages.dart';

/// A subagent's own thread, read only: what it was asked and what it did. There is nobody
/// to type to and nothing to answer here, so no composer and no ask.
class SubagentScreen extends StatefulWidget {
  const SubagentScreen({
    super.key,
    required this.backend,
    required this.machineId,
    required this.terminal,
    required this.subagent,
    required this.parent,
  });

  final ChatBackend backend;
  final String machineId;
  final String terminal;
  final ChatSubagent subagent;

  /// The chat this thread belongs to: it knows whether the machine is reachable.
  final ChatViewModel parent;

  @override
  State<SubagentScreen> createState() => _SubagentScreenState();
}

class _SubagentScreenState extends State<SubagentScreen>
    with WidgetsBindingObserver {
  ChatState _state = const ChatState(stale: true);
  Object? _error;
  bool _loadingOlder = false;
  StreamSubscription<ChatState>? _sub;
  final _older = OlderPages();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  /// In the background the stream goes (pocketd stops polling the log); the page stays.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(_sub?.cancel());
      _sub = null;
    } else if (state == AppLifecycleState.resumed && _sub == null) {
      _open();
    }
  }

  void _open() {
    _sub = widget.backend
        .open(
          widget.machineId,
          widget.terminal,
          subagent: widget.subagent.parentToolId,
        )
        .listen(
          // A live update keeps the older pages scrolled to.
          (s) => setState(() {
            _state = _older.over(s, wasFile: _state.cursor?.file);
            _error = null;
          }),
          onError: (Object e) => setState(() => _error = e),
        );
  }

  Future<void> _loadOlder() async {
    final before = _state.start;
    if (_loadingOlder || !_state.hasOlder || before == null) return;
    setState(() => _loadingOlder = true);
    try {
      final page = await widget.backend.loadOlder(
        widget.machineId,
        widget.terminal,
        before,
        subagent: widget.subagent.parentToolId,
      );
      if (mounted) {
        setState(() => _state = _older.add(_state, page));
      }
    } on Object {
      // The next scroll tries again; what is shown stays.
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_sub?.cancel());
    super.dispose();
  }

  void _openThread(ChatSubagent sub) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SubagentScreen(
        backend: widget.backend,
        machineId: widget.machineId,
        terminal: widget.terminal,
        subagent: sub,
        parent: widget.parent,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final items = foldWork(_state.events).reversed.toList();
    return ToastScope(
      toasts: widget.parent.toasts,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.subagent.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        body: Column(
          children: [
            if (_error != null)
              _Banner(
                _error is RpcException &&
                        (_error! as RpcException).code == -32042
                    ? _reason(_error!)
                    : "Couldn't open this thread: ${_reason(_error!)}",
                color: Tk.danger,
                action: TextButton(
                  onPressed: () {
                    unawaited(_sub?.cancel());
                    setState(() => _error = null);
                    _open();
                  },
                  child: const Text('Try again'),
                ),
              )
            else if (_state.stale)
              ListenableBuilder(
                listenable: widget.parent,
                builder: (_, _) => SavedCopyBanner(
                  offlineReason: widget.parent.item.offlineReason,
                ),
              ),
            Expanded(
              child: NotificationListener<ScrollNotification>(
                onNotification: (n) {
                  if (n.metrics.extentAfter < 300) unawaited(_loadOlder());
                  return false;
                },
                child: ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(
                    Tk.s16,
                    Tk.s8,
                    Tk.s16,
                    Tk.s16,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, i) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: Tk.s4),
                    child: chatItem(items[i], onSubagent: _openThread),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Plain words for why a thread did not open; never an exception's own text.
String _reason(Object e) => switch (e) {
  RpcException(code: -32042) => 'This subagent has no log yet.',
  RpcException(:final message) => message,
  StateError(:final message) => message,
  _ => 'the connection failed',
};

class _Banner extends StatelessWidget {
  const _Banner(this.text, {required this.color, this.action});

  final String text;
  final Color color;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: Tk.raised,
    padding: const EdgeInsets.symmetric(horizontal: Tk.s16, vertical: Tk.s4),
    child: Row(
      children: [
        Expanded(
          child: Text(text, style: TextStyle(color: color, fontSize: 13)),
        ),
        ?action,
      ],
    ),
  );
}
