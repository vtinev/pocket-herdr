import 'package:material_ui/material_ui.dart';

import '../../data/app_info.dart';
import '../theme/theme_controller.dart';
import '../theme/themes.dart';
import '../theme/tokens.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.theme});

  final ThemeController theme;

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
          const _Section('About'),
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
