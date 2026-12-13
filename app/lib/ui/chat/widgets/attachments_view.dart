import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';
import 'markdown_style.dart';

final _attachedPath = RegExp(r'^(/|~/)\S*\.[A-Za-z0-9]{1,6}$');
final _image = RegExp(r'\.(png|jpe?g|gif|webp|bmp)$', caseSensitive: false);

/// A message's words and the files attached to it: the paths the app (or the
/// person) put at its end. Paths inside a sentence stay in its words.
({String words, List<String> paths}) splitAttachments(String text) {
  final tokens = text.trimRight().split(RegExp(r'(?<=\s)(?=\S)'));
  var i = tokens.length;
  while (i > 0 && _attachedPath.hasMatch(tokens[i - 1].trim())) {
    i--;
  }
  return (
    words: tokens.take(i).join().trimRight(),
    paths: [for (final t in tokens.skip(i)) t.trim()],
  );
}

/// The attached files under a message: photos as pictures, other files as a tile
/// with their extension. A tap opens the file.
class AttachmentStrip extends StatelessWidget {
  const AttachmentStrip({
    super.key,
    required this.paths,
    this.local = const {},
  });

  final List<String> paths;

  /// Bytes the phone still holds (a message not sent yet), by path.
  final Map<String, Uint8List> local;

  @override
  Widget build(BuildContext context) {
    final links = PathLinks.maybeOf(context);
    return Wrap(
      spacing: Tk.s8,
      runSpacing: Tk.s8,
      alignment: WrapAlignment.end,
      children: [
        for (final p in paths)
          _Tile(
            key: ValueKey(p),
            path: p,
            local: local[p],
            load: links?.bytes,
            onTap: links == null ? null : () => links.open(p),
          ),
      ],
    );
  }
}

class _Tile extends StatefulWidget {
  const _Tile({
    super.key,
    required this.path,
    this.local,
    this.load,
    this.onTap,
  });

  final String path;
  final Uint8List? local;
  final Future<Uint8List> Function(String path)? load;
  final VoidCallback? onTap;

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  Future<Uint8List>? _bytes;

  bool get _isImage => _image.hasMatch(widget.path);

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(_Tile old) {
    super.didUpdateWidget(old);
    if (old.load != widget.load || old.local != widget.local) _fetch();
  }

  void _fetch() {
    final local = widget.local;
    _bytes = !_isImage
        ? null
        : local != null
        ? Future.value(local)
        : widget.load?.call(widget.path);
  }

  String get _name => widget.path.split('/').last;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final child = _bytes == null
        ? _FileBox(name: _name, icon: Icons.insert_drive_file_outlined)
        : FutureBuilder(
            future: _bytes,
            builder: (context, snap) => switch (snap) {
              AsyncSnapshot(hasData: true, :final data?) => Image.memory(
                data,
                width: _side,
                height: _side,
                fit: BoxFit.cover,
                cacheWidth: (_side * dpr).round(),
                gaplessPlayback: true,
                errorBuilder: (_, _, _) =>
                    _FileBox(name: _name, icon: Icons.broken_image_outlined),
              ),
              AsyncSnapshot(hasError: true) => _FileBox(
                name: _name,
                icon: Icons.broken_image_outlined,
              ),
              _ => _FileBox(name: _name, icon: Icons.image_outlined),
            },
          );
    return Semantics(
      button: widget.onTap != null,
      label: _name,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(Tk.radiusCard),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Tk.radiusCard),
            child: SizedBox.square(dimension: _side, child: child),
          ),
        ),
      ),
    );
  }
}

const double _side = 112;

/// A file shown by its icon, extension and name: not a photo, not loaded yet, or
/// not loadable (offline, gone, too big).
class _FileBox extends StatelessWidget {
  const _FileBox({required this.name, required this.icon});

  final String name;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final dot = name.lastIndexOf('.');
    final ext = dot > 0 ? name.substring(dot + 1).toUpperCase() : '';
    return ColoredBox(
      color: Tk.codeBg,
      child: Padding(
        padding: const EdgeInsets.all(Tk.s8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Tk.muted),
            if (ext.isNotEmpty)
              Text(ext, style: TextStyle(color: Tk.muted, fontSize: 11)),
            const SizedBox(height: Tk.s4),
            Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(color: Tk.textSoft, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}
