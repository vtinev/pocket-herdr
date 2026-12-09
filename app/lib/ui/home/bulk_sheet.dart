import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../theme/tokens.dart';
import 'home_view_model.dart';

/// Opens the confirm sheet for allowing every waiting agent at once. It follows the live
/// list: an agent answered at the desk leaves it. Nothing is sent until Confirm.
Future<void> showBulkSheet(BuildContext context, HomeViewModel viewModel) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => _BulkSheet(
      viewModel: viewModel,
      close: () => Navigator.of(sheet).pop(),
    ),
  );
}

class _BulkSheet extends StatefulWidget {
  const _BulkSheet({required this.viewModel, required this.close});
  final HomeViewModel viewModel;
  final VoidCallback close;

  @override
  State<_BulkSheet> createState() => _BulkSheetState();
}

class _BulkSheetState extends State<_BulkSheet> {
  bool _sending = false;

  Future<void> _confirm(List<MachineAgent> items) async {
    setState(() => _sending = true);
    final vm = widget.viewModel;
    final result = await vm.allowAll(items);
    widget.close();
    vm.toasts.show(result.summary);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListenableBuilder(
        listenable: widget.viewModel,
        builder: (context, _) {
          final allowable = widget.viewModel.bulkAllowable;
          final held = widget.viewModel.bulkHeld;
          final n = allowable.length;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Tk.s16,
                  Tk.s16,
                  Tk.s16,
                  Tk.s8,
                ),
                child: Text(
                  'Allow these commands',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                  ),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(horizontal: Tk.s16),
                  children: [
                    for (final a in allowable)
                      _Row(
                        item: a,
                        key: ValueKey('${a.machineId}/${a.agent.terminal}'),
                      ),
                    for (final a in held)
                      Opacity(
                        opacity: 0.5,
                        child: _Row(
                          item: a,
                          note: 'Needs a hold, answer it on its own',
                          key: ValueKey('${a.machineId}/${a.agent.terminal}'),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(Tk.s16),
                child: FilledButton(
                  onPressed: n == 0 || _sending
                      ? null
                      : () => _confirm(allowable),
                  child: Text('Allow $n'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.item, this.note});
  final MachineAgent item;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final ask = item.agent.ask;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Tk.s8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item.agent.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(
            item.machineName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: Tk.muted, fontSize: 12),
          ),
          if (ask?.command case final command?)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 96),
              child: SingleChildScrollView(
                child: Text(
                  command,
                  style: TextStyle(
                    fontFamily: Tk.fontMono,
                    fontSize: 13,
                    color: Tk.text,
                  ),
                ),
              ),
            ),
          if (note != null)
            Text(note!, style: TextStyle(color: Tk.muted, fontSize: 12)),
        ],
      ),
    );
  }
}
