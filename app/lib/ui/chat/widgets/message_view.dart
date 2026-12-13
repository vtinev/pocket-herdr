import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../data/wire/chat_event.dart';
import '../../theme/tokens.dart';
import 'attachments_view.dart';
import 'markdown_style.dart';

/// A message: the person's as a bubble, the agent's as markdown.
class MessageView extends StatelessWidget {
  const MessageView({super.key, required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    if (message.role == Role.user && Tk.terminal) {
      // Terminal: the prompt line, as the agent's own terminal shows it.
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('›', style: chatTextStyle.copyWith(color: Tk.accent)),
          const SizedBox(width: Tk.s8),
          Expanded(
            child: SelectableText(
              message.text,
              style: chatTextStyle.copyWith(color: Tk.textSoft),
            ),
          ),
        ],
      );
    }
    if (message.role == Role.user) {
      return UserBubble(text: message.text);
    }
    return ChatMarkdown(message.text);
  }
}

/// The person's message: the files they attached, then their words in a bubble.
class UserBubble extends StatelessWidget {
  const UserBubble({super.key, required this.text, this.local = const {}});

  final String text;

  /// Attached bytes the phone still holds, by path (a message not sent yet).
  final Map<String, Uint8List> local;

  @override
  Widget build(BuildContext context) {
    final (:words, :paths) = splitAttachments(text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (paths.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: words.isEmpty ? 0 : Tk.s8),
            child: AttachmentStrip(paths: paths, local: local),
          ),
        if (words.isNotEmpty)
          ConstrainedBox(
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
                child: SelectableText(words, style: chatTextStyle),
              ),
            ),
          ),
      ],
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

  static String _firstLine(String text) =>
      text.trim().split('\n').first.replaceAll(RegExp(r'^[#*_\s]+|[*_]+$'), '');

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          // The same row as a tool call: leading mark, verb, 40 dp.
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
                      style: TextStyle(color: Tk.muted, fontSize: 11),
                    ),
                  )
                else
                  Icon(Icons.lightbulb_outline, size: 16, color: Tk.muted),
                const SizedBox(width: Tk.s8),
                Text(
                  'Thought',
                  style: TextStyle(color: Tk.muted, fontSize: 14),
                ),
                // Its first line says what it was about; nine bare "Thought" rows
                // said nothing. Open, the whole text replaces it.
                if (!_open) ...[
                  const SizedBox(width: Tk.s8),
                  Expanded(
                    child: Text(
                      _firstLine(widget.thinking.text),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Tk.textSoft, fontSize: 14),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.only(left: Tk.s24),
            child: SelectableText(
              widget.thinking.text,
              style: TextStyle(color: Tk.muted),
            ),
          ),
      ],
    );
  }
}
