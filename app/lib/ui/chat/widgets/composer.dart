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
  });

  /// Where the text lives: the view model, so a failed send keeps it.
  final String Function() draft;
  final ValueChanged<String> onChanged;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final bool canStop;
  final bool sending;
  final Listenable listenable;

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
    if (_controller.text != widget.draft()) {
      _controller.text = widget.draft();
    }
  }

  @override
  Widget build(BuildContext context) {
    final empty = _controller.text.trim().isEmpty;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Tk.s12, Tk.s8, Tk.s12, Tk.s8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Tk.surface,
            borderRadius: BorderRadius.circular(Tk.radiusCard),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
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
                  decoration: const InputDecoration(
                    hintText: 'Message the agent',
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: Tk.s16,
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
              IconButton(
                key: const Key('send'),
                tooltip: 'Send',
                onPressed: empty || widget.sending ? null : widget.onSend,
                icon: const Icon(Icons.arrow_upward),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
