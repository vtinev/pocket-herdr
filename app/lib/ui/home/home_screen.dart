import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/repositories/project_info_repository.dart';
import '../projects/project_logo.dart';
import '../theme/tokens.dart';
import 'agent_card.dart';
import 'bulk_sheet.dart';
import 'home_view_model.dart';

/// Every agent on every machine, in one list.
class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.viewModel,
    required this.onOpen,
    this.onNew,
    this.top,
    this.info,
    this.clock = DateTime.now,
  });

  final HomeViewModel viewModel;
  final void Function(MachineAgent) onOpen;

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
    final first = s.items.first;
    final root = (first.agent.projectRoot ?? first.agent.cwd).replaceAll(
      RegExp(r'/+$'),
      '',
    );
    if (root.isEmpty) return title;
    return ProjectInfoBuilder(
      backend: info,
      machineId: first.machineId,
      path: root,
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
              Expanded(
                child: sections.isEmpty
                    ? Center(
                        child: Padding(
                          padding: EdgeInsets.all(Tk.s24),
                          child: Text(
                            'No agents yet. Add a machine, and start an agent on it, to see it here.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Tk.muted),
                          ),
                        ),
                      )
                    : CustomScrollView(
                        slivers: [
                          for (final s in sections) ...[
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
                            SliverList.separated(
                              itemCount: s.items.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: Tk.s8),
                              itemBuilder: (context, i) {
                                final item = s.items[i];
                                return Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: Tk.s16,
                                  ),
                                  child: AgentCard(
                                    key: ValueKey(
                                      '${item.machineId}/${item.agent.terminal}',
                                    ),
                                    item: item,
                                    now: now,
                                    onOpen: () => onOpen(item),
                                    ask: viewModel.askFor(item),
                                    answering: viewModel.isAnswering(item),
                                    onAnswer: (choice) =>
                                        viewModel.answer(item, choice),
                                    onAnswerMany: (ids) =>
                                        viewModel.answerMany(item, ids),
                                  ),
                                );
                              },
                            ),
                          ],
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
