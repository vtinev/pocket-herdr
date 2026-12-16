import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/services/ai_service.dart';
import '../../data/services/link.dart' show RpcException;
import '../../data/wire/project_context.dart';
import '../ai/ai.dart';
import '../chat/widgets/markdown_style.dart';
import '../shell/toast.dart';
import '../theme/tokens.dart';
import 'projects_view_model.dart';

const _starterQuestions = [
  'What does this project do?',
  'What changed recently?',
  'How is this project structured?',
];

/// Bottom sheet for asking a read-only question about a connected project.
Future<void> showProjectAskSheet(
  BuildContext context, {
  required Project project,
  required AiSettings ai,
  required AiService aiService,
  required Toasts toasts,
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: Tk.sheet,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _ProjectAskSheet(
    project: project,
    ai: ai,
    aiService: aiService,
    toasts: toasts,
  ),
);

class _ProjectAskSheet extends StatefulWidget {
  const _ProjectAskSheet({
    required this.project,
    required this.ai,
    required this.aiService,
    required this.toasts,
  });

  final Project project;
  final AiSettings ai;
  final AiService aiService;
  final Toasts toasts;

  @override
  State<_ProjectAskSheet> createState() => _ProjectAskSheetState();
}

class _ProjectAskSheetState extends State<_ProjectAskSheet> {
  final _controller = TextEditingController();
  bool _busy = false;
  String? _stage;
  ProjectAnswer? _answer;
  String? _error;
  bool _showSources = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _ask([String? override]) async {
    final model = widget.ai.model;
    if (model == null) {
      setState(() => _error = 'Choose an AI model in Settings › AI first.');
      return;
    }
    if (override != null) {
      _controller.text = override;
    }
    final q = _controller.text.trim();
    if (q.isEmpty || _busy) return;

    setState(() {
      _busy = true;
      _stage = 'Starting…';
      _error = null;
      _answer = null;
      _showSources = false;
    });
    try {
      final ans = await widget.aiService.askProject(
        machineId: widget.project.machineId,
        path: widget.project.path,
        query: q,
        model: model,
        onStage: (s) {
          if (mounted) setState(() => _stage = s);
        },
      );
      if (mounted) {
        setState(() {
          _busy = false;
          _answer = ans;
        });
      }
    } on RpcException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    } on StateError catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.ai.model;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const AiBadge(),
                    const SizedBox(width: Tk.s8),
                    Expanded(
                      child: Text(
                        'Ask about ${widget.project.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
                if (model != null)
                  Padding(
                    padding: const EdgeInsets.only(top: Tk.s4),
                    child: Text(
                      '${model.label} · ${aiCost(model, custom: widget.ai.customEndpoint)}',
                      style: TextStyle(color: Tk.muted, fontSize: 12),
                    ),
                  ),
                const SizedBox(height: Tk.s12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('project-ask-input'),
                        controller: _controller,
                        enabled: !_busy,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _ask(),
                        decoration: const InputDecoration(
                          hintText: 'Ask a question about this project…',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: Tk.s8),
                    IconButton.filled(
                      key: const Key('project-ask-send'),
                      onPressed: _busy ? null : () => _ask(),
                      icon: const Icon(Icons.arrow_upward_rounded),
                      tooltip: 'Ask',
                    ),
                  ],
                ),
                if (_answer == null && !_busy) ...[
                  const SizedBox(height: Tk.s8),
                  Wrap(
                    spacing: Tk.s8,
                    runSpacing: Tk.s4,
                    children: [
                      for (final q in _starterQuestions)
                        ActionChip(
                          label: Text(q, style: const TextStyle(fontSize: 12)),
                          onPressed: () => _ask(q),
                        ),
                    ],
                  ),
                ],
                if (_busy) ...[
                  const SizedBox(height: Tk.s16),
                  Text(
                    _stage ?? 'Working…',
                    style: TextStyle(color: Tk.muted, fontSize: 13),
                  ),
                  const SizedBox(height: Tk.s8),
                  const LinearProgressIndicator(),
                ],
                if (_error case final err?) ...[
                  const SizedBox(height: Tk.s12),
                  Text(
                    "Couldn't answer: $err",
                    key: const Key('project-ask-error'),
                    style: TextStyle(color: Tk.danger),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      key: const Key('project-ask-retry'),
                      onPressed: () => _ask(),
                      child: const Text('Try again'),
                    ),
                  ),
                ],
                if (_answer case final ans?) ...[
                  const SizedBox(height: Tk.s16),
                  ChatMarkdown(ans.text, key: const Key('project-ask-answer')),
                  const SizedBox(height: Tk.s8),
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: ans.text));
                          widget.toasts.show('Copied');
                        },
                        icon: const Icon(Icons.copy, size: 18),
                        label: const Text('Copy'),
                      ),
                      if (ans.sources.isNotEmpty)
                        TextButton.icon(
                          key: const Key('project-ask-sources-toggle'),
                          onPressed: () =>
                              setState(() => _showSources = !_showSources),
                          icon: Icon(
                            _showSources
                                ? Icons.expand_less
                                : Icons.expand_more,
                            size: 18,
                          ),
                          label: Text('Sources (${ans.sources.length})'),
                        ),
                    ],
                  ),
                  if (_showSources && ans.sources.isNotEmpty)
                    Container(
                      key: const Key('project-ask-sources'),
                      padding: const EdgeInsets.all(Tk.s12),
                      decoration: BoxDecoration(
                        color: Tk.raised,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        ans.sources.join('\n'),
                        style: TextStyle(
                          color: Tk.muted,
                          fontSize: 12,
                          fontFamily: 'JetBrains Mono',
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
