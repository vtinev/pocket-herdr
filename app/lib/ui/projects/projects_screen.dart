import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/repositories/files_repository.dart';
import '../../data/repositories/project_info_repository.dart';
import '../../data/services/ai_service.dart';
import '../ai/ai.dart';
import '../files/files_screen.dart';
import 'project_ask_sheet.dart';
import 'project_logo.dart';
import '../shell/toast.dart';
import '../../data/wire/agent.dart';
import '../../data/wire/project_info.dart';
import '../shell/provider_logo.dart';
import '../theme/tokens.dart';
import 'projects_view_model.dart';

/// The folders agents work in, per machine; a project shows its agents, its files and
/// a way to start another agent there.
class ProjectsScreen extends StatelessWidget {
  const ProjectsScreen({
    super.key,
    required this.viewModel,
    required this.onOpenAgent,
    required this.onFiles,
    required this.onNewAgent,
    this.files,
    this.machines,
    this.toasts,
    this.info,
    this.onAddMachine,
    this.ai,
    this.aiService,
  });

  final ProjectsViewModel viewModel;
  final void Function(MachineAgent) onOpenAgent;
  final void Function(Project) onFiles;
  final void Function(Project) onNewAgent;

  /// Logos and branches; plain initials without it.
  final ProjectInfoBackend? info;

  /// Where "Open folder" browses; without it the button is not shown.
  final FilesBackend? files;
  final List<(String, String)> Function()? machines;
  final Toasts? toasts;

  /// With no machine saved, Open folder adds one instead.
  final VoidCallback? onAddMachine;
  final AiSettings? ai;
  final AiService? aiService;

  Future<void> _openFolder(BuildContext context) async {
    final files = this.files;
    if (files == null) return;
    final all = machines?.call() ?? const [];
    if (all.isEmpty) {
      if (onAddMachine case final add?) return add();
      toasts?.show('Add a machine first, in the Machines tab.');
      return;
    }
    final nav = Navigator.of(context);
    var (id, name) = all.first;
    if (all.length > 1) {
      final picked = await showModalBottomSheet<(String, String)>(
        context: context,
        builder: (_) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final m in all)
                ListTile(
                  leading: const Icon(Icons.computer_outlined),
                  title: Text(m.$2),
                  onTap: () => Navigator.of(context).pop(m),
                ),
            ],
          ),
        ),
      );
      if (picked == null) return;
      (id, name) = picked;
    }
    await nav.push<void>(
      MaterialPageRoute(
        builder: (_) => FilesScreen(
          files: files,
          machineId: id,
          machineName: name,
          path: '~',
          onPick: (p) {
            unawaited(viewModel.remember(id, p));
            nav.popUntil((r) => r.isFirst);
          },
        ),
      ),
    );
  }

  Widget _openButton(BuildContext context) => Padding(
    padding: const EdgeInsets.all(Tk.s16),
    child: FilledButton.tonalIcon(
      onPressed: () => _openFolder(context),
      icon: const Icon(Icons.folder_open_outlined),
      label: const Text('Open folder'),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final projects = viewModel.projects;
        final canOpen = files != null;
        final machines = projects.map((p) => p.machineId).toSet().length;
        return Scaffold(
          appBar: AppBar(title: const Text('Projects')),
          body: projects.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Projects show up here once an agent works in one.',
                        style: TextStyle(color: Tk.muted),
                      ),
                      if (canOpen) _openButton(context),
                    ],
                  ),
                )
              : ListView.builder(
                  itemCount: projects.length + (canOpen ? 1 : 0),
                  itemBuilder: (context, k) {
                    if (canOpen && k == 0) return _openButton(context);
                    final i = k - (canOpen ? 1 : 0);
                    final p = projects[i];
                    final header =
                        machines > 1 &&
                        (i == 0 || projects[i - 1].machineId != p.machineId);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (header)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              Tk.s16,
                              Tk.s16,
                              Tk.s16,
                              Tk.s4,
                            ),
                            child: Text(
                              p.machineName,
                              style: TextStyle(
                                color: Tk.muted,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        _ProjectTile(
                          project: p,
                          info: info,
                          onForget: p.remembered && p.agents.isEmpty
                              ? () => viewModel.forget(p.machineId, p.path)
                              : null,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => ProjectPage(
                                viewModel: viewModel,
                                info: info,
                                machineId: p.machineId,
                                path: p.path,
                                onOpenAgent: onOpenAgent,
                                onFiles: onFiles,
                                onNewAgent: onNewAgent,
                                ai: ai,
                                aiService: aiService,
                                toasts: toasts,
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
        );
      },
    );
  }
}

class _ProjectTile extends StatelessWidget {
  const _ProjectTile({
    required this.project,
    required this.onTap,
    this.info,
    this.onForget,
  });

  final Project project;
  final ProjectInfoBackend? info;
  final VoidCallback onTap;
  final VoidCallback? onForget;

  @override
  Widget build(BuildContext context) {
    final n = project.agents.length;
    return ProjectInfoBuilder(
      backend: info,
      machineId: project.machineId,
      path: project.path,
      builder: (context, info) => _tile(context, n, info),
    );
  }

  Widget _tile(BuildContext context, int n, ProjectInfo? info) {
    final branch = info?.branchLabel;
    return ListTile(
      minTileHeight: 60,
      leading: ProjectLogo(info: info, name: project.name, size: 24),
      title: Text(
        project.name,
        style: TextStyle(
          fontSize: 15,
          color: project.stale ? Tk.muted : Tk.text,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${project.path} · ${n == 0 ? 'No agents' : '$n agent${n == 1 ? '' : 's'}'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: Tk.muted, fontSize: 12),
          ),
          if (branch != null)
            Text(
              branch,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Tk.muted, fontSize: 12),
            ),
        ],
      ),
      trailing: project.needsYou > 0
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: Tk.attention,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '${project.needsYou}',
                style: TextStyle(
                  color: Tk.background,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          : null,
      onTap: onTap,
      onLongPress: onForget == null ? null : () => _forget(context),
    );
  }

  Future<void> _forget(BuildContext context) async {
    final yes = await showModalBottomSheet<bool>(
      context: context,
      builder: (_) => SafeArea(
        child: ListTile(
          leading: const Icon(Icons.delete_outline),
          title: const Text('Forget'),
          onTap: () => Navigator.of(context).pop(true),
        ),
      ),
    );
    if (yes ?? false) onForget!();
  }
}

/// One project, kept live from the view model so its agents stay current.
class ProjectPage extends StatelessWidget {
  const ProjectPage({
    super.key,
    required this.viewModel,
    this.info,
    required this.machineId,
    required this.path,
    required this.onOpenAgent,
    required this.onFiles,
    required this.onNewAgent,
    this.ai,
    this.aiService,
    this.toasts,
  });

  final ProjectsViewModel viewModel;
  final ProjectInfoBackend? info;
  final String machineId;
  final String path;
  final void Function(MachineAgent) onOpenAgent;
  final void Function(Project) onFiles;
  final void Function(Project) onNewAgent;
  final AiSettings? ai;
  final AiService? aiService;
  final Toasts? toasts;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final p =
            viewModel.projects
                .where((x) => x.machineId == machineId && x.path == path)
                .firstOrNull ??
            Project(
              machineId: machineId,
              machineName: '',
              path: path,
              agents: const [],
            );
        return ProjectInfoBuilder(
          backend: info,
          machineId: machineId,
          path: path,
          builder: (context, info) => _page(context, p, info),
        );
      },
    );
  }

  Widget _page(BuildContext context, Project p, ProjectInfo? info) {
    final branch = info?.branchLabel;
    final small = TextStyle(fontSize: 12, color: Tk.muted);
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            ProjectLogo(info: info, name: p.name, size: 40),
            const SizedBox(width: Tk.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Row(
                    children: [
                      if (p.machineName.isNotEmpty)
                        Text(p.machineName, style: small),
                      if (branch != null)
                        Text(
                          p.machineName.isEmpty ? branch : ' · $branch',
                          style: small,
                        ),
                      Flexible(
                        child: Text(
                          ' · ${p.path}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: small,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(Tk.s16),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => onFiles(p),
                    icon: const Icon(Icons.folder_outlined),
                    label: const Text('Files'),
                  ),
                ),
                const SizedBox(width: Tk.s12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => onNewAgent(p),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('New agent'),
                  ),
                ),
              ],
            ),
          ),
          if (ai case final aiSettings?)
            if (aiService case final svc?)
              ListenableBuilder(
                listenable: aiSettings,
                builder: (context, _) {
                  final model = aiSettings.model;
                  final canAsk = model != null && !p.stale;
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(
                      Tk.s16,
                      0,
                      Tk.s16,
                      Tk.s12,
                    ),
                    child: OutlinedButton.icon(
                      key: const Key('project-ask-button'),
                      onPressed: canAsk
                          ? () => showProjectAskSheet(
                              context,
                              project: p,
                              ai: aiSettings,
                              aiService: svc,
                              toasts: toasts ?? Toasts(),
                            )
                          : null,
                      icon: const AiBadge(size: 16),
                      label: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            !canAsk
                                ? (model == null
                                      ? 'Ask (choose AI model in Settings)'
                                      : 'Ask (machine offline)')
                                : 'Ask about project',
                          ),
                          const SizedBox(width: Tk.s8),
                          const AiExperimentalPill(),
                        ],
                      ),
                    ),
                  );
                },
              ),
          if (p.agents.isEmpty)
            Padding(
              padding: EdgeInsets.all(Tk.s16),
              child: Text(
                'No agents here right now.',
                style: TextStyle(color: Tk.muted),
              ),
            ),
          for (final a in p.agents)
            ListTile(
              minTileHeight: 56,
              leading: ProviderLogo(a.agent.kind, size: 18),
              title: Text(
                a.agent.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                _phase(a.agent.phase),
                style: TextStyle(
                  fontSize: 12,
                  color: a.agent.phase == Phase.needsYou
                      ? Tk.attention
                      : Tk.muted,
                ),
              ),
              onTap: () => onOpenAgent(a),
            ),
        ],
      ),
    );
  }

  static String _phase(Phase p) => switch (p) {
    Phase.needsYou => 'Needs you',
    Phase.working => 'Working',
    Phase.idle => 'Idle',
    _ => p.name[0].toUpperCase() + p.name.substring(1),
  };
}
