import 'package:material_ui/material_ui.dart';

import '../../data/repositories/files_repository.dart';
import '../../data/services/incoming_share.dart';
import '../../data/wire/agent.dart';
import '../../data/wire/launch.dart';
import '../files/files_screen.dart';
import '../shell/provider_logo.dart';
import '../theme/tokens.dart';
import 'new_agent_view_model.dart';

/// Start an agent: where (machine and folder), which agent, and what to say first.
class NewAgentScreen extends StatefulWidget {
  const NewAgentScreen({
    super.key,
    required this.viewModel,
    required this.onStarted,
    this.files,
    this.share,
  });

  final NewAgentViewModel viewModel;
  final void Function(StartedAgent) onStarted;
  final FilesBackend? files;

  /// Something shared from another app, waiting for the new chat's composer.
  final ShareReceipt? share;

  static const noTerminalForShare =
      'A terminal has no chat for what you shared';

  /// The line under the form saying a share waits in the new chat.
  static String shareLine(ShareReceipt r) {
    final n = r.items.length;
    final files = n == 0 ? null : (n == 1 ? '1 file' : '$n files');
    final text = r.text.trim().isEmpty ? null : 'text';
    final what = [?files, ?text].join(' and ');
    return 'Shared: $what - it waits in the new chat';
  }

  @override
  State<NewAgentScreen> createState() => _NewAgentScreenState();
}

class _NewAgentScreenState extends State<NewAgentScreen> {
  NewAgentViewModel get vm => widget.viewModel;

  @override
  void initState() {
    super.initState();
    vm.load();
  }

  Future<void> _browse() async {
    final files = widget.files;
    final id = vm.machineId;
    if (files == null || id == null) return;
    final nav = Navigator.of(context);
    await nav.push<void>(
      MaterialPageRoute(
        builder: (_) => FilesScreen(
          files: files,
          machineId: id,
          machineName: vm.machineName,
          path: vm.folder ?? '~',
          // Every folder opened on the way is its own page: pop back to this one.
          onPick: (p) {
            vm.folder = p;
            nav.popUntil(ModalRoute.withName(_route));
          },
        ),
      ),
    );
  }

  static const _route = '/new-agent';

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) {
        final kinds = vm.kinds;
        return Scaffold(
          appBar: AppBar(title: const Text('New agent')),
          // A bottom bar does not move for the keyboard by itself: lift it, so Start
          // stays reachable while the first message is typed.
          bottomNavigationBar: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(Tk.s12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (vm.startOff case final why?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Tk.s8),
                        child: Text(
                          why,
                          key: const Key('start-off'),
                          style: TextStyle(color: Tk.muted),
                        ),
                      )
                    else if (vm.summary case final s?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Tk.s8),
                        child: Text(
                          s,
                          key: const Key('start-summary'),
                          style: TextStyle(color: Tk.textSoft),
                        ),
                      ),
                    if (vm.via == LaunchVia.ovcharStopped)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Tk.s8),
                        child: OutlinedButton(
                          key: const Key('start-ovchar'),
                          onPressed: vm.startingOvchar ? null : vm.startOvchar,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(Tk.minTouch),
                          ),
                          child: Text(
                            vm.startingOvchar
                                ? 'Starting Ovchar…'
                                : 'Start Ovchar',
                          ),
                        ),
                      ),
                    FilledButton(
                      key: const Key('start-agent'),
                      onPressed: vm.canStart
                          ? () async {
                              final s = await vm.start();
                              if (s != null) widget.onStarted(s);
                            }
                          : null,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(Tk.minTouch + 4),
                      ),
                      child: Text(vm.starting ? 'Starting…' : 'Start'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.symmetric(vertical: Tk.s8),
            children: [
              if (vm.machines.length > 1) ...[
                const _Label('Machine'),
                _Chips(
                  children: [
                    for (final (id, name) in vm.machines)
                      ChoiceChip(
                        label: Text(name),
                        selected: vm.machineId == id,
                        onSelected: (_) => vm.pickMachine(id),
                      ),
                  ],
                ),
              ],
              const _Label('Folder'),
              for (final f in {...vm.recentFolders, ?vm.folder})
                _FolderTile(
                  path: f,
                  selected: vm.folder == f,
                  onTap: () => vm.folder = f,
                ),
              if (widget.files != null)
                ListTile(
                  leading: const Icon(Icons.folder_open_outlined),
                  title: const Text('Browse…'),
                  onTap: _browse,
                ),
              const _Label('Agent'),
              if (vm.kindsError != null)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: Tk.s16),
                  child: Text(
                    "Couldn't ask the machine which agents it has.",
                    style: TextStyle(color: Tk.attention),
                  ),
                )
              else if (kinds == null)
                const Padding(
                  padding: EdgeInsets.all(Tk.s16),
                  child: LinearProgressIndicator(),
                )
              else
                _Chips(
                  children: [
                    for (final a in kinds.agents)
                      ChoiceChip(
                        key: Key('agent-${a.kind}'),
                        // Selection shows as the fill: a tick would replace the logo.
                        showCheckmark: false,
                        avatar: ExcludeSemantics(
                          child: ProviderLogo(
                            AgentKind.parse(a.kind),
                            size: 16,
                          ),
                        ),
                        label: Text(a.label),
                        selected: vm.choice == LaunchChoice.agent(a.kind),
                        onSelected: (_) =>
                            vm.choice = LaunchChoice.agent(a.kind),
                      ),
                    for (final t in vm.templates)
                      ChoiceChip(
                        showCheckmark: false,
                        avatar: const Icon(Icons.bookmark_outline, size: 16),
                        label: Text(t.name),
                        tooltip: t.description,
                        selected: vm.choice == LaunchChoice.template(t.name),
                        onSelected: (_) =>
                            vm.choice = LaunchChoice.template(t.name),
                      ),
                    // Always there: the machine's own shell needs nothing installed.
                    ChoiceChip(
                      showCheckmark: false,
                      avatar: const Icon(Icons.terminal, size: 16),
                      label: const Text('Terminal'),
                      selected: vm.choice == const LaunchChoice.terminal(),
                      onSelected: widget.share != null
                          ? null
                          : (_) => vm.choice = const LaunchChoice.terminal(),
                    ),
                  ],
                ),
              if (kinds != null && widget.share != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, 0),
                  child: Text(
                    NewAgentScreen.noTerminalForShare,
                    style: TextStyle(color: Tk.muted, fontSize: 12),
                  ),
                ),
              if (kinds != null && kinds.agents.isEmpty && vm.templates.isEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, 0),
                  child: Text(
                    'No known agents are installed there.',
                    style: TextStyle(color: Tk.muted),
                  ),
                ),
              if (vm.takesMessage) ...[
                const _Label('First message'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Tk.s16),
                  child: TextField(
                    key: const Key('first-message'),
                    minLines: 2,
                    maxLines: 6,
                    onChanged: (v) => vm.message = v,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      hintText: 'Optional. Sent once the agent is ready.',
                    ),
                  ),
                ),
              ],
              if (widget.share case final r?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s16, Tk.s16, 0),
                  child: Text(
                    NewAgentScreen.shareLine(r),
                    key: const Key('new-agent-share'),
                    style: TextStyle(color: Tk.muted),
                  ),
                ),
              if (vm.error != null)
                Padding(
                  padding: const EdgeInsets.all(Tk.s16),
                  child: Text(vm.error!, style: TextStyle(color: Tk.danger)),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The route name New agent is pushed with, so a folder picked deep in Browse returns.
const newAgentRoute = _NewAgentScreenState._route;

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s16, Tk.s16, Tk.s8),
    child: Text(
      text,
      style: TextStyle(
        color: Tk.muted,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _Chips extends StatelessWidget {
  const _Chips({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Tk.s16),
    child: Wrap(spacing: Tk.s8, runSpacing: Tk.s8, children: children),
  );
}

class _FolderTile extends StatelessWidget {
  const _FolderTile({
    required this.path,
    required this.selected,
    required this.onTap,
  });

  final String path;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = path.split('/').where((p) => p.isNotEmpty).lastOrNull ?? path;
    return ListTile(
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_off,
        color: selected ? Tk.accent : Tk.muted,
      ),
      title: Text(name),
      subtitle: Text(
        path,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: Tk.muted, fontSize: 12),
      ),
      onTap: onTap,
    );
  }
}
