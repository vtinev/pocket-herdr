import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/ui/projects/projects_screen.dart';
import 'package:pocket_herdr/ui/projects/projects_view_model.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';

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
    await tester.tap(find.text('New agent here'));
    expect(newAt, 'm1:/w/site');
    vm.dispose();
  });
}
