import '../../data/wire/agent.dart';

import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/repositories/project_info_repository.dart';
import '../projects/project_logo.dart';
import '../theme/tokens.dart';
import 'agent_card.dart';
import 'bulk_sheet.dart';
import 'terminal_row.dart';
import 'home_view_model.dart';

/// Every agent on every machine, in one list.
class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.viewModel,
    required this.onOpen,
    this.onHold,
    this.onOpenScreen,
    this.onNew,
    this.top,
    this.info,
    this.clock = DateTime.now,
  });

  final HomeViewModel viewModel;
  final void Function(MachineAgent) onOpen;

  /// A long press on a card: its actions (pin, summarize, delete).
  final void Function(MachineAgent)? onHold;

  /// Opens an agent's terminal screen, for a prompt the phone cannot read.
  final void Function(MachineAgent)? onOpenScreen;

  /// Opens New agent; no + without it.
  final VoidCallback? onNew;

  /// Under the sort switch: the mods' home strips.
  final Widget? top;

  /// Logos and branches in the project headers.
  final ProjectInfoBackend? info;
  final DateTime Function() clock;

  Widget _header(BuildContext context, HomeSection s) {
    final title = Text(
      '${s.title} · ${s.count}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: Tk.muted, fontWeight: FontWeight.w600),
    );
    final bulk = viewModel.bulkAllowable.length;
    if (viewModel.sortMode == SortMode.needsYou &&
        s.title == 'Needs you' &&
        bulk >= 2) {
      return Row(
        children: [
          Expanded(child: title),
          TextButton(
            onPressed: () => showBulkSheet(context, viewModel),
            child: Text('Allow all ($bulk)'),
          ),
        ],
      );
    }
    if (viewModel.sortMode != SortMode.projects || s.items.isEmpty) {
      return title;
    }
    // The logo and branch come from the project's own folder: one whose name is the
    // group's. A workspace's agent may work in another project's folder.
    String folderOf(MachineAgent a) =>
        (a.agent.projectRoot ?? a.agent.cwd).replaceAll(RegExp(r'/+$'), '');
    final own = s.items.where(
      (a) => folderOf(a).isNotEmpty && folderOf(a).split('/').last == s.title,
    );
    // Same-named folders on two machines (or in two places) have their own logos
    // and branches: the header shows neither rather than one of them.
    final places = {for (final a in own) (a.machineId, folderOf(a))};
    if (places.length != 1) {
      return Row(
        children: [
          ProjectLogo(info: null, name: s.title, size: 24),
          const SizedBox(width: Tk.s8),
          Flexible(child: title),
        ],
      );
    }
    return ProjectInfoBuilder(
      backend: info,
      machineId: own.first.machineId,
      path: folderOf(own.first),
      builder: (context, info) {
        final branch = info?.branchLabel;
        return Row(
          children: [
            ProjectLogo(info: info, name: s.title, size: 24),
            const SizedBox(width: Tk.s8),
            Flexible(child: title),
            if (branch != null) ...[
              const SizedBox(width: Tk.s8),
              Text(branch, style: TextStyle(color: Tk.muted, fontSize: 12)),
            ],
          ],
        );
      },
    );
  }

  /// One quiet line with a count that opens and closes what is under it.
  Widget _fold(Key key, String label, bool open, ValueChanged<bool> set) =>
      SliverToBoxAdapter(
        child: InkWell(
          key: key,
          onTap: () => set(!open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s16, Tk.s16, Tk.s8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Tk.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Icon(
                  open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                  color: Tk.muted,
                ),
              ],
            ),
          ),
        ),
      );

  /// Plain terminals: one quiet line with a count, collapsed; their rows when opened.
  List<Widget> _terminals() {
    final list = viewModel.terminals;
    final open = viewModel.terminalsOpen;
    return [
      _fold(
        const Key('terminals-header'),
        'Terminals · ${list.length}',
        open,
        (v) => viewModel.terminalsOpen = v,
      ),
      if (open)
        SliverList.builder(
          itemCount: list.length,
          itemBuilder: (context, i) => TerminalRow(
            key: ValueKey('${list[i].machineId}/${list[i].agent.terminal}'),
            item: list[i],
            onOpen: () => onOpen(list[i]),
          ),
        ),
    ];
  }

  /// Under Needs you, idle agents fold away while something else is listed.
  bool _folds(HomeSection s, List<HomeSection> all) =>
      viewModel.sortMode == SortMode.needsYou &&
      s.title == 'Idle' &&
      all.length > 1;

  Widget _cards(BuildContext context, HomeSection s, DateTime now) =>
      SliverList.separated(
        itemCount: s.items.length,
        separatorBuilder: (_, _) => const SizedBox(height: Tk.s8),
        // Keys follow their agent when a row above leaves, so a tap in progress survives.
        findItemIndexCallback: (key) {
          final i = s.items.indexWhere(
            (it) => ValueKey('${it.machineId}/${it.agent.terminal}') == key,
          );
          return i < 0 ? null : i;
        },
        itemBuilder: (context, i) {
          final item = s.items[i];
          if (item.agent.kind == AgentKind.shell) {
            return TerminalRow(
              key: ValueKey('${item.machineId}/${item.agent.terminal}'),
              item: item,
              onOpen: () => onOpen(item),
            );
          }
          return Padding(
            key: ValueKey('${item.machineId}/${item.agent.terminal}'),
            padding: const EdgeInsets.symmetric(horizontal: Tk.s16),
            child: AgentCard(
              item: item,
              now: now,
              onOpen: () => onOpen(item),
              onOpenScreen: onOpenScreen == null
                  ? null
                  : () => onOpenScreen!(item),
              info: info,
              ask: viewModel.askFor(item),
              answering: viewModel.isAnswering(item),
              refusal: viewModel.refusalFor(item),
              onAnswer: (choice) => viewModel.answer(item, choice),
              onAnswerMany: (ids) => viewModel.answerMany(item, ids),
              finished: viewModel.isFinished(item),
              pinned: viewModel.isPinned(item),
              onHold: onHold == null ? null : () => onHold!(item),
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final sections = viewModel.sections;
        final now = clock();
        return Scaffold(
          appBar: AppBar(title: const Text('Agents')),
          floatingActionButton: onNew == null
              ? null
              : FloatingActionButton(
                  // One FAB per screen is fine; tabs keep screens alive, so no hero.
                  heroTag: null,
                  tooltip: 'New agent',
                  onPressed: onNew,
                  child: const Icon(Icons.add_rounded),
                ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Tk.s16,
                  vertical: Tk.s8,
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<SortMode>(
                    showSelectedIcon: false,
                    segments: [
                      for (final m in SortMode.values)
                        ButtonSegment(
                          value: m,
                          label: Text(
                            m.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    selected: {viewModel.sortMode},
                    onSelectionChanged: (s) => viewModel.sortMode = s.first,
                  ),
                ),
              ),
              ?top,
              if (viewModel.ovcharDown case final down when down.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, 0),
                  child: Text(
                    "Ovchar isn't running on ${down.join(', ')}. "
                    'Start it from New agent.',
                    key: const Key('ovchar-down'),
                    style: TextStyle(color: Tk.attention),
                  ),
                ),
              Expanded(
                child: sections.isEmpty && viewModel.terminals.isEmpty
                    ? Center(
                        child: Padding(
                          padding: EdgeInsets.all(Tk.s24),
                          child: Text(
                            viewModel.ovcharDown.isEmpty
                                ? 'No agents yet. Add a machine, and start an agent on it, to see it here.'
                                : 'No agents here yet.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Tk.muted),
                          ),
                        ),
                      )
                    : CustomScrollView(
                        slivers: [
                          for (final s in sections)
                            if (_folds(s, sections)) ...[
                              _fold(
                                const Key('idle-header'),
                                'Idle · ${s.count}',
                                viewModel.idleOpen,
                                (v) => viewModel.idleOpen = v,
                              ),
                              if (viewModel.idleOpen) _cards(context, s, now),
                            ] else ...[
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    Tk.s16,
                                    Tk.s16,
                                    Tk.s16,
                                    Tk.s8,
                                  ),
                                  child: _header(context, s),
                                ),
                              ),
                              _cards(context, s, now),
                            ],
                          if (viewModel.terminals.isNotEmpty) ..._terminals(),
                          const SliverToBoxAdapter(child: SizedBox(height: 96)),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
