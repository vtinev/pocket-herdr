import 'dart:async';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/repositories/project_info_repository.dart';
import '../../data/wire/project_info.dart';
import '../theme/tokens.dart';

/// The project's own logo, or a tile with the folder name's first letter.
class ProjectLogo extends StatelessWidget {
  const ProjectLogo({
    super.key,
    this.info,
    required this.name,
    required this.size,
  });

  final ProjectInfo? info;
  final String name;
  final double size;

  Widget _initial() {
    final letter = name.isEmpty ? '?' : name.characters.first.toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      color: Tk.raised,
      child: Text(
        letter,
        style: TextStyle(
          color: Tk.muted,
          fontSize: size * 0.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final logo = info?.logo;
    return ClipRRect(
      borderRadius: BorderRadius.circular(Tk.radiusChip),
      child: SizedBox(
        width: size,
        height: size,
        child: logo == null
            ? _initial()
            : info!.logoIsSvg
            ? SvgPicture.memory(
                logo,
                width: size,
                height: size,
                fit: BoxFit.cover,
                placeholderBuilder: (_) => _initial(),
                errorBuilder: (_, _, _) => _initial(),
              )
            : Image.memory(
                logo,
                width: size,
                height: size,
                // A logo can be a huge PNG in a small file: never decode it
                // larger than it is drawn.
                cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                    .round(),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => _initial(),
              ),
      ),
    );
  }
}

/// Asks for a project's info on its first build and rebuilds with it. Without a
/// [backend] the builder gets nothing.
class ProjectInfoBuilder extends StatefulWidget {
  const ProjectInfoBuilder({
    super.key,
    required this.backend,
    required this.machineId,
    required this.path,
    required this.builder,
  });

  final ProjectInfoBackend? backend;
  final String machineId;
  final String path;
  final Widget Function(BuildContext context, ProjectInfo? info) builder;

  @override
  State<ProjectInfoBuilder> createState() => _ProjectInfoBuilderState();
}

class _ProjectInfoBuilderState extends State<ProjectInfoBuilder> {
  ProjectInfo? _info;
  StreamSubscription<String>? _ready;

  @override
  void dispose() {
    unawaited(_ready?.cancel());
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void didUpdateWidget(ProjectInfoBuilder old) {
    super.didUpdateWidget(old);
    if (old.machineId != widget.machineId || old.path != widget.path) _ask();
  }

  Future<void> _ask() async {
    final b = widget.backend;
    if (b == null) return;
    final m = widget.machineId, p = widget.path;
    _info = b.cached(m, p);
    final got = await b.load(m, p);
    if (!mounted || m != widget.machineId || p != widget.path) return;
    if (got != _info) setState(() => _info = got);
    if (_info?.branch != null) {
      unawaited(_ready?.cancel());
      _ready = null;
    } else {
      // Not known yet, or only a stored logo (maybe the machine is still
      // connecting): ask again when its link is ready. Fresh answers come from
      // memory without a request.
      _ready ??= b.machineReady.listen((id) {
        if (id == widget.machineId) unawaited(_ask());
      });
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _info);
}
