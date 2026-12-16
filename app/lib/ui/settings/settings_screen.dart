import 'package:material_ui/material_ui.dart';

import '../../data/app_info.dart';
import '../../data/services/update_check.dart';
import '../mods/mods_controller.dart';
import '../notify/notify_controller.dart';
import '../mods/mods_settings.dart';
import '../theme/palette.dart';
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
    this.notify,
  });

  final ThemeController theme;
  final ModsController mods;
  final UpdateChecker? updates;
  final NotifyController? notify;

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
              child: LayoutBuilder(
                builder: (context, box) {
                  // Three to a row: each theme shown in its own colours.
                  final w = (box.maxWidth - 2 * Tk.s12) / 3;
                  return Wrap(
                    spacing: Tk.s12,
                    runSpacing: Tk.s12,
                    children: [
                      for (final t in Themes.all)
                        SizedBox(
                          width: w,
                          child: _ThemeTile(
                            key: Key('theme-${t.id}'),
                            palette: t,
                            selected: t.id == theme.palette.id,
                            onTap: () => theme.select(t.id),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
          ListenableBuilder(
            listenable: theme,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SizeChoice<double>(
                  key: const Key('chat-size'),
                  label: 'Chat text',
                  choices: {
                    0.9: 'Small',
                    1.0: 'Default',
                    1.15: 'Large',
                    1.3: 'Larger',
                  },
                  selected: Tk.chatScale,
                  onChanged: theme.setChatScale,
                ),
                _SizeChoice<double?>(
                  key: const Key('terminal-size'),
                  label: 'Terminal text',
                  choices: {null: 'Fit', 9.0: '9', 11.0: '11', 13.0: '13'},
                  selected: Tk.terminalFont,
                  onChanged: theme.setTerminalFont,
                ),
              ],
            ),
          ),
          if (notify case final n?) ...[
            const _Section('Notifications'),
            ListenableBuilder(
              listenable: n,
              builder: (context, _) => Column(
                children: [
                  SwitchListTile(
                    key: const Key('notify-asks'),
                    title: const Text('Notify me when an agent needs me'),
                    subtitle: Text(
                      n.refused ??
                          'Keeps your machines connected while an agent works, '
                              'shown as "Watching N agents".',
                      style: TextStyle(
                        color: n.refused != null ? Tk.danger : Tk.muted,
                        fontSize: 12,
                      ),
                    ),
                    value: n.enabled,
                    onChanged: n.setEnabled,
                  ),
                  SwitchListTile(
                    key: const Key('notify-finished'),
                    title: const Text("Notify me when an agent's turn ends"),
                    value: n.finished,
                    onChanged: n.enabled ? n.setFinished : null,
                  ),
                  SwitchListTile(
                    key: const Key('notify-failures'),
                    title: const Text(
                      'Notify me when an agent reports an error',
                    ),
                    subtitle: Text(
                      'It says only that it happened; open the chat for what.',
                      style: TextStyle(color: Tk.muted, fontSize: 12),
                    ),
                    value: n.failures,
                    onChanged: n.enabled ? n.setFailures : null,
                  ),
                ],
              ),
            ),
          ],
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
              applicationName: 'PocketDevDesk',
              applicationVersion: appVersion,
            ),
          ),
        ],
      ),
    );
  }
}

/// One theme as a small preview: its background, a card with a line of text,
/// its accent and its attention dot, and its name under it.
class _ThemeTile extends StatelessWidget {
  const _ThemeTile({
    super.key,
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final Palette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final r = 14.0 * p.radius;
    Widget bar(Color c, double f) => FractionallySizedBox(
      widthFactor: f,
      child: Container(
        height: 4,
        decoration: BoxDecoration(
          color: c,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: p.name,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Tk.radiusCard),
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              height: 72,
              padding: const EdgeInsets.all(Tk.s8),
              decoration: BoxDecoration(
                color: p.background,
                borderRadius: BorderRadius.circular(r + Tk.s8),
                border: Border.all(
                  color: selected ? Tk.accent : Tk.line,
                  width: selected ? 2 : 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: Tk.s8),
                      decoration: BoxDecoration(
                        color: p.surface,
                        borderRadius: BorderRadius.circular(r),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(child: bar(p.text, 0.8)),
                              const SizedBox(width: Tk.s4),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: p.attention,
                                  shape: BoxShape.circle,
                                ),
                                child: const SizedBox.square(dimension: 6),
                              ),
                            ],
                          ),
                          const SizedBox(height: Tk.s4),
                          bar(p.muted, 0.55),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: 28,
                    height: 8,
                    decoration: BoxDecoration(
                      color: p.accent,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Tk.s4),
            Text(
              p.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: selected ? Tk.text : Tk.textSoft,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A label over a row of fixed choices.
class _SizeChoice<T> extends StatelessWidget {
  const _SizeChoice({
    super.key,
    required this.label,
    required this.choices,
    required this.selected,
    required this.onChanged,
  });

  final String label;
  final Map<T, String> choices;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s12, Tk.s16, Tk.s4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: Tk.muted, fontSize: 13)),
        const SizedBox(height: Tk.s8),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<T>(
            showSelectedIcon: false,
            segments: [
              for (final e in choices.entries)
                ButtonSegment(
                  value: e.key,
                  label: Text(e.value, maxLines: 1, softWrap: false),
                ),
            ],
            // A stored value outside the choices selects none rather than crashing.
            selected: {if (choices.containsKey(selected)) selected},
            emptySelectionAllowed: true,
            onSelectionChanged: (s) {
              if (s.isNotEmpty) onChanged(s.single);
            },
          ),
        ),
      ],
    ),
  );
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
