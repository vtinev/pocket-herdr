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
import '../chat/widgets/markdown_style.dart' show openLink;
import '../update/update_tile.dart';
import '../ai/ai.dart';

/// Where the project lives, and how to support it.
const repoUrl = 'https://github.com/vtinev/pocketdevdesk';
const issuesUrl = '$repoUrl/issues/new/choose';
const donateUrl = 'https://revolut.me/vasiltinev';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.theme,
    required this.mods,
    this.updates,
    this.notify,
    this.ai,
    this.open = openLink,
  });

  /// The model the AI features use; the group is left out without it.
  final AiSettings? ai;

  final ThemeController theme;
  final ModsController mods;
  final UpdateChecker? updates;
  final NotifyController? notify;

  /// Opens a link in the browser.
  final Future<void> Function(String url) open;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: Tk.s24),
        children: [
          if (notify case final n?)
            ListenableBuilder(
              listenable: n,
              builder: (context, _) => _Group(
                title: 'Notifications',
                children: [
                  SwitchListTile(
                    key: const Key('notify-asks'),
                    secondary: const Icon(Icons.notifications_active_outlined),
                    title: const Text('When an agent needs me'),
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
                    secondary: const Icon(Icons.task_alt_outlined),
                    title: const Text("When an agent's turn ends"),
                    value: n.finished,
                    onChanged: n.enabled ? n.setFinished : null,
                  ),
                  SwitchListTile(
                    key: const Key('notify-failures'),
                    secondary: const Icon(Icons.error_outline),
                    title: const Text('When an agent reports an error'),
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
          ListenableBuilder(
            listenable: theme,
            builder: (context, _) => _Group(
              title: 'Appearance',
              children: [
                // One row that scrolls sideways: each theme in its own colours.
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(
                    Tk.s16,
                    Tk.s16,
                    Tk.s4,
                    Tk.s8,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final t in Themes.all)
                        Padding(
                          padding: const EdgeInsets.only(right: Tk.s12),
                          child: SizedBox(
                            width: 92,
                            child: _ThemeTile(
                              key: Key('theme-${t.id}'),
                              palette: t,
                              selected: t.id == theme.palette.id,
                              onTap: () => theme.select(t.id),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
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
          if (ai case final ai?)
            ListenableBuilder(
              listenable: ai,
              builder: (context, _) => _Group(
                title: 'AI',
                children: [
                  ListTile(
                    key: const Key('ai-model'),
                    leading: const AiBadge(size: 22),
                    title: const Text('AI model'),
                    subtitle: Text(switch (ai.model) {
                      null => 'Off. AI features stay off until you choose one.',
                      final m => '${m.label} · uses your own tokens',
                    }, style: TextStyle(color: Tk.muted, fontSize: 12)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _chooseAiModel(context, ai),
                  ),
                ],
              ),
            ),
          _Group(
            title: 'Extend',
            children: [
              ListTile(
                key: const Key('settings-mods'),
                leading: const Icon(Icons.extension_outlined),
                title: const Text('Mods'),
                subtitle: Text(
                  'Pages, home lines, widgets and buttons from your machines',
                  style: TextStyle(color: Tk.muted, fontSize: 12),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context)
                    .push(
                      MaterialPageRoute<void>(
                        builder: (_) => ModsSettings(controller: mods),
                      ),
                    )
                    // A mod just turned on shows now, not at the next reconnect.
                    .then((_) => mods.refreshStrips(force: true)),
              ),
            ],
          ),
          _Group(
            title: 'Support',
            children: [
              _SupportCard(onDonate: () => open(donateUrl)),
              ListTile(
                key: const Key('settings-github'),
                leading: const Icon(Icons.code),
                title: const Text('Source code on GitHub'),
                subtitle: Text(
                  'github.com/vtinev/pocketdevdesk',
                  style: TextStyle(color: Tk.muted, fontSize: 12),
                ),
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () => open(repoUrl),
              ),
              ListTile(
                key: const Key('settings-issue'),
                leading: const Icon(Icons.bug_report_outlined),
                title: const Text('Report a problem'),
                subtitle: Text(
                  'Or ask for a feature',
                  style: TextStyle(color: Tk.muted, fontSize: 12),
                ),
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () => open(issuesUrl),
              ),
            ],
          ),
          _Group(
            title: 'About',
            children: [
              if (updates case final u?) UpdateTile(checker: u),
              const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('Version'),
                trailing: Text(appVersion),
              ),
              ListTile(
                leading: const Icon(Icons.description_outlined),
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
        ],
      ),
    );
  }
}

/// A titled group of rows on one rounded card, a thin line between rows.
class _Group extends StatelessWidget {
  const _Group({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s24, Tk.s16, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Tk.s4, 0, Tk.s4, Tk.s8),
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: TextStyle(
                color: Tk.muted,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        Material(
          color: Tk.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Tk.radiusCard),
            side: BorderSide(color: Tk.line),
          ),
          child: Column(
            children: [
              for (final (i, c) in children.indexed) ...[
                if (i > 0) Divider(height: 1, indent: Tk.s16, color: Tk.line),
                c,
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

/// Why and how to support the app: one plain line and a single Donate button.
class _SupportCard extends StatelessWidget {
  const _SupportCard({required this.onDonate});

  final VoidCallback onDonate;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(Tk.s16),
    child: Row(
      children: [
        Icon(Icons.favorite_outline, color: Tk.accent),
        const SizedBox(width: Tk.s16),
        Expanded(
          child: Text(
            'PocketDevDesk is free and open source, made by one person. '
            'A donation keeps it going.',
            style: TextStyle(color: Tk.textSoft, fontSize: 13, height: 1.4),
          ),
        ),
        const SizedBox(width: Tk.s12),
        FilledButton(
          key: const Key('settings-donate'),
          onPressed: onDonate,
          child: const Text('Donate'),
        ),
      ],
    ),
  );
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
    padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s4, Tk.s16, Tk.s16),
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

/// The AI models to choose from, with Off; the chosen one ticked.
Future<void> _chooseAiModel(BuildContext context, AiSettings ai) =>
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Tk.sheet,
      showDragHandle: true,
      // Scrolls rather than overflows: a short screen or large text.
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AiBadge(),
                    const SizedBox(width: Tk.s8),
                    Expanded(
                      child: Text(
                        'AI features, such as Summarize on a held session, run this '
                        "model with its CLI on the session's machine. Each use "
                        'spends tokens from your own account there.',
                        style: TextStyle(color: Tk.muted, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
              for (final m in <AiModel?>[null, ...AiModel.all])
                ListTile(
                  key: Key('ai-${m?.id ?? 'off'}'),
                  title: Text(m?.label ?? 'Off'),
                  subtitle: m == null || m.model.isNotEmpty
                      ? null
                      : Text(
                          'Its default model',
                          style: TextStyle(color: Tk.muted, fontSize: 12),
                        ),
                  trailing: ai.model?.id == m?.id
                      ? Icon(Icons.check, color: Tk.accent)
                      : null,
                  onTap: () {
                    Navigator.of(sheet).pop();
                    ai.select(m);
                  },
                ),
            ],
          ),
        ),
      ),
    );
