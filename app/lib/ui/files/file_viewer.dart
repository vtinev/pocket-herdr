import 'package:material_ui/material_ui.dart';

import '../../data/repositories/files_repository.dart';
import '../../data/wire/fs.dart';
import '../chat/widgets/markdown_style.dart';
import '../theme/tokens.dart';
import 'files_screen.dart';
import 'save_sheet.dart';

/// One file: Markdown rendered, pictures zoomable, everything else as text with line
/// numbers. A folder path shows the folder instead.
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

class _FileViewerState extends State<FileViewer> {
  FsFile? _file;
  FsException? _error;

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
    return Scaffold(
      appBar: AppBar(
        title: PathTitle(path: widget.path, machineName: widget.machineName),
        actions: [
          if (_error == null)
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
    final markdown = widget.path.toLowerCase().endsWith('.md');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?note,
        Expanded(
          child: markdown
              ? SingleChildScrollView(
                  padding: EdgeInsets.all(Tk.s16),
                  child: ChatMarkdown(text),
                )
              : _Code(text: text),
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
