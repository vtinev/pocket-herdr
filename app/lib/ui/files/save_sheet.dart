import 'dart:io';

import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/repositories/files_repository.dart';
import '../../data/wire/fs.dart';
import '../theme/tokens.dart';

/// Where a downloaded file goes: a temporary copy, then wherever the person picks.
abstract interface class SaveTarget {
  Future<File> tempFile(String name);

  /// False when the person backed out of the picker.
  Future<bool> save(File file, String name);
}

/// Android's own save dialog: the person picks the folder, so no storage permission.
class DeviceSaveTarget implements SaveTarget {
  const DeviceSaveTarget();

  @override
  Future<File> tempFile(String name) async {
    final dir = await getTemporaryDirectory();
    return File(
      '${dir.path}/download-${DateTime.now().microsecondsSinceEpoch}-$name',
    );
  }

  @override
  Future<bool> save(File file, String name) async {
    try {
      final saved = await FlutterFileDialog.saveFile(
        params: SaveFileDialogParams(sourceFilePath: file.path, fileName: name),
      );
      return saved != null;
    } finally {
      if (file.existsSync()) await file.delete();
    }
  }
}

/// Copies a file from the machine to the phone, showing progress and the outcome.
Future<void> saveToPhone(
  BuildContext context, {
  required FilesBackend files,
  required String machineId,
  required String path,
  SaveTarget target = const DeviceSaveTarget(),
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: Tk.sheet,
  showDragHandle: true,
  isDismissible: false,
  builder: (_) => _SaveSheet(
    files: files,
    machineId: machineId,
    path: path,
    target: target,
  ),
);

class _SaveSheet extends StatefulWidget {
  const _SaveSheet({
    required this.files,
    required this.machineId,
    required this.path,
    required this.target,
  });

  final FilesBackend files;
  final String machineId;
  final String path;
  final SaveTarget target;

  @override
  State<_SaveSheet> createState() => _SaveSheetState();
}

class _SaveSheetState extends State<_SaveSheet> {
  int _got = 0;
  int? _size;
  bool _cancelled = false;

  /// Null while it runs.
  String? _outcome;
  bool _failed = false;

  String get _name =>
      widget.path.split('/').where((p) => p.isNotEmpty).lastOrNull ?? 'file';

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _got = 0;
      _outcome = null;
      _failed = false;
      _cancelled = false;
    });
    try {
      final tmp = await widget.target.tempFile(_name);
      final done = await download(
        widget.files,
        widget.machineId,
        widget.path,
        tmp,
        progress: (got, size) {
          if (mounted) {
            setState(() {
              _got = got;
              _size = size;
            });
          }
        },
        cancelled: () => _cancelled || !mounted,
      );
      if (!done) {
        if (mounted) Navigator.of(context).pop();
        return;
      }
      final saved = await widget.target.save(tmp, _name);
      _finish(saved ? 'Saved to the phone.' : 'Not saved.', failed: false);
    } on FsException catch (e) {
      _finish(e.message, failed: true);
    } on Object catch (e) {
      _finish("Couldn't save it: $e", failed: true);
    }
  }

  void _finish(String text, {required bool failed}) {
    if (mounted) {
      setState(() {
        _outcome = text;
        _failed = failed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = _size;
    final outcome = _outcome;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: Tk.s12),
            if (outcome == null) ...[
              LinearProgressIndicator(
                value: size == null || size == 0 ? null : _got / size,
              ),
              const SizedBox(height: Tk.s8),
              Text(
                size == null
                    ? 'Starting…'
                    : '${formatSize(_got)} of ${formatSize(size)}',
                style: TextStyle(color: Tk.muted, fontSize: 13),
              ),
              const SizedBox(height: Tk.s12),
              OutlinedButton(
                onPressed: () => _cancelled = true,
                child: const Text('Cancel'),
              ),
            ] else ...[
              Text(
                outcome,
                style: TextStyle(color: _failed ? Tk.danger : Tk.text),
              ),
              const SizedBox(height: Tk.s12),
              Row(
                children: [
                  if (_failed) ...[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _run,
                        child: const Text('Try again'),
                      ),
                    ),
                    const SizedBox(width: Tk.s12),
                  ],
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Done'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
