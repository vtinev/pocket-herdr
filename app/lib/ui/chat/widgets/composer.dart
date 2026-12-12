import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';
import '../chat_view_model.dart' show Attachment;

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
    required this.canSend,
    this.onAttach,
    this.hint = 'Message the agent',
    this.capitalize = true,
    this.enabled = true,
    this.attachments = const [],
    this.onRemoveAttachment,
    this.onPaste,
  });

  /// Where the text lives: the view model, so a failed send keeps it.
  final String Function() draft;
  final ValueChanged<String> onChanged;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final bool canStop;
  final bool sending;
  final Listenable listenable;

  /// What the empty box says.
  final String hint;

  /// Sentence case for prose; off for a command line.
  final bool capitalize;

  /// Off: the box and Send are dimmed (the screen it types to is not live).
  final bool enabled;

  /// Opens the attach sheet; no button without it.
  final VoidCallback? onAttach;

  /// Photos going with the next message, above the input.
  final List<Attachment> attachments;
  final ValueChanged<Attachment>? onRemoveAttachment;

  /// An image pasted or sent from the keyboard: its bytes and a file name.
  /// No image keyboard without it.
  final ValueChanged<(Uint8List, String)>? onPaste;

  /// Something to send and nothing still uploading.
  final bool canSend;

  @override
  State<Composer> createState() => _ComposerState();
}

const _imageTypes = [
  'image/png',
  'image/jpeg',
  'image/gif',
  'image/webp',
  'image/heic',
];

class _ComposerState extends State<Composer> with WidgetsBindingObserver {
  void _inserted(KeyboardInsertedContent c) {
    final bytes = c.data;
    if (bytes == null || bytes.isEmpty) return;
    // The clip's id keeps two pastes from landing on one file.
    final id = c.uri.split('/').last.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
    final ext = c.mimeType.split('/').last;
    widget.onPaste?.call((bytes, 'pasted${id.isEmpty ? '' : '-$id'}.$ext'));
  }

  final _controller = TextEditingController();

  /// `/compact`, `$review`, `ls | wc -l`, `make && ./run`: a line for a program.
  static final _commandLike = RegExp(r'^\s*[/$]|[;|]|&&');
  bool get _command => _commandLike.hasMatch(_controller.text);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller.text = widget.draft();
    widget.listenable.addListener(_sync);
    WidgetsBinding.instance.addObserver(this);
  }

  /// Coming back to the app leaves the keyboard closed. Flutter gives focus back to
  /// the field on resume, which asked for the keyboard while Android was still
  /// coming back and left an empty keyboard-sized space (seen on the owner's phone).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // After Flutter's own restore, which runs in this same notification.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _focus.hasFocus) _focus.unfocus();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focus.dispose();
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
    // The typed text counts at once; the view model hears it a frame later.
    final canSend =
        !widget.sending &&
        (widget.canSend ||
            (_controller.text.trim().isNotEmpty &&
                !widget.attachments.any((a) => a.uploading)));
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.attachments.isNotEmpty)
                  _Attachments(
                    attachments: widget.attachments,
                    onRemove: widget.onRemoveAttachment,
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (widget.onAttach != null)
                      IconButton(
                        key: const Key('attach'),
                        tooltip: 'Attach a photo or file',
                        onPressed: widget.onAttach,
                        icon: Icon(Icons.add_rounded, color: Tk.textSoft),
                      ),
                    Expanded(
                      child: TextField(
                        key: const Key('composer'),
                        enabled: widget.enabled,
                        controller: _controller,
                        focusNode: _focus,
                        minLines: 1,
                        maxLines: 6,
                        // A command types as written: no capital, no "fix".
                        textCapitalization: widget.capitalize && !_command
                            ? TextCapitalization.sentences
                            : TextCapitalization.none,
                        autocorrect: !_command,
                        enableSuggestions: !_command,
                        contentInsertionConfiguration: widget.onPaste == null
                            ? null
                            : ContentInsertionConfiguration(
                                allowedMimeTypes: _imageTypes,
                                onContentInserted: _inserted,
                              ),
                        onChanged: (v) {
                          widget.onChanged(v);
                          setState(() {});
                        },
                        style: const TextStyle(fontSize: 15),
                        decoration: InputDecoration(
                          hintText: widget.hint,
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
                        icon: Icon(
                          Icons.stop_circle_outlined,
                          color: Tk.danger,
                        ),
                      ),
                    IconButton.filled(
                      key: const Key('send'),
                      tooltip: 'Send',
                      onPressed: canSend && widget.enabled
                          ? widget.onSend
                          : null,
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The photos and files going with the next message: a thumbnail each (a file's
/// icon and extension), with an ✕ to take it out.
class _Attachments extends StatelessWidget {
  const _Attachments({required this.attachments, required this.onRemove});

  final List<Attachment> attachments;
  final ValueChanged<Attachment>? onRemove;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 76,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(Tk.s8, Tk.s8, Tk.s8, 0),
        itemCount: attachments.length,
        separatorBuilder: (_, _) => const SizedBox(width: Tk.s8),
        itemBuilder: (context, i) {
          final a = attachments[i];
          return SizedBox(
            key: const Key('attachment'),
            width: 68,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: 0,
                  bottom: 0,
                  width: 60,
                  height: 60,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(Tk.radiusChip),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (!_image.hasMatch(a.name))
                          _FileTile(name: a.name)
                        else
                          Image.memory(
                            a.bytes,
                            fit: BoxFit.cover,
                            cacheWidth: 180,
                            gaplessPlayback: true,
                            semanticLabel: a.name,
                            errorBuilder: (_, _, _) => ColoredBox(
                              color: Tk.codeBg,
                              child: Icon(
                                Icons.image_outlined,
                                color: Tk.muted,
                              ),
                            ),
                          ),
                        if (a.uploading)
                          ColoredBox(
                            color: Tk.background.withValues(alpha: 0.55),
                            child: const Center(
                              child: SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                // The ✕ sits on the corner; its hit area is larger than it looks.
                Positioned(
                  right: -6,
                  top: -6,
                  child: IconButton(
                    tooltip: 'Remove',
                    onPressed: onRemove == null ? null : () => onRemove!(a),
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    icon: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Tk.text,
                        shape: BoxShape.circle,
                        border: Border.all(color: Tk.raised, width: 2),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(
                          Icons.close_rounded,
                          size: 14,
                          color: Tk.background,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

final _image = RegExp(
  r'\.(png|jpe?g|gif|webp|heic|bmp)$',
  caseSensitive: false,
);

/// A file that is not a photo: its icon and extension, the name for screen readers.
class _FileTile extends StatelessWidget {
  const _FileTile({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final dot = name.lastIndexOf('.');
    final ext = dot > 0 && name.length - dot <= 6
        ? name.substring(dot + 1).toUpperCase()
        : '';
    return Semantics(
      label: name,
      child: ColoredBox(
        color: Tk.codeBg,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.insert_drive_file_outlined, color: Tk.muted),
            if (ext.isNotEmpty)
              Text(ext, style: TextStyle(color: Tk.muted, fontSize: 11)),
          ],
        ),
      ),
    );
  }
}
