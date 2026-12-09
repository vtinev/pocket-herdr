import 'package:material_ui/material_ui.dart';

import '../../../data/wire/chat_event.dart';
import '../../theme/tokens.dart';
import 'tool_row.dart';

/// The chat as runs: consecutive tool calls become one run, everything else stays alone.
/// Outcome first: a burst of tools is one line, the calls one tap down.
List<List<ChatEvent>> foldTools(List<ChatEvent> events) {
  final out = <List<ChatEvent>>[];
  for (final e in events) {
    if (e is ChatTool && out.isNotEmpty && out.last.first is ChatTool) {
      out.last.add(e);
    } else {
      out.add([e]);
    }
  }
  return out;
}

String _plural(int n, String one, String many) => '$n ${n == 1 ? one : many}';

/// "Ran 3 commands, read 2 files".
String summarizeTools(List<ChatTool> tools) {
  final counts = <ToolKind, int>{};
  for (final t in tools) {
    counts[t.kind] = (counts[t.kind] ?? 0) + 1;
  }
  final parts = [
    for (final MapEntry(key: k, value: n) in counts.entries)
      switch (k) {
        ToolKind.bash => 'ran ${_plural(n, 'command', 'commands')}',
        ToolKind.read => 'read ${_plural(n, 'file', 'files')}',
        ToolKind.edit => 'edited ${_plural(n, 'file', 'files')}',
        ToolKind.search => 'searched ${_plural(n, 'time', 'times')}',
        ToolKind.web => 'fetched ${_plural(n, 'page', 'pages')}',
        ToolKind.task => 'ran ${_plural(n, 'task', 'tasks')}',
        ToolKind.other => 'used ${_plural(n, 'tool', 'tools')}',
      },
  ];
  final text = parts.join(', ');
  return text[0].toUpperCase() + text.substring(1);
}

class ToolGroup extends StatefulWidget {
  const ToolGroup({super.key, required this.tools});

  final List<ChatTool> tools;

  @override
  State<ToolGroup> createState() => _ToolGroupState();
}

class _ToolGroupState extends State<ToolGroup> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final tools = widget.tools;
    final failed = tools.where((t) => t.status == ToolStatus.error).length;
    final running = tools.any((t) => t.status == ToolStatus.running);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: const Key('tool-group'),
          borderRadius: BorderRadius.circular(Tk.radiusChip),
          onTap: () => setState(() => _open = !_open),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: Tk.minTouch),
            child: Row(
              children: [
                Flexible(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: summarizeTools(tools)),
                        if (failed > 0)
                          TextSpan(
                            text: ' · $failed failed',
                            style: const TextStyle(color: Tk.danger),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: running ? Tk.accent : Tk.muted,
                      fontSize: 14,
                    ),
                  ),
                ),
                const SizedBox(width: Tk.s4),
                Icon(
                  _open ? Icons.expand_less : Icons.chevron_right,
                  size: 18,
                  color: Tk.muted,
                ),
              ],
            ),
          ),
        ),
        if (_open)
          Container(
            padding: const EdgeInsets.only(left: Tk.s12),
            decoration: const BoxDecoration(
              border: Border(left: BorderSide(color: Tk.line, width: 2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final t in tools) ToolRow(key: ValueKey(t.id), tool: t),
              ],
            ),
          ),
      ],
    );
  }
}
