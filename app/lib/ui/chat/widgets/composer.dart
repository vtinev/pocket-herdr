import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';

/// The message box. Send is dimmed while empty; Stop replaces it while the agent works.
class Composer extends StatefulWidget {
  const Composer({
    super.key,
    required this.draft,
    required this.onChanged,
    required this.onSend,
    required this.onStop,
    required this.canStop,
    required this.sending,
    required this.listenable,
    this.onAttach,
    this.attaching = false,
  });

  /// Where the text lives: the view model, so a failed send keeps it.
  final String Function() draft;
  final ValueChanged<String> onChanged;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final bool canStop;
  final bool sending;
  final Listenable listenable;

  /// Opens the attach sheet; no button without it.
  final VoidCallback? onAttach;
  final bool attaching;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller.text = widget.draft();
    widget.listenable.addListener(_sync);
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_sync);
    _controller.dispose();
    super.dispose();
  }

  void _sync() {
    // The view model clears the draft after a good send, and keeps it after a bad one.
    final draft = widget.draft();
    if (_controller.text != draft) {
      // Cursor at the end: a picked command is followed by its arguments.
      _controller.value = TextEditingValue(
        text: draft,
        selection: TextSelection.collapsed(offset: draft.length),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final empty = _controller.text.trim().isEmpty;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Tk.s12, Tk.s4, Tk.s12, Tk.s12),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Tk.raised,
            borderRadius: BorderRadius.circular(Tk.radiusSheet),
            border: Border.all(color: Tk.line),
          ),
          child: Padding(
            padding: const EdgeInsets.all(Tk.s4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (widget.onAttach != null)
                  IconButton(
                    key: const Key('attach'),
                    tooltip: 'Attach a photo',
                    onPressed: widget.attaching ? null : widget.onAttach,
                    icon: widget.attaching
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.add_rounded, color: Tk.textSoft),
                  ),
                Expanded(
                  child: TextField(
                    key: const Key('composer'),
                    controller: _controller,
                    minLines: 1,
                    maxLines: 6,
                    textCapitalization: TextCapitalization.sentences,
                    onChanged: (v) {
                      widget.onChanged(v);
                      setState(() {});
                    },
                    style: const TextStyle(fontSize: 15),
                    decoration: const InputDecoration(
                      hintText: 'Message the agent',
                      hintStyle: TextStyle(color: Tk.muted),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: Tk.s8,
                        vertical: Tk.s12,
                      ),
                    ),
                  ),
                ),
                if (widget.canStop)
                  IconButton(
                    key: const Key('stop'),
                    tooltip: 'Stop',
                    onPressed: widget.onStop,
                    icon: const Icon(
                      Icons.stop_circle_outlined,
                      color: Tk.danger,
                    ),
                  ),
                IconButton.filled(
                  key: const Key('send'),
                  tooltip: 'Send',
                  onPressed: empty || widget.sending ? null : widget.onSend,
                  style: IconButton.styleFrom(
                    backgroundColor: Tk.text,
                    foregroundColor: Tk.background,
                    disabledBackgroundColor: Tk.codeBg,
                    disabledForegroundColor: Tk.muted,
                    fixedSize: const Size.square(40),
                  ),
                  icon: const Icon(Icons.arrow_upward, size: 20),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
