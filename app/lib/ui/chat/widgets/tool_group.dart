import 'package:material_ui/material_ui.dart';

import '../../../data/wire/chat_event.dart';
import '../../theme/tokens.dart';
import 'message_view.dart';
import 'tool_row.dart';

bool _isWork(ChatEvent e) => e is ChatTool || e is ChatThinking;

/// The chat as runs: the work between two things said (tool calls and thoughts) is one
/// run, everything else stays alone. Outcome first: a stretch of work is one line, its
/// steps one tap down. Folding only tools let each thought split one stretch into a
/// column of rows. An empty thought (the log kept none of it) is not shown at all.
List<List<ChatEvent>> foldWork(List<ChatEvent> events) {
  final out = <List<ChatEvent>>[];
  for (final e in events) {
    if (e is ChatThinking && e.text.trim().isEmpty) continue;
    if (_isWork(e) && out.isNotEmpty && _isWork(out.last.first)) {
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
  if (parts.isEmpty) return 'Thought';
  final text = parts.join(', ');
  return text[0].toUpperCase() + text.substring(1);
}

/// What a running tool is doing, in the present: "Running cargo test".
String doingNow(ChatTool t) {
  final verb = switch (t.kind) {
    ToolKind.bash || ToolKind.task => 'Running',
    ToolKind.read => 'Reading',
    ToolKind.edit => 'Editing',
    ToolKind.search => 'Searching',
    ToolKind.web => 'Fetching',
    ToolKind.other => 'Using',
  };
  return '$verb ${t.title}';
}

/// A stretch of work on one line: what it did (or, while it runs, what it is doing now),
/// failures in red, one chevron. Open, its steps in order: tools and thoughts.
class ToolGroup extends StatefulWidget {
  const ToolGroup({super.key, required this.steps});

  final List<ChatEvent> steps;

  @override
  State<ToolGroup> createState() => _ToolGroupState();
}

class _ToolGroupState extends State<ToolGroup> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final tools = widget.steps.whereType<ChatTool>().toList();
    final failed = tools.where((t) => t.status == ToolStatus.error).length;
    final current = tools
        .where((t) => t.status == ToolStatus.running)
        .lastOrNull;
    final running = current != null;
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
                        TextSpan(
                          text: current != null
                              ? doingNow(current)
                              : summarizeTools(tools),
                        ),
                        if (failed > 0)
                          TextSpan(
                            text: ' · $failed failed',
                            style: TextStyle(color: Tk.danger),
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
                AnimatedRotation(
                  turns: _open ? 0.25 : 0,
                  duration: const Duration(milliseconds: 150),
                  curve: Curves.easeOutCubic,
                  child: Icon(Icons.chevron_right, size: 18, color: Tk.muted),
                ),
              ],
            ),
          ),
        ),
        if (_open)
          Container(
            padding: const EdgeInsets.only(left: Tk.s12),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: Tk.line, width: 2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final e in widget.steps)
                  switch (e) {
                    ChatTool() => ToolRow(key: ValueKey(e.id), tool: e),
                    ChatThinking() => ThinkingView(
                      key: ValueKey('k/${e.id}'),
                      thinking: e,
                    ),
                    _ => const SizedBox.shrink(),
                  },
              ],
            ),
          ),
      ],
    );
  }
}
