import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/wire/agent.dart';
import '../../data/wire/ask.dart';
import '../theme/tokens.dart';
import 'ask_card.dart';

/// "5m", "3h", "2d". Under a minute is "now": a seconds counter would move at rest.
String formatAge(Duration d) {
  if (d.inMinutes < 1) return 'now';
  if (d.inHours < 1) return '${d.inMinutes}m';
  if (d.inDays < 1) return '${d.inHours}h';
  return '${d.inDays}d';
}

String _projectName(Agent a) {
  final name = (a.projectRoot ?? a.cwd)
      .replaceAll(RegExp(r'/+$'), '')
      .split('/')
      .last;
  return name.isEmpty ? '/' : name;
}

/// One agent: kind, title, where it runs, how long it has been in this state, what it is doing.
class AgentCard extends StatelessWidget {
  const AgentCard({
    super.key,
    required this.item,
    required this.now,
    required this.onOpen,
    required this.ask,
    required this.answering,
    required this.onAnswer,
  });

  final MachineAgent item;
  final DateTime now;
  final VoidCallback onOpen;

  /// The ask to show, or null when there is none (or it was already answered).
  final Ask? ask;
  final bool answering;
  final ValueChanged<String> onAnswer;

  static Color _phaseColor(Phase p) => switch (p) {
    Phase.needsYou => Tk.attention,
    Phase.working => Tk.accent,
    Phase.error => Tk.danger,
    Phase.done => Tk.ok,
    _ => Tk.muted,
  };

  @override
  Widget build(BuildContext context) {
    final a = item.agent;
    final since = DateTime.fromMillisecondsSinceEpoch(a.phaseSinceMs);
    final age = formatAge(
      now.difference(since).isNegative ? Duration.zero : now.difference(since),
    );
    final needs = a.phase == Phase.needsYou;
    final card = Material(
      color: Tk.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Tk.radiusCard),
        side: needs ? const BorderSide(color: Tk.attention) : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(Tk.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _Badge(a.kind.wire, _phaseColor(a.phase)),
                  const SizedBox(width: Tk.s8),
                  Expanded(
                    child: Text(
                      a.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 16,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Tk.s4),
              Text(
                '${_projectName(a)} · ${item.machineName} · $age',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Tk.muted, fontSize: 13),
              ),
              if (item.stale && item.offlineReason != null) ...[
                const SizedBox(height: Tk.s4),
                Text(
                  item.offlineReason!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Tk.attention, fontSize: 13),
                ),
              ] else if (a.activity != null) ...[
                const SizedBox(height: Tk.s4),
                Text(
                  a.activity!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14),
                ),
              ],
              if (ask != null) ...[
                const SizedBox(height: Tk.s12),
                AskCard(
                  key: ValueKey('ask/${ask!.id}'),
                  ask: ask!,
                  enabled: !item.stale && !answering,
                  onChoose: onAnswer,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return Opacity(opacity: item.stale ? 0.6 : 1, child: card);
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.label, this.color);
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(Tk.radiusChip),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: Tk.s8, vertical: Tk.s4),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}
