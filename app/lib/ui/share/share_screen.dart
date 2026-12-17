import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/services/incoming_share.dart';
import '../../data/services/link.dart';
import '../../data/wire/agent.dart';
import '../../data/wire/fs.dart' show formatSize;
import '../theme/tokens.dart';

/// [ShareScreen] kept current: a share that opens the app arrives before its
/// machines connect, so agents and New agent appear as the links come up.
class LiveShareScreen extends StatelessWidget {
  const LiveShareScreen({
    super.key,
    required this.receipt,
    required this.agents,
    required this.links,
    required this.linksNow,
    required this.onAgent,
    required this.onNewAgent,
    required this.onDiscard,
  });

  final ShareReceipt receipt;

  /// The current list first, then every change.
  final Stream<List<MachineAgent>> agents;
  final Stream<Map<String, LinkState>> links;
  final Map<String, LinkState> linksNow;
  final void Function(MachineAgent) onAgent;
  final VoidCallback onNewAgent;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) => StreamBuilder<Map<String, LinkState>>(
    stream: links,
    initialData: linksNow,
    builder: (context, l) => StreamBuilder<List<MachineAgent>>(
      stream: agents,
      initialData: const [],
      builder: (context, a) => ShareScreen(
        receipt: receipt,
        agents: a.data ?? const [],
        canStartAgent: l.data?.containsValue(LinkState.ready) ?? false,
        onAgent: onAgent,
        onNewAgent: onNewAgent,
        onDiscard: onDiscard,
      ),
    ),
  );
}

/// Where a share goes: a running agent's chat, or a new agent. Nothing is sent from here.
class ShareScreen extends StatelessWidget {
  const ShareScreen({
    super.key,
    required this.receipt,
    required this.agents,
    required this.canStartAgent,
    required this.onAgent,
    required this.onNewAgent,
    required this.onDiscard,
  });

  final ShareReceipt receipt;
  final List<MachineAgent> agents;
  final bool canStartAgent;
  final void Function(MachineAgent) onAgent;
  final VoidCallback onNewAgent;
  final VoidCallback onDiscard;

  /// Why [a] can't take the share; null when it can.
  static String? whyNot(MachineAgent a) {
    if (a.stale) return 'Offline';
    if (!a.agent.hasChat) return 'No chat — open its terminal at the desk';
    if (!a.agent.can('send')) return "Can't take a message now";
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final r = receipt;
    final muted = TextStyle(color: Tk.muted);
    final byMachine = <String, List<MachineAgent>>{};
    for (final a in agents) {
      if (a.agent.kind == AgentKind.shell) continue;
      byMachine.putIfAbsent(a.machineName, () => []).add(a);
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Share to…'),
        actions: [
          TextButton(
            key: const Key('share-discard'),
            onPressed: onDiscard,
            child: const Text('Discard'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: Tk.s8),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Tk.s16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Plain text: never linkified or fetched.
                if (r.text.trim().isNotEmpty)
                  Text(r.text, maxLines: 4, overflow: TextOverflow.ellipsis),
                for (final i in r.items)
                  Padding(
                    padding: const EdgeInsets.only(top: Tk.s8),
                    child: Text('${i.name} · ${formatSize(i.size)}'),
                  ),
                for (final x in r.rejected)
                  Padding(
                    padding: const EdgeInsets.only(top: Tk.s8),
                    child: Text('${x.name} — ${x.reason}', style: muted),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Tk.s8),
          ListTile(
            key: const Key('share-new-agent'),
            leading: const Icon(Icons.add),
            title: const Text('New agent with this'),
            subtitle: canStartAgent
                ? null
                : const Text('No machine is reachable right now.'),
            enabled: canStartAgent,
            onTap: onNewAgent,
          ),
          for (final MapEntry(key: machine, value: list)
              in byMachine.entries) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s16, Tk.s16, Tk.s8),
              child: Text(
                machine,
                style: TextStyle(
                  color: Tk.muted,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (final a in list) _row(a),
          ],
        ],
      ),
    );
  }

  Widget _row(MachineAgent a) {
    final why = whyNot(a);
    final where = a.agent.projectRoot ?? a.agent.cwd;
    return ListTile(
      key: Key('share-agent-${a.machineId}/${a.agent.terminal}'),
      title: Text(a.agent.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        why ?? where,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      enabled: why == null,
      onTap: () => onAgent(a),
    );
  }
}
