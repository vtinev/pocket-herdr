import 'package:material_ui/material_ui.dart';

import '../../../data/wire/chat_event.dart';
import '../../theme/tokens.dart';
import 'diff_view.dart';

/// A tool call on one line: icon, verb, title, `+a −r` for edits. Tap for the diff or output.
class ToolRow extends StatefulWidget {
  const ToolRow({super.key, required this.tool});

  final ChatTool tool;

  @override
  State<ToolRow> createState() => _ToolRowState();
}

class _ToolRowState extends State<ToolRow> {
  bool _open = false;

  static IconData _icon(ToolKind k) => switch (k) {
    ToolKind.read => Icons.description_outlined,
    ToolKind.edit => Icons.edit_outlined,
    ToolKind.bash => Icons.terminal,
    ToolKind.search => Icons.search,
    ToolKind.web => Icons.public,
    ToolKind.task => Icons.account_tree_outlined,
    ToolKind.other => Icons.build_outlined,
  };

  static String _verb(ToolKind k) => switch (k) {
    ToolKind.read => 'Read',
    ToolKind.edit => 'Edited',
    ToolKind.bash => 'Ran',
    ToolKind.search => 'Searched',
    ToolKind.web => 'Fetched',
    ToolKind.task => 'Task',
    ToolKind.other => 'Used',
  };

  // A question the agent asked: its row says what was picked once answered.
  static String _verbOf(ChatTool t) => t.name == 'AskUserQuestion'
      ? (t.status == ToolStatus.running ? 'Asking' : 'Answered')
      : _verb(t.kind);

  @override
  Widget build(BuildContext context) {
    final t = widget.tool;
    final counts = t.diff == null ? null : diffCounts(t.diff!);
    final detail = t.diff ?? t.outputTail;
    final color = switch (t.status) {
      ToolStatus.error => Tk.danger,
      ToolStatus.running => Tk.accent,
      ToolStatus.ok => Tk.muted,
    };
    // A row inside a run is a detail: 40 dp, still easy to hit in a list.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: detail == null ? null : () => setState(() => _open = !_open),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Row(
              children: [
                if (Tk.terminal)
                  SizedBox(
                    width: 16,
                    child: Text(
                      '●',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: color, fontSize: 11),
                    ),
                  )
                else
                  Icon(_icon(t.kind), size: 16, color: color),
                const SizedBox(width: Tk.s8),
                Text(_verbOf(t), style: TextStyle(color: color, fontSize: 14)),
                const SizedBox(width: Tk.s8),
                Expanded(
                  child: Text(
                    t.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: Tk.fontMono,
                      fontSize: 12.5,
                      color: Tk.textSoft,
                    ),
                  ),
                ),
                if (counts != null) ...[
                  const SizedBox(width: Tk.s8),
                  Text(
                    '+${counts.added}',
                    style: TextStyle(color: Tk.ok, fontSize: 13),
                  ),
                  const SizedBox(width: Tk.s4),
                  Text(
                    '−${counts.removed}',
                    style: TextStyle(color: Tk.danger, fontSize: 13),
                  ),
                  // Counted from the first 4 KB only: the real numbers are larger.
                  if (t.truncated) ...[
                    const SizedBox(width: Tk.s4),
                    Text(
                      'partial',
                      style: TextStyle(color: Tk.muted, fontSize: 12),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
        if (_open && detail != null)
          Container(
            margin: const EdgeInsets.only(bottom: Tk.s8),
            padding: const EdgeInsets.all(Tk.s12),
            decoration: BoxDecoration(
              color: Tk.background,
              borderRadius: BorderRadius.circular(Tk.radiusChip),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (t.diff != null)
                  DiffView(diff: t.diff!)
                else
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SelectableText(
                      t.outputTail!,
                      style: const TextStyle(
                        fontFamily: Tk.fontMono,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                if (t.truncated)
                  Padding(
                    padding: EdgeInsets.only(top: Tk.s8),
                    child: Text(
                      // A diff shows its start, an output its end.
                      t.diff != null
                          ? 'Showing the first 4 KB'
                          : 'Showing the last 4 KB',
                      style: TextStyle(color: Tk.muted, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
