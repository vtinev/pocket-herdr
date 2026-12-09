import 'package:material_ui/material_ui.dart';

import '../../../data/wire/chat_event.dart';
import '../../theme/tokens.dart';

class SubagentRow extends StatelessWidget {
  const SubagentRow({super.key, required this.subagent});

  final ChatSubagent subagent;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: Tk.minTouch),
      child: Row(
        children: [
          const Icon(Icons.account_tree_outlined, size: 18, color: Tk.accent),
          const SizedBox(width: Tk.s8),
          Expanded(
            child: Text(
              'Subagent: ${subagent.title}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Tk.accent),
            ),
          ),
          if (subagent.model != null)
            Text(
              subagent.model!,
              style: const TextStyle(color: Tk.muted, fontSize: 12),
            ),
        ],
      ),
    );
  }
}
