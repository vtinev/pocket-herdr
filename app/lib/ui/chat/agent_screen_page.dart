import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/repositories/chat_repository.dart';
import '../shell/toast.dart';
import 'widgets/terminal_pane.dart';

/// An agent's own terminal screen, with a keyboard: where a prompt the phone could not
/// read shows, and where a command's menu can be driven. It follows the live agent: going
/// offline dims the keys and stops the reads.
class AgentScreenPage extends StatefulWidget {
  const AgentScreenPage({
    super.key,
    required this.backend,
    required this.source,
    required this.item,
    required this.toasts,
    this.title,
  });

  final ChatBackend backend;
  final AgentsSource source;
  final MachineAgent item;
  final Toasts toasts;

  /// The app bar's title; the agent's own when null.
  final String? title;

  @override
  State<AgentScreenPage> createState() => _AgentScreenPageState();
}

class _AgentScreenPageState extends State<AgentScreenPage> {
  late MachineAgent _item = widget.item;
  StreamSubscription<List<MachineAgent>>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.source.agents.listen((all) {
      final now = all
          .where(
            (a) =>
                a.machineId == _item.machineId &&
                a.agent.terminal == _item.agent.terminal,
          )
          .firstOrNull;
      if (now != null && mounted) setState(() => _item = now);
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = _item.machineId, t = _item.agent.terminal;
    final backend = widget.backend;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title ?? _item.agent.title)),
      body: TerminalPane(
        updates: () => backend.screen(id, t),
        send: (text, hash) => backend.send(
          id,
          t,
          text,
          screenHash: hash,
          runId: _item.agent.runId,
        ),
        press: (key, hash) => backend.pressKeys(
          id,
          t,
          [key],
          screenHash: hash,
          runId: _item.agent.runId,
        ),
        stop: () => backend.interrupt(id, t, runId: _item.agent.runId),
        toasts: widget.toasts,
        stale: _item.stale,
        offlineReason: _item.offlineReason,
        sendOff: _item.agent.whyNot('send'),
        keysOff: _item.agent.whyNot('keys'),
        // The card is on the board and in the chat: back to it.
        onPromptShowing: () => Navigator.of(context).maybePop(),
      ),
    );
  }
}
