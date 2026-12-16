import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/services/ai_service.dart';
import '../../data/services/link.dart' show RpcException;
import '../../data/wire/agent.dart';
import '../chat/widgets/markdown_style.dart';
import '../ai/ai.dart';
import '../shell/hold_button.dart';
import '../shell/toast.dart';
import '../theme/tokens.dart';
import 'home_view_model.dart';

/// A held session: Pin, Summarize, Delete. Delete ends the agent, so it needs a hold.
Future<void> showSessionSheet(
  BuildContext context, {
  required MachineAgent item,
  required HomeViewModel home,
  required ChatBackend backend,
  required AiSettings ai,
  required Toasts toasts,
  AiService? aiService,
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: Tk.sheet,
  showDragHandle: true,
  builder: (sheet) {
    final a = item.agent;
    final model = ai.model;
    final canSummarize = model != null && !item.stale && a.hasChat;
    final canEnd = !item.stale && a.can('end');
    final shell = a.kind == AgentKind.shell;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s8),
            child: Text(
              a.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
            ),
          ),
          ListTile(
            key: const Key('session-pin'),
            leading: Icon(
              home.isPinned(item) ? Icons.push_pin : Icons.push_pin_outlined,
            ),
            title: Text(home.isPinned(item) ? 'Unpin' : 'Pin to the top'),
            onTap: () {
              Navigator.of(sheet).pop();
              home.togglePin(item);
            },
          ),
          if (!shell)
            ListTile(
              key: const Key('session-summarize'),
              enabled: canSummarize,
              leading: const Icon(Icons.notes),
              title: const Row(
                children: [
                  Text('Summarize'),
                  SizedBox(width: Tk.s8),
                  AiBadge(),
                  SizedBox(width: Tk.s8),
                  AiExperimentalPill(),
                ],
              ),
              subtitle: Text(switch ((model, item.stale, a.hasChat)) {
                (null, _, _) => 'Choose an AI model in Settings',
                (_, true, _) => 'Its machine is offline',
                (_, _, false) => 'It has no chat to read',
                (final m?, _, _) when m.onPhone || m.isCustomEndpoint => aiCost(
                  m,
                  custom: ai.customEndpoint,
                ),
                (final m?, _, _) => '${aiCost(m)}, on ${item.machineName}',
              }, style: TextStyle(color: Tk.muted, fontSize: 12)),
              onTap: () {
                Navigator.of(sheet).pop();
                _showSummary(
                  context,
                  item,
                  backend,
                  model!,
                  toasts,
                  aiService: aiService,
                );
              },
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, Tk.s16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HoldButton(
                  key: const Key('session-delete'),
                  label: shell ? 'End the terminal' : 'End and remove',
                  enabled: canEnd,
                  onFire: () async {
                    Navigator.of(sheet).pop();
                    try {
                      await backend.end(
                        item.machineId,
                        a.terminal,
                        runId: a.runId,
                      );
                      toasts.show('Ended ${a.title}');
                    } on Object {
                      toasts.show(
                        "Couldn't end it. Check the machine and try again.",
                      );
                    }
                  },
                ),
                if (!canEnd)
                  Padding(
                    padding: const EdgeInsets.only(top: Tk.s4),
                    child: Text(
                      item.stale
                          ? 'Its machine is offline'
                          : a.whyNot('end') ?? "It can't be ended from here",
                      style: TextStyle(color: Tk.muted, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  },
);

Future<void> _showSummary(
  BuildContext context,
  MachineAgent item,
  ChatBackend backend,
  AiModel model,
  Toasts toasts, {
  AiService? aiService,
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: Tk.sheet,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _Summary(
    item: item,
    backend: backend,
    model: model,
    toasts: toasts,
    aiService: aiService,
  ),
);

class _Summary extends StatefulWidget {
  const _Summary({
    required this.item,
    required this.backend,
    required this.model,
    required this.toasts,
    this.aiService,
  });

  final MachineAgent item;
  final ChatBackend backend;
  final AiModel model;
  final Toasts toasts;
  final AiService? aiService;

  @override
  State<_Summary> createState() => _SummaryState();
}

class _SummaryState extends State<_Summary> {
  String? _text;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _text = null;
      _error = null;
    });
    try {
      final svc = widget.aiService;
      final t = svc != null
          ? await svc.summarize(
              machineId: widget.item.machineId,
              terminal: widget.item.agent.terminal,
              model: widget.model,
            )
          : await widget.backend.summarize(
              widget.item.machineId,
              widget.item.agent.terminal,
              cli: widget.model.cli,
              model: widget.model.model,
            );
      if (mounted) setState(() => _text = t);
    } on RpcException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on StateError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Object {
      if (mounted) {
        setState(() => _error = 'the machine did not answer. Try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = _text, error = _error;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const AiBadge(),
                  const SizedBox(width: Tk.s8),
                  Expanded(
                    child: Text(
                      'Summary of ${widget.item.agent.title}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  const SizedBox(width: Tk.s8),
                  const AiExperimentalPill(),
                ],
              ),
              const SizedBox(height: Tk.s12),
              if (error != null) ...[
                Text(
                  "Couldn't summarize: $error",
                  style: TextStyle(color: Tk.danger),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    key: const Key('summary-retry'),
                    onPressed: _run,
                    child: const Text('Try again'),
                  ),
                ),
              ] else if (text == null) ...[
                Text(
                  widget.model.onPhone || widget.model.isCustomEndpoint
                      ? '${widget.model.label} is reading the session…'
                      : '${widget.model.label} is reading the session on '
                            '${widget.item.machineName}…',
                  style: TextStyle(color: Tk.muted),
                ),
                const SizedBox(height: Tk.s12),
                const LinearProgressIndicator(),
              ] else ...[
                ChatMarkdown(text, key: const Key('summary-text')),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: text));
                      widget.toasts.show('Copied');
                    },
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Copy'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
