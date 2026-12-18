import 'package:material_ui/material_ui.dart';

import '../../data/repositories/files_repository.dart';
import '../../data/wire/fs.dart';
import '../theme/tokens.dart';
import 'file_viewer.dart';

/// One folder on a machine: folders first, then files; tap to go in or open.
class FilesScreen extends StatefulWidget {
  const FilesScreen({
    super.key,
    required this.files,
    required this.machineId,
    required this.machineName,
    required this.path,
    this.onPick,
    this.listing,
  });

  final FilesBackend files;
  final String machineId;
  final String machineName;
  final String path;

  /// Picking a folder: folders open, files are dimmed, and a button takes this one.
  final void Function(String path)? onPick;

  /// The listing of [path] when the caller already has it (a typed path checked before opening).
  final FsListing? listing;

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  FsListing? _listing;
  FsException? _error;
  bool _showHidden = false;

  /// What is typed above the list: a path (`/…` or `~…`) to open, else a filter.
  String _typed = '';
  bool get _isPath => _typed.startsWith('/') || _typed.startsWith('~');

  /// A typed path being checked before it opens.
  bool _going = false;

  /// The typed path that did not open, and why. This folder stays on screen.
  ({String path, FsException error})? _goFailed;

  @override
  void initState() {
    super.initState();
    final given = widget.listing;
    if (given != null) {
      _listing = given;
    } else {
      _load();
    }
  }

  /// Opens a typed path only after it lists; a failure stays here with the text.
  Future<void> _go(String typed) async {
    final path = typed.trim();
    if (_going || path.isEmpty) return;
    setState(() {
      _going = true;
      _goFailed = null;
    });
    try {
      final l = await widget.files.list(widget.machineId, path);
      if (!mounted) return;
      setState(() => _going = false);
      _push(path, FsKind.dir, listing: l);
    } on FsException catch (e) {
      if (!mounted) return;
      setState(() {
        _going = false;
        _goFailed = (path: path, error: e);
      });
    }
  }

  /// Lists the folder. The last list stays on screen until the new one arrives.
  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final l = await widget.files.list(widget.machineId, widget.path);
      if (mounted) setState(() => _listing = l);
    } on FsException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _open(FsEntry e) {
    if (widget.onPick != null && e.kind != FsKind.dir) return;
    final path = widget.path.endsWith('/')
        ? '${widget.path}${e.name}'
        : '${widget.path}/${e.name}';
    _push(path, e.kind);
  }

  /// The folder above, from the real path (`~` is the home folder, whose parent is not `/`).
  void _up(String parent) => _push(parent, FsKind.dir);

  /// Opens [path]; back here, the folder lists again: a file may have been saved, or
  /// the machine changed what is in it meanwhile.
  Future<void> _push(String path, FsKind kind, {FsListing? listing}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => kind == FsKind.dir
            ? FilesScreen(
                files: widget.files,
                machineId: widget.machineId,
                machineName: widget.machineName,
                path: path,
                onPick: widget.onPick,
                listing: listing,
              )
            : FileViewer(
                files: widget.files,
                machineId: widget.machineId,
                machineName: widget.machineName,
                path: path,
              ),
      ),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final listing = _listing;
    final filter = _isPath ? '' : _typed.trim().toLowerCase();
    final entries = listing?.entries
        .where((e) => _showHidden || !e.hidden)
        .where((e) => e.name.toLowerCase().contains(filter))
        .toList();
    final hiddenCount = listing?.entries.where((e) => e.hidden).length ?? 0;
    final pick = widget.onPick;
    return Scaffold(
      bottomNavigationBar: pick == null || _error != null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(Tk.s12),
                child: FilledButton(
                  key: const Key('use-folder'),
                  // Not before the listing says where the folder really is: `~/x`
                  // is not a path an agent's cwd would ever match.
                  onPressed: listing == null ? null : () => pick(listing.path),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(Tk.minTouch + 4),
                  ),
                  child: const Text('Use this folder'),
                ),
              ),
            ),
      appBar: AppBar(
        title: PathTitle(
          path: listing?.path ?? widget.path,
          machineName: widget.machineName,
          onUp: listing == null || listing.path == '/' ? null : _up,
        ),
        actions: [
          if (hiddenCount > 0)
            IconButton(
              tooltip: _showHidden ? 'Hide dotfiles' : 'Show dotfiles',
              onPressed: () => setState(() => _showHidden = !_showHidden),
              icon: Icon(
                _showHidden
                    ? Icons.visibility_rounded
                    : Icons.visibility_off_outlined,
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          if (listing != null && _error == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Tk.s12, Tk.s8, Tk.s12, 0),
              child: TextField(
                key: const Key('go-or-filter'),
                onChanged: (v) => setState(() {
                  _typed = v;
                  _goFailed = null;
                }),
                textInputAction: TextInputAction.go,
                onSubmitted: (v) {
                  if (_isPath) _go(v);
                },
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.search_rounded, color: Tk.muted),
                  hintText: 'Filter, or type a path',
                  hintStyle: TextStyle(color: Tk.muted),
                ),
              ),
            ),
          if (_going) const LinearProgressIndicator(minHeight: 2),
          if (_goFailed case final failed?)
            Padding(
              padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      fsErrorText(failed.error, widget.machineName),
                      key: const Key('go-error'),
                      style: TextStyle(color: Tk.danger),
                    ),
                  ),
                  TextButton(
                    key: const Key('go-retry'),
                    onPressed: () => _go(failed.path),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          Expanded(child: _body(listing, entries, hiddenCount, pick)),
        ],
      ),
    );
  }

  Widget _body(
    FsListing? listing,
    List<FsEntry>? entries,
    int hiddenCount,
    void Function(String path)? pick,
  ) {
    return switch ((_error, entries)) {
      (final FsException e, _) => FsErrorView(
        error: e,
        machineName: widget.machineName,
        onRetry: _load,
      ),
      (_, null) => const Center(child: CircularProgressIndicator()),
      (_, final List<FsEntry> list) when list.isEmpty => RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            Padding(
              padding: const EdgeInsets.all(Tk.s16),
              child: Center(
                child: Text(
                  !_isPath && _typed.trim().isNotEmpty
                      ? 'Nothing matches'
                      : hiddenCount > 0
                      ? 'Only dotfiles here'
                      : 'Empty folder',
                  style: TextStyle(color: Tk.muted),
                ),
              ),
            ),
          ],
        ),
      ),
      (_, final List<FsEntry> list) => RefreshIndicator(
        onRefresh: _load,
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount: list.length + (listing!.truncated ? 1 : 0),
          itemBuilder: (context, i) {
            if (i == list.length) {
              return Padding(
                padding: EdgeInsets.all(Tk.s16),
                child: Text(
                  'Showing the first 2000 entries',
                  style: TextStyle(color: Tk.muted),
                ),
              );
            }
            final e = list[i];
            final dir = e.kind == FsKind.dir;
            return ListTile(
              minTileHeight: Tk.minTouch + 8,
              leading: Icon(
                dir ? Icons.folder_rounded : Icons.description_outlined,
                color: dir ? Tk.accent : Tk.muted,
                size: 22,
              ),
              title: Text(
                e.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  color: e.hidden || (pick != null && !dir)
                      ? Tk.muted
                      : Tk.text,
                ),
              ),
              trailing: e.size == null
                  ? (dir
                        ? Icon(Icons.chevron_right_rounded, color: Tk.muted)
                        : null)
                  : Text(
                      formatSize(e.size!),
                      style: TextStyle(color: Tk.muted, fontSize: 12),
                    ),
              onTap: () => _open(e),
            );
          },
        ),
      ),
    };
  }
}

/// The last part of a path, with the machine and the folder above it underneath.
class PathTitle extends StatelessWidget {
  const PathTitle({
    super.key,
    required this.path,
    required this.machineName,
    this.onUp,
  });

  final String path;
  final String machineName;

  /// Opens the folder above (named on the second line), when there is one to open.
  final void Function(String parent)? onUp;

  @override
  Widget build(BuildContext context) {
    final trimmed = path.length > 1 && path.endsWith('/')
        ? path.substring(0, path.length - 1)
        : path;
    final cut = trimmed.lastIndexOf('/');
    final name = cut < 0 || trimmed == '/'
        ? trimmed
        : trimmed.substring(cut + 1);
    final parent = cut <= 0 ? '/' : trimmed.substring(0, cut);
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        Text(
          trimmed == '/' ? machineName : '$machineName · $parent',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            color: Tk.muted,
            decoration: onUp == null ? null : TextDecoration.underline,
            decorationColor: Tk.muted,
          ),
        ),
      ],
    );
    final up = onUp;
    if (up == null) return column;
    // The whole title is the target: the line naming the folder above is too small alone.
    return InkWell(
      onTap: () => up(parent),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Tk.minTouch),
        child: Align(alignment: Alignment.centerLeft, child: column),
      ),
    );
  }
}

/// What went wrong reading a file or folder, in words.
String fsErrorText(FsException error, String machineName) =>
    switch (error.kind) {
      FsErrorKind.notFound => 'Not found on $machineName.',
      FsErrorKind.denied => "$machineName doesn't let you read this.",
      FsErrorKind.offline => '$machineName is not reachable right now.',
      _ => "Couldn't read it: ${error.message}",
    };

/// What went wrong reading a file or folder, and what to do.
class FsErrorView extends StatelessWidget {
  const FsErrorView({
    super.key,
    required this.error,
    required this.machineName,
    required this.onRetry,
  });

  final FsException error;
  final String machineName;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final text = fsErrorText(error, machineName);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Tk.s24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text, textAlign: TextAlign.center),
            if (error.kind == FsErrorKind.offline ||
                error.kind == FsErrorKind.other) ...[
              const SizedBox(height: Tk.s12),
              TextButton(onPressed: onRetry, child: const Text('Try again')),
            ],
          ],
        ),
      ),
    );
  }
}
