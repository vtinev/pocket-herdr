import 'package:material_ui/material_ui.dart';

import '../../data/repositories/files_repository.dart';
import '../../data/wire/fs.dart';
import '../chat/widgets/markdown_style.dart';
import '../theme/tokens.dart';
import 'files_screen.dart';
import 'save_sheet.dart';

/// One file: Markdown rendered, pictures zoomable, everything else as text with line
/// numbers. A folder path shows the folder instead. Notes and text files (.md, .txt)
/// open formatted and can be edited: Edit, Save, and back to the preview.
class FileViewer extends StatefulWidget {
  const FileViewer({
    super.key,
    required this.files,
    required this.machineId,
    required this.machineName,
    required this.path,
    this.saveTarget = const DeviceSaveTarget(),
  });

  final FilesBackend files;

  /// Where Save to phone puts the file; the device's save dialog outside tests.
  final SaveTarget saveTarget;
  final String machineId;
  final String machineName;
  final String path;

  @override
  State<FileViewer> createState() => _FileViewerState();
}

/// Notes and plain text: what the phone edits.
const _editable = ['.md', '.markdown', '.txt'];

class _FileViewerState extends State<FileViewer> {
  FsFile? _file;
  FsException? _error;

  /// The edit, from the first Edit on; kept while switching to the preview.
  TextEditingController? _edit;
  bool _editing = false;
  bool _saving = false;

  /// Why the last save did not happen; the edit stays.
  String? _saveError;

  bool get _dirty => _edit != null && _edit!.text != _file?.text;

  bool _canEdit(FsFile f) =>
      f.text != null &&
      !f.truncated &&
      f.version != null &&
      _editable.any(widget.path.toLowerCase().endsWith);

  @override
  void dispose() {
    _edit?.dispose();
    super.dispose();
  }

  void _toggleEdit(FsFile f) => setState(() {
    _edit ??= TextEditingController(text: f.text)
      ..addListener(() => setState(() {}));
    _editing = !_editing;
  });

  Future<void> _save({FsVersion? over}) async {
    final f = _file!;
    final text = _edit!.text;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      final v = await widget.files.write(
        widget.machineId,
        widget.path,
        text,
        over ?? f.version!,
      );
      if (!mounted) return;
      setState(() {
        _file = f.saved(text, v);
        _editing = false;
        _edit!.dispose();
        _edit = null;
      });
    } on FsException catch (e) {
      if (!mounted) return;
      if (e.kind == FsErrorKind.changed) {
        setState(() => _saving = false);
        return _changed();
      }
      setState(
        () => _saveError = 'Not saved: ${e.message} Your edit is still here.',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Someone (an agent, most likely) saved the file since it was opened.
  Future<void> _changed() async {
    final name = widget.path.split('/').last;
    final pick = await _ask(
      'Changed on the machine',
      '$name changed since you opened it, maybe by an agent. Your edit is still here.',
      [
        ('keep', Icons.edit_outlined, 'Keep editing'),
        ('theirs', Icons.refresh_rounded, 'Load theirs, drop my edit'),
        ('mine', Icons.save_outlined, 'Overwrite'),
      ],
    );
    if (!mounted) return;
    switch (pick) {
      case 'theirs':
        setState(() {
          _edit?.dispose();
          _edit = null;
          _editing = false;
          _file = null;
        });
        await _load();
      case 'mine':
        try {
          final now = await widget.files.read(widget.machineId, widget.path);
          if (now.version case final v?) await _save(over: v);
        } on FsException catch (e) {
          if (mounted) setState(() => _saveError = 'Not saved: ${e.message}');
        }
    }
  }

  Future<String?> _ask(
    String title,
    String body,
    List<(String, IconData, String)> choices,
  ) => showModalBottomSheet<String>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(Tk.s16, Tk.s16, Tk.s16, Tk.s8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: Tk.s4),
                Text(body, style: TextStyle(color: Tk.muted)),
              ],
            ),
          ),
          for (final (value, icon, label) in choices)
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              onTap: () => Navigator.of(sheet).pop(value),
            ),
        ],
      ),
    ),
  );

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final f = await widget.files.read(widget.machineId, widget.path);
      if (mounted) setState(() => _file = f);
    } on FsException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error?.kind == FsErrorKind.isDir) {
      return FilesScreen(
        files: widget.files,
        machineId: widget.machineId,
        machineName: widget.machineName,
        path: widget.path,
      );
    }
    final f = _file;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final pick = await _ask(
          'Discard your edit?',
          'It is not saved on ${widget.machineName}.',
          [
            ('keep', Icons.edit_outlined, 'Keep editing'),
            ('discard', Icons.delete_outline, 'Discard'),
          ],
        );
        // A direct pop leaves past this guard.
        if (pick == 'discard' && mounted) Navigator.of(this.context).pop();
      },
      child: _scaffold(f),
    );
  }

  Widget _scaffold(FsFile? f) {
    return Scaffold(
      appBar: AppBar(
        title: PathTitle(path: widget.path, machineName: widget.machineName),
        actions: [
          if (f != null && _canEdit(f))
            IconButton(
              tooltip: _editing ? 'Preview' : 'Edit',
              icon: Icon(
                _editing ? Icons.visibility_outlined : Icons.edit_outlined,
              ),
              onPressed: () => _toggleEdit(f),
            ),
          if (_dirty)
            Padding(
              padding: EdgeInsets.only(right: Tk.s8),
              child: _saving
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : FilledButton(onPressed: _save, child: const Text('Save')),
            )
          else if (_error == null)
            IconButton(
              tooltip: 'Save to phone',
              icon: const Icon(Icons.download_rounded),
              onPressed: () => saveToPhone(
                context,
                files: widget.files,
                machineId: widget.machineId,
                path: widget.path,
                target: widget.saveTarget,
              ),
            ),
        ],
      ),
      body: switch ((_error, f)) {
        (final FsException e, _) => FsErrorView(
          error: e,
          machineName: widget.machineName,
          onRetry: _load,
        ),
        (_, null) => Center(child: CircularProgressIndicator()),
        (_, final FsFile f) => _body(f),
      },
    );
  }

  Widget _body(FsFile f) {
    final bytes = f.bytes;
    if (f.image && bytes != null) {
      return InteractiveViewer(
        maxScale: 8,
        child: Center(child: Image.memory(bytes, gaplessPlayback: true)),
      );
    }
    final text = f.text;
    if (text == null) {
      return Center(
        child: Text(
          'Binary file, ${formatSize(f.size)}',
          style: TextStyle(color: Tk.muted),
        ),
      );
    }
    final note = f.truncated
        ? Padding(
            padding: EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, 0),
            child: Text(
              'Showing the first 2 MB of ${formatSize(f.size)}',
              style: TextStyle(color: Tk.attention, fontSize: 12),
            ),
          )
        : null;
    final lower = widget.path.toLowerCase();
    final markdown = lower.endsWith('.md') || lower.endsWith('.markdown');
    final shown = _edit?.text ?? text;
    final problem = _saveError == null
        ? null
        : Padding(
            padding: EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, 0),
            child: Text(
              _saveError!,
              style: TextStyle(color: Tk.attention, fontSize: 13),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?note,
        ?problem,
        Expanded(
          child: _editing
              ? TextField(
                  controller: _edit,
                  maxLines: null,
                  expands: true,
                  keyboardType: TextInputType.multiline,
                  textAlignVertical: TextAlignVertical.top,
                  style: TextStyle(
                    fontFamily: markdown ? Tk.fontMono : null,
                    fontSize: markdown ? 14 : 15,
                    height: 1.5,
                    color: Tk.text,
                  ),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    filled: false,
                    contentPadding: EdgeInsets.all(Tk.s16),
                  ),
                )
              : markdown
              ? SingleChildScrollView(
                  padding: EdgeInsets.all(Tk.s16),
                  child: ChatMarkdown(shown),
                )
              : lower.endsWith('.txt')
              ? SingleChildScrollView(
                  padding: EdgeInsets.all(Tk.s16),
                  child: SelectableText(
                    shown,
                    style: TextStyle(fontSize: 15, height: 1.5, color: Tk.text),
                  ),
                )
              : _Code(text: shown),
        ),
      ],
    );
  }
}

class _Code extends StatelessWidget {
  const _Code({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final lines = text.endsWith('\n')
        ? text.substring(0, text.length - 1).split('\n')
        : text.split('\n');
    final style = TextStyle(
      fontFamily: Tk.fontMono,
      fontSize: 12.5,
      height: 1.5,
      color: Tk.textSoft,
    );
    // Numbers stay put while long lines scroll sideways.
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(vertical: Tk.s12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: Tk.s12),
            child: Text(
              [for (var i = 1; i <= lines.length; i++) '$i'].join('\n'),
              textAlign: TextAlign.right,
              style: style.copyWith(color: Tk.muted),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.only(right: Tk.s16),
              child: SelectableText(lines.join('\n'), style: style),
            ),
          ),
        ],
      ),
    );
  }
}
