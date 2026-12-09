import 'package:markdown_widget/markdown_widget.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/wire/chat_event.dart';
import '../../theme/tokens.dart';
import 'markdown_style.dart';

/// A message: the person's as a bubble, the agent's as markdown.
class MessageView extends StatelessWidget {
  const MessageView({super.key, required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    if (message.role == Role.user) {
      return Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.85,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Tk.raised,
              borderRadius: BorderRadius.circular(Tk.radiusCard),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Tk.s16,
                vertical: Tk.s12,
              ),
              child: SelectableText(message.text),
            ),
          ),
        ),
      );
    }
    return MarkdownBlock(
      data: message.text,
      config: chatMarkdownConfig(onLink: openLink),
      selectable: false,
    );
  }
}

/// Thinking is out of the way: one quiet line, the text one tap down.
class ThinkingView extends StatefulWidget {
  const ThinkingView({super.key, required this.thinking});

  final ChatThinking thinking;

  @override
  State<ThinkingView> createState() => _ThinkingViewState();
}

class _ThinkingViewState extends State<ThinkingView> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: Tk.minTouch),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _open ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: Tk.muted,
                ),
                const SizedBox(width: Tk.s4),
                const Text('Thought', style: TextStyle(color: Tk.muted)),
              ],
            ),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.only(left: Tk.s24),
            child: SelectableText(
              widget.thinking.text,
              style: const TextStyle(color: Tk.muted),
            ),
          ),
      ],
    );
  }
}
