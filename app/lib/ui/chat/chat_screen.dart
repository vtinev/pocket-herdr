import 'package:material_ui/material_ui.dart';

import '../../data/wire/agent.dart';
import '../../data/wire/chat_event.dart';
import '../home/ask_card.dart';
import '../shell/provider_logo.dart';
import '../theme/tokens.dart';
import 'chat_view_model.dart';
import 'widgets/composer.dart';
import 'widgets/message_view.dart';
import 'widgets/plan_view.dart';
import 'widgets/screen_view.dart';
import 'widgets/subagent_row.dart';
import 'widgets/tool_row.dart';

String _project(Agent a) {
  final name = (a.projectRoot ?? a.cwd)
      .replaceAll(RegExp(r'/+$'), '')
      .split('/')
      .last;
  return name.isEmpty ? '/' : name;
}

/// One agent's native chat, or its terminal screen when there is no chat view for it.
class ChatScreen extends StatelessWidget {
  const ChatScreen({super.key, required this.viewModel});

  final ChatViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final vm = viewModel;
        final a = vm.agent;
        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                ProviderLogo(a.kind, size: 16, color: Tk.muted),
                const SizedBox(width: Tk.s8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        a.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${_project(a)} · ${vm.item.machineName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: Tk.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              if (a.hasChat)
                PopupMenuButton<String>(
                  onSelected: (_) => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => _TerminalPage(viewModel: vm),
                    ),
                  ),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'terminal', child: Text('Terminal')),
                  ],
                ),
            ],
          ),
          body: a.hasChat
              ? _Chat(viewModel: vm)
              : ScreenView(
                  read: () => vm.backend.readScreen(vm.machineId, vm.terminal),
                  note: 'No chat view for this agent yet',
                ),
        );
      },
    );
  }
}

class _TerminalPage extends StatelessWidget {
  const _TerminalPage({required this.viewModel});

  final ChatViewModel viewModel;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Terminal')),
    body: ScreenView(
      read: () =>
          viewModel.backend.readScreen(viewModel.machineId, viewModel.terminal),
    ),
  );
}

class _Chat extends StatelessWidget {
  const _Chat({required this.viewModel});

  final ChatViewModel viewModel;

  Widget _event(ChatEvent e) => switch (e) {
    ChatMessage() => MessageView(message: e),
    ChatThinking() => ThinkingView(thinking: e),
    ChatTool() => ToolRow(tool: e),
    ChatPlan() => PlanView(plan: e),
    ChatSubagent() => SubagentRow(subagent: e),
  };

  @override
  Widget build(BuildContext context) {
    final vm = viewModel;
    final events = vm.state.events.reversed.toList();
    final ask = vm.pinnedAsk;
    return Column(
      children: [
        if (vm.error != null)
          Container(
            width: double.infinity,
            color: Tk.surface,
            padding: const EdgeInsets.symmetric(
              horizontal: Tk.s16,
              vertical: Tk.s4,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    "Couldn't open this chat: ${vm.errorText}",
                    style: const TextStyle(color: Tk.danger, fontSize: 13),
                  ),
                ),
                TextButton(
                  onPressed: vm.reopen,
                  child: const Text('Try again'),
                ),
              ],
            ),
          )
        else if (vm.state.stale)
          Container(
            width: double.infinity,
            color: Tk.surface,
            padding: const EdgeInsets.symmetric(
              horizontal: Tk.s16,
              vertical: Tk.s8,
            ),
            child: Text(
              vm.item.offlineReason == null
                  ? 'Connecting…'
                  : 'Last seen from a saved copy · reconnecting',
              style: const TextStyle(color: Tk.attention, fontSize: 13),
            ),
          ),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.metrics.extentAfter < 300) vm.loadOlder();
              return false;
            },
            child: ListView.builder(
              reverse: true,
              padding: const EdgeInsets.symmetric(
                horizontal: Tk.s16,
                vertical: Tk.s8,
              ),
              itemCount: events.length + (vm.loadingOlder ? 1 : 0),
              itemBuilder: (context, i) {
                if (i == events.length) {
                  return const Padding(
                    padding: EdgeInsets.all(Tk.s12),
                    child: Center(
                      child: Text(
                        'Loading older…',
                        style: TextStyle(color: Tk.muted),
                      ),
                    ),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: Tk.s4),
                  child: _event(events[i]),
                );
              },
            ),
          ),
        ),
        if (ask != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Tk.s12),
            child: AskCard(
              key: ValueKey('ask/${ask.id}'),
              ask: ask,
              enabled: !vm.item.stale && !vm.answering,
              onChoose: vm.answer,
            ),
          ),
        Composer(
          draft: () => vm.draft,
          listenable: vm,
          onChanged: (v) => vm.draft = v,
          onSend: vm.send,
          onStop: vm.stop,
          canStop: vm.canStop,
          sending: vm.sending,
        ),
      ],
    );
  }
}
