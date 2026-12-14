import 'dart:async';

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
    // A drag would dismiss it while answers are in flight; back and the scrim respect PopScope.
    enableDrag: false,
    builder: (sheet) =>
        BulkSheet(viewModel: viewModel, close: () => Navigator.of(sheet).pop()),
  );
}

class BulkSheet extends StatefulWidget {
  /// Confirm stays disabled this long after the sheet opens and after the set of allowable
  /// agents changes: a thumb already moving must not approve a row it has not read.
  static const settle = Duration(milliseconds: 400);

  const BulkSheet({super.key, required this.viewModel, required this.close});
  final HomeViewModel viewModel;
  final VoidCallback close;

  @override
  State<BulkSheet> createState() => BulkSheetState();
}

class BulkSheetState extends State<BulkSheet> {
  bool _sending = false;
  bool _armed = false;
  Timer? _timer;
  late Set<String> _keys;

  /// What was confirmed: shown unchanged while the answers go, though each leaves the live list.
  List<MachineAgent> _frozen = const [];

  Set<String> _allowableKeys() => {
    for (final a in widget.viewModel.bulkAllowable)
      '${a.machineId}/${a.agent.terminal}/${a.agent.ask?.id}/${a.agent.runId}',
  };

  @override
  void initState() {
    super.initState();
    _keys = _allowableKeys();
    _rearm();
    widget.viewModel.addListener(_changed);
  }

  void _rearm() {
    _armed = false;
    _timer?.cancel();
    _timer = Timer(BulkSheet.settle, () {
      if (mounted) setState(() => _armed = true);
    });
  }

  void _changed() {
    final now = _allowableKeys();
    if (now.length == _keys.length && now.containsAll(_keys)) return;
    _keys = now;
    if (!_sending) setState(_rearm);
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.viewModel.removeListener(_changed);
    super.dispose();
  }

  Future<void> _confirm(List<MachineAgent> items) async {
    setState(() {
      _sending = true;
      _frozen = items;
    });
    final vm = widget.viewModel;
    final route = ModalRoute.of(context);
    final result = await vm.allowAll(items);
    if (mounted) {
      setState(() => _sending = false);
      // Only this sheet's own route: never whatever is on top by now. Covered by a dialog,
      // it is removed from underneath, so it is never left behind unable to close.
      if (route != null) {
        if (route.isCurrent) {
          widget.close();
        } else {
          Navigator.of(context).removeRoute(route);
        }
      }
    }
    vm.toasts.show(result.summary);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_sending,
      child: SafeArea(
        child: ListenableBuilder(
          listenable: widget.viewModel,
          builder: (context, _) {
            final allowable = _sending
                ? _frozen
                : widget.viewModel.bulkAllowable;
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
                            note: widget.viewModel.bulkNote(a),
                            key: ValueKey('${a.machineId}/${a.agent.terminal}'),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(Tk.s16),
                  child: FilledButton(
                    onPressed: n == 0 || _sending || !_armed
                        ? null
                        : () => _confirm(allowable),
                    child: Text('Allow $n'),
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
          if (ask != null)
            if (HomeViewModel.shown(ask) case final shown?)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 96),
                child: SingleChildScrollView(
                  child: Text(
                    shown,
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
