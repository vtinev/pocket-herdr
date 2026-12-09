import 'package:material_ui/material_ui.dart';

import '../../data/services/update_check.dart';
import '../chat/widgets/markdown_style.dart';
import '../theme/tokens.dart';

/// Settings' update row: up to date, a newer release to download, or why it couldn't
/// check, with Check now.
class UpdateTile extends StatelessWidget {
  const UpdateTile({super.key, required this.checker, this.open = openLink});

  final UpdateChecker checker;

  /// Opens the APK in the browser, which downloads it.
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
            onPressed: () => open(r.apkUrl ?? r.pageUrl),
            child: const Text('Download'),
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
