import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../theme/tokens.dart';
import 'agent_card.dart';
import 'home_view_model.dart';

/// Every agent on every machine, in one list.
class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.viewModel,
    required this.onOpen,
    this.onNew,
    this.top,
    this.clock = DateTime.now,
  });

  final HomeViewModel viewModel;
  final void Function(MachineAgent) onOpen;

  /// Opens New agent; no + without it.
  final VoidCallback? onNew;

  /// Under the sort switch: the mods' home strips.
  final Widget? top;
  final DateTime Function() clock;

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
                                child: Text(
                                  '${s.title} · ${s.count}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Tk.muted,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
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
