import 'package:material_ui/material_ui.dart';

import '../../data/services/update_check.dart';
import '../../data/services/update_installer.dart';
import '../chat/widgets/markdown_style.dart';
import '../theme/tokens.dart';
import 'whats_new.dart';

/// Settings' update row: up to date, a newer release to install, or why it
/// couldn't check, with Check now.
class UpdateTile extends StatelessWidget {
  const UpdateTile({
    super.key,
    required this.checker,
    this.updater = const AndroidUpdater(),
    this.open = openLink,
  });

  final UpdateChecker checker;
  final Updater updater;

  /// Opens a link in the browser: the way out when the app can't update itself.
  final Future<void> Function(String url) open;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: checker,
    builder: (context, _) {
      final r = checker.available;
      if (r != null) {
        return ListTile(
          leading: Icon(Icons.system_update_outlined, color: Tk.accent),
          title: Text('Version ${r.version} is out'),
          subtitle: Text(
            'You have ${checker.current}',
            style: TextStyle(color: Tk.muted),
          ),
          trailing: FilledButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (_) =>
                  UpdateSheet(release: r, updater: updater, open: open),
            ),
            child: const Text('Update'),
          ),
        );
      }
      final failed = checker.failed;
      return ListTile(
        leading: Icon(Icons.update, color: Tk.muted),
        title: Text(
          checker.checking
              ? 'Checking for updates…'
              : failed != null
              ? "Couldn't check for updates"
              : checker.checkedAt == null
              ? 'Updates'
              : 'Up to date',
        ),
        subtitle: Text(
          failed ?? 'Version ${checker.current}',
          style: TextStyle(color: failed != null ? Tk.danger : Tk.muted),
        ),
        trailing: TextButton(
          onPressed: checker.checking ? null : () => checker.check(force: true),
          child: const Text('Check now'),
        ),
      );
    },
  );
}

/// The pre-release channel: test builds of the next version, offered as updates.
class PreReleaseSwitch extends StatelessWidget {
  const PreReleaseSwitch({super.key, required this.checker});

  final UpdateChecker checker;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: checker,
    builder: (context, _) => SwitchListTile(
      key: const Key('update-pre'),
      secondary: const Icon(Icons.science_outlined),
      title: const Text('Pre-releases'),
      subtitle: Text(
        'Get test builds of the next version before it ships. '
        'They can have bugs.',
        style: TextStyle(color: Tk.muted, fontSize: 12),
      ),
      value: checker.pre ?? false,
      onChanged: checker.pre == null || checker.checking
          ? null
          : checker.setPre,
    ),
  );
}

/// What a newer release adds, and Update now: download, check, install.
class UpdateSheet extends StatefulWidget {
  const UpdateSheet({
    super.key,
    required this.release,
    required this.updater,
    required this.open,
  });

  final Release release;
  final Updater updater;
  final Future<void> Function(String url) open;

  @override
  State<UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<UpdateSheet> {
  double? _progress;
  String? _error;
  String? _status;
  bool get _busy => _progress != null;

  Future<void> _update() async {
    final r = widget.release;
    final apk = r.apkUrl, sums = r.sumsUrl;
    if (apk == null || sums == null) {
      setState(() => _error = "This release can't be installed from the app.");
      return;
    }
    setState(() {
      _progress = 0;
      _error = null;
      _status = null;
    });
    try {
      final path = await widget.updater.download(
        Uri.parse(apk),
        Uri.parse(sums),
        progress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      final started = await widget.updater.install(path);
      if (!mounted) return;
      setState(() {
        _progress = null;
        _status = started
            ? 'Confirm the update in the Android dialog.'
            : 'Allow installs from PocketDevDesk on the page that opened, '
                  'then tap Update now again.';
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _progress = null;
        _error = e is UpdateException
            ? e.message
            : "Couldn't start the installer.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.release;
    final p = _progress;
    return NotesSheet(
      title: "What's new in ${r.version}",
      notes: r.notes,
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (p != null) ...[
            LinearProgressIndicator(
              value: p,
              color: Tk.accent,
              backgroundColor: Tk.raised,
              borderRadius: BorderRadius.circular(2),
            ),
            const SizedBox(height: Tk.s8),
            Text(
              p >= 1 ? 'Checking…' : 'Downloading ${(p * 100).round()}%',
              style: TextStyle(color: Tk.muted),
            ),
            const SizedBox(height: Tk.s12),
          ],
          if (_error case final e?) ...[
            Text(e, style: TextStyle(color: Tk.danger)),
            const SizedBox(height: Tk.s12),
          ],
          if (_status case final s?) ...[
            Text(s, style: TextStyle(color: Tk.textSoft)),
            const SizedBox(height: Tk.s12),
          ],
          FilledButton(
            onPressed: _busy ? null : _update,
            child: Text(_error != null ? 'Try again' : 'Update now'),
          ),
          if (_error != null)
            TextButton(
              onPressed: () => widget.open(r.apkUrl ?? r.pageUrl),
              child: const Text('Download in the browser'),
            ),
        ],
      ),
    );
  }
}
