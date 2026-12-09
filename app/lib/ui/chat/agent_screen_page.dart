import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/repositories/chat_repository.dart';
import '../shell/toast.dart';
import 'widgets/terminal_pane.dart';

/// An agent's own terminal screen, with a keyboard: where a prompt the phone could not
/// read shows, and where a command's menu can be driven.
class AgentScreenPage extends StatelessWidget {
  const AgentScreenPage({
    super.key,
    required this.backend,
    required this.item,
    required this.toasts,
    this.title,
  });

  final ChatBackend backend;
  final MachineAgent item;
  final Toasts toasts;

  /// The app bar's title; the agent's own when null.
  final String? title;

  @override
  Widget build(BuildContext context) {
    final id = item.machineId, t = item.agent.terminal;
    return Scaffold(
      appBar: AppBar(title: Text(title ?? item.agent.title)),
      body: TerminalPane(
        read: () => backend.readShown(id, t),
        send: (text, hash) => backend.send(id, t, text, screenHash: hash),
        press: (key, hash) => backend.pressKeys(id, t, [key], screenHash: hash),
        stop: () => backend.interrupt(id, t),
        toasts: toasts,
        stale: item.stale,
        offlineReason: item.offlineReason,
      ),
    );
  }
}
