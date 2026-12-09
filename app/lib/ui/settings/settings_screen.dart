import 'package:material_ui/material_ui.dart';

import '../../data/app_info.dart';
import '../../data/services/update_check.dart';
import '../mods/mods_controller.dart';
import '../mods/mods_settings.dart';
import '../theme/theme_controller.dart';
import '../theme/themes.dart';
import '../theme/tokens.dart';
import '../update/update_tile.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.theme,
    required this.mods,
    this.updates,
  });

  final ThemeController theme;
  final ModsController mods;
  final UpdateChecker? updates;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          const _Section('Appearance'),
          ListenableBuilder(
            listenable: theme,
            builder: (context, _) => Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Tk.s16,
                vertical: Tk.s8,
              ),
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  for (final t in Themes.all)
                    ButtonSegment(value: t.id, label: Text(t.name)),
                ],
                selected: {theme.palette.id},
                onSelectionChanged: (s) => theme.select(s.single),
              ),
            ),
          ),
          const _Section('Machines'),
          ListTile(
            leading: const Icon(Icons.extension_outlined),
            title: const Text('Mods'),
            subtitle: const Text(
              'Extra pages and home lines, such as Plan Quotas',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context)
                .push(
                  MaterialPageRoute<void>(
                    builder: (_) => ModsSettings(controller: mods),
                  ),
                  // A mod just turned on gets its home line now, not at the next reconnect.
                )
                .then((_) => mods.refreshStrips(force: true)),
          ),
          const _Section('About'),
          if (updates case final u?) UpdateTile(checker: u),
          const ListTile(title: Text('Version'), trailing: Text(appVersion)),
          ListTile(
            title: const Text('Licences'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'pocket-herdr',
              applicationVersion: appVersion,
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s24, Tk.s16, Tk.s4),
    child: Text(
      text,
      style: TextStyle(
        color: Tk.muted,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
