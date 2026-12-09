import 'package:material_ui/material_ui.dart';

import '../../../data/wire/chat_event.dart';
import '../../theme/tokens.dart';

class SubagentRow extends StatelessWidget {
  const SubagentRow({super.key, required this.subagent, this.onTap});

  final ChatSubagent subagent;

  /// Opens the subagent's own thread.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(Tk.radiusChip),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Tk.minTouch),
        child: Row(
          children: [
            Icon(Icons.account_tree_outlined, size: 18, color: Tk.accent),
            const SizedBox(width: Tk.s8),
            Expanded(
              child: Text(
                'Subagent: ${subagent.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Tk.accent),
              ),
            ),
            if (subagent.model != null)
              Text(
                subagent.model!,
                style: TextStyle(color: Tk.muted, fontSize: 12),
              ),
            if (onTap != null) ...[
              const SizedBox(width: Tk.s4),
              Icon(Icons.chevron_right, size: 18, color: Tk.muted),
            ],
          ],
        ),
      ),
    );
  }
}
