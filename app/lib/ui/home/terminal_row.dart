import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/wire/agent.dart';
import '../theme/tokens.dart';

/// One plain terminal on the board: its name, where it is, and whether it still runs.
/// No dot, no card: it is never what needs the person.
class TerminalRow extends StatelessWidget {
  const TerminalRow({super.key, required this.item, required this.onOpen});

  final MachineAgent item;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final a = item.agent;
    final ended = a.phase == Phase.done;
    return Opacity(
      opacity: item.stale || ended ? 0.6 : 1,
      child: ListTile(
        onTap: onOpen,
        minTileHeight: Tk.minTouch,
        leading: Icon(Icons.terminal, color: Tk.muted),
        title: Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          [
            a.cwd,
            ?a.paneLabel,
            item.machineName,
            // A session's reason when it has one (Ovchar's lost ones say why).
            if (ended) a.activity ?? 'ended',
          ].join(' · '),
          // Two lines once ended: the reason must fit beside the folder.
          maxLines: ended ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: Tk.muted, fontSize: 12),
        ),
      ),
    );
  }
}
