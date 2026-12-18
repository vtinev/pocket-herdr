import 'package:material_ui/material_ui.dart';

import '../../data/models/machine_profile.dart';
import '../../data/repositories/machines_repository.dart';
import '../../data/services/link.dart';
import '../ai/ai.dart';
import '../theme/tokens.dart';
import 'backend_icon.dart';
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
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                for (final m in machines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _MachineCard(
                      machine: m,
                      state: _stateText(links.data?[m.id]),
                      onTap: () => _open(context, m),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// One machine: its source's icon, its name, the address and the source under it, and
/// how its link is doing.
class _MachineCard extends StatelessWidget {
  const _MachineCard({
    required this.machine,
    required this.state,
    required this.onTap,
  });

  final MachineProfile machine;
  final String state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final b = machine.backend;
    final soft = TextStyle(color: Tk.textSoft, fontSize: 13);
    return Material(
      key: Key('machine-${machine.id}'),
      color: Tk.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Tk.radiusCard),
        side: BorderSide(color: Tk.line),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              SizedBox(width: 36, child: Center(child: BackendIcon(b))),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // The state beside the name, so the address below has the width.
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            machine.name,
                            style: TextStyle(color: Tk.text, fontSize: 16),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            state,
                            style: soft,
                            textAlign: TextAlign.end,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${machine.user}@${machine.host}:${machine.port}',
                      style: soft,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(b.label, style: soft),
                        if (b.experimental) const AiExperimentalPill(),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
