import 'package:material_ui/material_ui.dart';

import '../../data/wire/mods.dart';
import '../theme/tokens.dart';
import 'gallery_page.dart';
import 'mod_icon.dart';
import 'mod_page.dart';
import 'mods_controller.dart';

/// Settings › Mods: each reachable machine's mods, each with its own switch.
class ModsSettings extends StatelessWidget {
  const ModsSettings({super.key, required this.controller});

  final ModsController controller;

  @override
  Widget build(BuildContext context) {
    final machines = controller.machines();
    return Scaffold(
      appBar: AppBar(title: const Text('Mods')),
      body: machines.isEmpty
          ? Center(
              child: Text(
                'Mods show up here once a machine is reachable.',
                style: TextStyle(color: Tk.muted),
              ),
            )
          : ListView(
              children: [
                for (final (id, name) in machines)
                  _MachineMods(controller: controller, id: id, name: name),
                Padding(
                  padding: const EdgeInsets.all(Tk.s16),
                  child: Text(
                    'A mod is a folder in ~/.config/pocketdevdesk/mods on the machine. '
                    'Nothing runs until you turn it on here.',
                    style: TextStyle(color: Tk.muted, fontSize: 12),
                  ),
                ),
              ],
            ),
    );
  }
}

class _MachineMods extends StatefulWidget {
  const _MachineMods({
    required this.controller,
    required this.id,
    required this.name,
  });

  final ModsController controller;
  final String id;
  final String name;

  @override
  State<_MachineMods> createState() => _MachineModsState();
}

class _MachineModsState extends State<_MachineMods> {
  late Future<List<ModInfo>> _mods = widget.controller.list(widget.id);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => FutureBuilder(
        future: _mods,
        builder: (context, snap) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s24, Tk.s16, Tk.s4),
              child: Text(
                widget.name,
                style: TextStyle(
                  color: Tk.muted,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (snap.hasError)
              ListTile(
                title: Text(
                  "Couldn't list its mods: ${snap.error}",
                  style: TextStyle(color: Tk.danger),
                ),
                trailing: TextButton(
                  onPressed: () =>
                      setState(() => _mods = widget.controller.list(widget.id)),
                  child: const Text('Try again'),
                ),
              )
            else if (!snap.hasData)
              const Padding(
                padding: EdgeInsets.all(Tk.s16),
                child: LinearProgressIndicator(),
              )
            else if (snap.data!.isEmpty)
              ListTile(
                title: Text('No mods', style: TextStyle(color: Tk.muted)),
              )
            else
              for (final m in snap.data!) ...[
                _tile(context, m),
                ..._settings(context, m),
              ],
            if (widget.controller.installer case final installer?)
              ListTile(
                key: Key('mods-add-${widget.id}'),
                leading: Icon(Icons.add, color: Tk.accent),
                title: const Text('Add mods'),
                subtitle: Text(
                  'From the gallery or a git URL',
                  style: TextStyle(color: Tk.muted, fontSize: 12),
                ),
                onTap: () => Navigator.of(context)
                    .push(
                      MaterialPageRoute<void>(
                        builder: (_) => GalleryPage(
                          controller: widget.controller,
                          installer: installer,
                          machineId: widget.id,
                          machineName: widget.name,
                        ),
                      ),
                    )
                    // What was installed or removed shows in the list.
                    .then((_) {
                      if (mounted) {
                        setState(
                          () => _mods = widget.controller.list(widget.id),
                        );
                      }
                    }),
              ),
          ],
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, ModInfo m) {
    final c = widget.controller;
    final on = c.isEnabled(widget.id, m.name, digest: m.digest);
    final broken = m.error != null;
    return ListTile(
      minTileHeight: 60,
      leading: Icon(modIcon(m.icon), color: broken ? Tk.muted : Tk.accent),
      title: Text(
        m.title,
        style: TextStyle(color: broken ? Tk.muted : Tk.text),
      ),
      subtitle: Text(
        broken
            ? m.error!
            : [if (m.version.isNotEmpty) m.version, m.name].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: broken ? Tk.danger : Tk.muted, fontSize: 12),
      ),
      trailing: Switch(
        key: Key('mod-${widget.id}-${m.name}'),
        value: on && !broken,
        onChanged: broken
            ? null
            : (v) => c.setEnabled(widget.id, m.name, v, digest: m.digest),
      ),
      onTap: on && !broken
          ? () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ModPage(
                  mods: c.backend,
                  machineId: widget.id,
                  machineName: widget.name,
                  mod: m,
                  options: c.options(widget.id, m.name),
                ),
              ),
            )
          : null,
    );
  }

  /// What the person can change about a mod that is on: where it shows, its options.
  List<Widget> _settings(BuildContext context, ModInfo m) {
    final c = widget.controller, id = widget.id;
    if (m.error != null || !c.isEnabled(id, m.name, digest: m.digest)) {
      return const [];
    }
    final values = c.options(id, m.name);
    Widget row(Widget child) => Padding(
      padding: const EdgeInsets.only(left: Tk.s24 + Tk.s16),
      child: child,
    );
    return [
      if (m.onHome)
        row(
          SwitchListTile(
            key: Key('mod-strip-$id-${m.name}'),
            dense: true,
            title: const Text('Line on the home screen'),
            value: c.showsStrip(id, m.name),
            onChanged: (v) async {
              await c.setShowsStrip(id, m.name, v);
              await c.refreshStrips(force: true);
            },
          ),
        ),
      if (m.hasTab)
        row(
          SwitchListTile(
            key: Key('mod-tab-$id-${m.name}'),
            dense: true,
            title: const Text('Button in the bottom bar'),
            subtitle: c.tab != null && !c.hasTab(id, m.name)
                ? Text(
                    'Replaces ${c.tab!.title}',
                    style: TextStyle(color: Tk.muted, fontSize: 12),
                  )
                : null,
            value: c.hasTab(id, m.name),
            onChanged: (v) => c.setTab(id, m, v),
          ),
        ),
      for (final o in m.options)
        row(switch (o.type) {
          ModOptionType.toggle => SwitchListTile(
            key: Key('mod-opt-$id-${m.name}-${o.key}'),
            dense: true,
            title: Text(o.label),
            value: (values[o.key] ?? o.defaultValue) == 'true',
            onChanged: (v) => c.setOption(id, m.name, o.key, '$v'),
          ),
          ModOptionType.choice => ListTile(
            key: Key('mod-opt-$id-${m.name}-${o.key}'),
            dense: true,
            title: Text(o.label),
            trailing: DropdownButton<String>(
              value: o.choices.contains(values[o.key] ?? o.defaultValue)
                  ? values[o.key] ?? o.defaultValue
                  : o.choices.first,
              underline: const SizedBox.shrink(),
              items: [
                for (final ch in o.choices)
                  DropdownMenuItem(value: ch, child: Text(ch)),
              ],
              onChanged: (v) {
                if (v != null) c.setOption(id, m.name, o.key, v);
              },
            ),
          ),
          ModOptionType.text => ListTile(
            key: Key('mod-opt-$id-${m.name}-${o.key}'),
            dense: true,
            title: Text(o.label),
            subtitle: Text(
              (values[o.key] ?? o.defaultValue).isEmpty
                  ? 'Not set'
                  : values[o.key] ?? o.defaultValue,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Tk.muted, fontSize: 12),
            ),
            trailing: const Icon(Icons.edit_outlined, size: 18),
            onTap: () async {
              final v = await _askText(
                context,
                o.label,
                values[o.key] ?? o.defaultValue,
              );
              if (v != null) await c.setOption(id, m.name, o.key, v);
            },
          ),
        }),
    ];
  }
}

/// One line of text for a mod option; null when the person cancels.
// The field's controller is left to the GC: disposing it at pop races the exit animation.
Future<String?> _askText(BuildContext context, String label, String now) {
  final field = TextEditingController(text: now);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(label),
      content: TextField(
        key: const Key('mod-opt-field'),
        controller: field,
        autofocus: true,
        maxLength: 200,
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(field.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
}
