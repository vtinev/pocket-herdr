import 'package:material_ui/material_ui.dart';

import '../../data/models/machine_profile.dart';
import '../../data/repositories/machines_repository.dart';
import '../../data/services/link.dart';
import 'machine_form.dart';
import 'machine_form_view_model.dart';
import '../shell/toast.dart';

/// The form for a new machine, or for editing [machine].
Future<void> openMachineForm(
  BuildContext context,
  MachinesRepository repository, {
  Toasts? toasts,
  MachineProfile? machine,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => MachineForm(
      viewModel: MachineFormViewModel(
        repository: repository,
        editing: machine,
        toasts: toasts,
      ),
    ),
  ),
);

/// The saved machines and how each link is doing. Tap one to edit, add with the button.
class MachinesScreen extends StatelessWidget {
  const MachinesScreen({super.key, required this.repository, this.toasts});

  final MachinesRepository repository;
  final Toasts? toasts;

  Future<void> _open(BuildContext context, [MachineProfile? machine]) =>
      openMachineForm(context, repository, toasts: toasts, machine: machine);

  static String _stateText(LinkState? s) => switch (s) {
    LinkState.ready => 'Connected',
    LinkState.connecting => 'Connecting…',
    LinkState.attention => 'Needs your attention',
    LinkState.closed => 'Not connected',
    null => 'Not connected',
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Machines')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('add-machine'),
        onPressed: () => _open(context),
        icon: const Icon(Icons.add),
        label: const Text('Add a machine'),
      ),
      body: StreamBuilder<void>(
        stream: repository.changes,
        builder: (context, _) => StreamBuilder<Map<String, LinkState>>(
          stream: repository.links,
          initialData: repository.linkStates,
          builder: (context, links) {
            final machines = repository.machines;
            if (machines.isEmpty) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No machines yet. Add the first one to see its agents here.',
                    textAlign: TextAlign.center,
                  ),
                ),
              );
            }
            return ListView(
              children: [
                for (final m in machines)
                  ListTile(
                    title: Text(m.name),
                    subtitle: Text('${m.user}@${m.host}:${m.port}'),
                    trailing: Text(_stateText(links.data?[m.id])),
                    onTap: () => _open(context, m),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
