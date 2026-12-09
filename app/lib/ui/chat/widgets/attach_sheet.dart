import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';

/// The one attach sheet: photos from the library (several at once) or one from the
/// camera, as bytes and a name each. Empty when the person backs out.
Future<List<(Uint8List, String)>> pickPhotos(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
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
            onTap: () => Navigator.of(context).pop(ImageSource.gallery),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Camera'),
            onTap: () => Navigator.of(context).pop(ImageSource.camera),
          ),
          const SizedBox(height: Tk.s8),
        ],
      ),
    ),
  );
  if (source == null) return const [];
  // Scaled down on the phone: a 12 MP photo is more than an agent needs and the radio pays.
  final picker = ImagePicker();
  final files = source == ImageSource.gallery
      ? await picker.pickMultiImage(
          maxWidth: 2560,
          maxHeight: 2560,
          imageQuality: 85,
        )
      : [
          ?await picker.pickImage(
            source: source,
            maxWidth: 2560,
            maxHeight: 2560,
            imageQuality: 85,
          ),
        ];
  return [for (final f in files) (await f.readAsBytes(), f.name)];
}
