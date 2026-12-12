import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';

enum _Source { gallery, camera, file }

/// The one attach sheet: photos from the library (several at once), one from the
/// camera, or any file. Empty when the person backs out.
Future<List<XFile>> pickAttachments(BuildContext context) async {
  final source = await showModalBottomSheet<_Source>(
    context: context,
    backgroundColor: Tk.sheet,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Photo library'),
            onTap: () => Navigator.of(context).pop(_Source.gallery),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Camera'),
            onTap: () => Navigator.of(context).pop(_Source.camera),
          ),
          ListTile(
            key: const Key('attach-file'),
            leading: const Icon(Icons.insert_drive_file_outlined),
            title: const Text('File'),
            onTap: () => Navigator.of(context).pop(_Source.file),
          ),
          const SizedBox(height: Tk.s8),
        ],
      ),
    ),
  );
  if (source == null) return const [];
  if (source == _Source.file) {
    // Copied into the app's cache: Android hands out a content URI, not a path.
    final path = await FlutterFileDialog.pickFile(
      params: const OpenFileDialogParams(copyFileToCacheDir: true),
    );
    return [?(path == null ? null : XFile(path))];
  }
  // Scaled down on the phone: a 12 MP photo is more than an agent needs and the radio pays.
  final picker = ImagePicker();
  return source == _Source.gallery
      ? await picker.pickMultiImage(
          maxWidth: 2560,
          maxHeight: 2560,
          imageQuality: 85,
        )
      : [
          ?await picker.pickImage(
            source: ImageSource.camera,
            maxWidth: 2560,
            maxHeight: 2560,
            imageQuality: 85,
          ),
        ];
}
