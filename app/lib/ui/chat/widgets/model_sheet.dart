import 'package:material_ui/material_ui.dart';

import '../../../data/wire/agent.dart';
import '../../../data/models/model_choice.dart';
import '../../theme/tokens.dart';
import '../chat_view_model.dart';

/// The agent's models, as its own picker offers them; a tap switches, for this session
/// only. The sheet stays open on a failure and says why; it closes once switched.
Future<void> showModelSheet(BuildContext context, ChatViewModel vm) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Tk.sheet,
      showDragHandle: true,
      builder: (_) => _ModelSheet(vm: vm),
    );

class _ModelSheet extends StatefulWidget {
  const _ModelSheet({required this.vm});

  final ChatViewModel vm;

  @override
  State<_ModelSheet> createState() => _ModelSheetState();
}

class _ModelSheetState extends State<_ModelSheet> {
  late Future<List<ModelChoice>> _models = widget.vm.models();

  /// The row being switched to, while it is.
  String? _switching;
  String? _failure;

  bool _isCurrent(ModelChoice m) {
    final model = widget.vm.state.model;
    return m.current ||
        m.label == widget.vm.shownModel ||
        // OpenCode's log names the model without its provider.
        (model != null && m.id.endsWith('/$model'));
  }

  Future<void> _pick(ModelChoice m) async {
    setState(() {
      _switching = m.id;
      _failure = null;
    });
    try {
      await widget.vm.setModel(m);
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _switching = null;
        _failure = "Not switched: ${ChatViewModel.reasonOf(e)}";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Model',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: Tk.s4),
                  Text(
                    // agy has no session-only pick: its picker saves the default.
                    widget.vm.agent.kind == AgentKind.agy
                        ? 'Also becomes agy\'s default for new sessions.'
                        : 'For this session only.',
                    style: TextStyle(color: Tk.muted, fontSize: 13),
                  ),
                  if (_failure case final f?) ...[
                    const SizedBox(height: Tk.s8),
                    Text(
                      f,
                      key: const Key('model-failure'),
                      style: TextStyle(color: Tk.danger, fontSize: 13),
                    ),
                  ],
                ],
              ),
            ),
            Flexible(
              child: FutureBuilder<List<ModelChoice>>(
                future: _models,
                builder: (context, snap) {
                  if (snap.hasError) {
                    return Padding(
                      padding: const EdgeInsets.all(Tk.s16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "Couldn't list its models: "
                            '${ChatViewModel.reasonOf(snap.error!)}',
                            key: const Key('models-error'),
                            style: TextStyle(color: Tk.muted),
                          ),
                          const SizedBox(height: Tk.s8),
                          TextButton(
                            onPressed: () => setState(() {
                              _models = widget.vm.models();
                            }),
                            child: const Text('Try again'),
                          ),
                        ],
                      ),
                    );
                  }
                  final models = snap.data;
                  if (models == null) {
                    return Padding(
                      padding: const EdgeInsets.all(Tk.s16),
                      child: Row(
                        children: [
                          const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: Tk.s12),
                          Text(
                            'Reading its models…',
                            style: TextStyle(color: Tk.muted),
                          ),
                        ],
                      ),
                    );
                  }
                  return ListView(
                    shrinkWrap: true,
                    children: [
                      for (final m in models)
                        ListTile(
                          key: Key('model-${m.id}'),
                          enabled: _switching == null,
                          title: Text(m.label),
                          subtitle: m.note.isEmpty
                              ? null
                              : Text(
                                  m.note,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: Tk.muted),
                                ),
                          trailing: _switching == m.id
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : _isCurrent(m)
                              ? Icon(Icons.check, color: Tk.accent)
                              : null,
                          onTap: _isCurrent(m) ? null : () => _pick(m),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
