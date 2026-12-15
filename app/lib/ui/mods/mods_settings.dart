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
              for (final m in snap.data!) _tile(context, m),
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
      leading: Icon(
        modIcon(m.icon),
        color: broken ? Tk.muted : Tk.accent,
      ),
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
                ),
              ),
            )
          : null,
    );
  }
}
