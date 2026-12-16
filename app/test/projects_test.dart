import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/files/files_screen.dart';
import 'package:pocketdevdesk/ui/projects/projects_screen.dart';
import 'package:pocketdevdesk/ui/projects/projects_view_model.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/files_fakes.dart';
import 'support/home_fakes.dart';

final list = [
  onMachine('m1', agent('t1', cwd: '/w/app/lib', projectRoot: '/w/app')),
  onMachine('m1', agent('t2', cwd: '/w/app', phase: Phase.needsYou)),
  onMachine('m1', agent('t3', cwd: '/w/site')),
  onMachine('m2', agent('t4', cwd: '/w/app')),
];

void main() {
  test('projects_are_folders_agents_work_in_per_machine', () async {
    final vm = ProjectsViewModel(source: FakeSource(list))..start();
    await pumpEventQueue();
    final p = vm.projects;
    expect(
      [for (final x in p) '${x.machineId}:${x.path}:${x.agents.length}'],
      ['m1:/w/app:2', 'm1:/w/site:1', 'm2:/w/app:1'],
    );
    expect(p.first.needsYou, 1);
    expect(p.first.name, 'app');
    vm.dispose();
  });

  testWidgets('a_project_shows_its_agents_and_what_to_do_there', (
    tester,
  ) async {
    final vm = ProjectsViewModel(source: FakeSource(list))..start();
    String? filesAt;
    String? newAt;
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: ProjectsScreen(
          viewModel: vm,
          onOpenAgent: (_) {},
          onFiles: (p) => filesAt = '${p.machineId}:${p.path}',
          onNewAgent: (p) => newAt = '${p.machineId}:${p.path}',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('site'), findsOneWidget);
    await tester.tap(find.text('site'));
    await tester.pumpAndSettle();
    expect(find.text('Fix the thing'), findsOneWidget);
    await tester.tap(find.text('Files'));
    expect(filesAt, 'm1:/w/site');
    await tester.tap(find.text('New agent'));
    expect(newAt, 'm1:/w/site');
    vm.dispose();
  });

  ProjectsViewModel make(
    MemoryPrefs prefs, [
    List<MachineAgent> agents = const [],
    Set<String>? live,
  ]) => ProjectsViewModel(
    source: FakeSource([...agents]),
    prefs: prefs,
    machines: () => [('m1', 'Desk'), ('m2', 'Laptop')],
    liveMachines: live == null ? null : () => live,
  );

  test('an_opened_folder_stays_a_project_without_agents', () async {
    final vm = make(MemoryPrefs())..start();
    await vm.remember('m1', '/w/app');
    final p = vm.projects.single;
    expect(p.agents, isEmpty);
    expect(p.remembered, isTrue);
    expect(p.machineName, 'Desk');
    vm.dispose();
  });

  test('a_folder_with_agents_is_one_project_not_two', () async {
    final vm = make(MemoryPrefs(), list)..start();
    await pumpEventQueue();
    await vm.remember('m1', '/w/app/');
    await vm.remember('m1', '/w/site');
    expect(
      [for (final x in vm.projects) '${x.machineId}:${x.path}:${x.remembered}'],
      ['m1:/w/app:true', 'm1:/w/site:true', 'm2:/w/app:false'],
    );
    vm.dispose();
  });

  test('forgetting_removes_only_a_folder_without_agents', () async {
    final vm = make(MemoryPrefs(), list)..start();
    await pumpEventQueue();
    await vm.remember('m1', '/w/app');
    await vm.remember('m1', '/w/empty');
    expect(vm.projects.length, 4);
    await vm.forget('m1', '/w/empty');
    await vm.forget('m1', '/w/app');
    expect(
      [for (final x in vm.projects) '${x.path}:${x.remembered}'],
      ['/w/app:false', '/w/site:false', '/w/app:false'],
    );
    expect(vm.projects.first.agents.length, 2);
    vm.dispose();
  });

  test('empty_remembered_folders_sort_after_those_with_agents', () async {
    final vm = make(MemoryPrefs(), list)..start();
    await pumpEventQueue();
    await vm.remember('m1', '/a/first');
    final m1 = [
      for (final x in vm.projects)
        if (x.machineId == 'm1') x.path,
    ];
    expect(m1.last, '/a/first');
    vm.dispose();
  });

  test('remembered_folders_survive_a_restart', () async {
    final prefs = MemoryPrefs();
    final a = make(prefs)..start();
    await a.remember('m1', '/w/app');
    a.dispose();
    final b = make(prefs)..start();
    await b.load();
    expect([for (final x in b.projects) x.path], ['/w/app']);
    b.dispose();
  });

  test('remembered_folders_are_newest_first', () async {
    final prefs = MemoryPrefs();
    final a = make(prefs)..start();
    await a.remember('m1', '/w/one');
    await a.remember('m2', '/w/two');
    await a.remember('m1', '/w/three');
    // Opened again: back to the front, once.
    await a.remember('m1', '/w/one/');
    final order = [('m1', '/w/one'), ('m1', '/w/three'), ('m2', '/w/two')];
    expect(a.remembered, order);
    a.dispose();
    final b = make(prefs)..start();
    await b.load();
    expect(b.remembered, order, reason: 'the order survives a restart');
    b.dispose();
  });

  test('at_most_thirty_are_kept', () async {
    final prefs = MemoryPrefs();
    final vm = make(prefs)..start();
    for (var i = 0; i < 35; i++) {
      await vm.remember('m1', '/w/p$i');
    }
    expect(vm.projects.length, 30);
    final paths = [for (final x in vm.projects) x.path];
    expect(paths, contains('/w/p34'));
    expect(paths, isNot(contains('/w/p0')));
    vm.dispose();
  });

  testWidgets('open_folder_adds_the_picked_folder', (tester) async {
    final files = FakeFiles()..dirs['~'] = [];
    final vm = make(MemoryPrefs())..start();
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: ProjectsScreen(
          viewModel: vm,
          files: files,
          machines: () => [('m1', 'Desk'), ('m2', 'Laptop')],
          onOpenAgent: (_) {},
          onFiles: (_) {},
          onNewAgent: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open folder'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Laptop'));
    await tester.pumpAndSettle();
    final screen = tester.widget<FilesScreen>(find.byType(FilesScreen));
    expect(screen.machineId, 'm2');
    screen.onPick!('/w/new');
    await tester.pumpAndSettle();
    expect(find.byType(FilesScreen), findsNothing);
    expect(find.text('new'), findsOneWidget);
    expect(vm.projects.single.machineId, 'm2');
    vm.dispose();
  });

  testWidgets('open_folder_without_machines_says_what_to_do', (tester) async {
    final toasts = Toasts();
    final vm = make(MemoryPrefs())..start();
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: ProjectsScreen(
          viewModel: vm,
          files: FakeFiles(),
          machines: () => const [],
          toasts: toasts,
          onOpenAgent: (_) {},
          onFiles: (_) {},
          onNewAgent: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open folder'));
    await tester.pumpAndSettle();
    expect(toasts.message, 'Add a machine first, in the Machines tab.');
    expect(find.byType(FilesScreen), findsNothing);
    vm.dispose();
  });

  test('a_remembered_folder_without_agents_is_not_stale', () async {
    final vm = make(MemoryPrefs())..start();
    await vm.remember('m1', '/w/app');
    expect(vm.projects.single.stale, isFalse);
    vm.dispose();
  });

  test('remembered_folders_of_a_removed_machine_are_hidden', () async {
    final prefs = MemoryPrefs();
    final vm = make(prefs)..start();
    await vm.remember('m1', '/w/app');
    await vm.remember('gone', '/w/old');
    expect([for (final p in vm.projects) p.machineId], ['m1']);
    // Hidden, not forgotten: it comes back if the machine does.
    final again = make(prefs)..start();
    await again.load();
    expect([for (final p in again.projects) p.machineId], ['m1']);
    expect(await prefs.read('projects.opened'), contains('gone'));
    vm.dispose();
    again.dispose();
  });

  test('a_remembered_folder_on_an_offline_machine_is_stale', () async {
    final vm = make(MemoryPrefs(), const [], {'m2'})..start();
    await vm.remember('m1', '/w/app');
    await vm.remember('m2', '/w/site');
    final byMachine = {for (final p in vm.projects) p.machineId: p.stale};
    expect(byMachine, {'m1': true, 'm2': false});
    vm.dispose();
  });

  test('shells_are_not_projects', () async {
    final vm = ProjectsViewModel(
      source: FakeSource([
        onMachine('m1', agent('t1', cwd: '/w/app')),
        onMachine(
          'm1',
          agent('t2', cwd: '/w/app', kind: AgentKind.shell, hasChat: false),
        ),
        onMachine(
          'm1',
          agent(
            't3',
            cwd: '/w/only-shell',
            kind: AgentKind.shell,
            hasChat: false,
          ),
        ),
      ]),
    )..start();
    await pumpEventQueue();
    expect(
      [for (final x in vm.projects) '${x.path}:${x.agents.length}'],
      ['/w/app:1'],
    );
    vm.dispose();
  });
}
