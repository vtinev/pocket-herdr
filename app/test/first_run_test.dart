import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/app.dart';
import 'package:pocketdevdesk/data/repositories/machines_repository.dart';
import 'package:pocketdevdesk/data/services/machine_store.dart';
import 'package:pocketdevdesk/ui/machines/machine_form.dart';

import 'support/chat_fakes.dart';
import 'support/fakes.dart';
import 'support/home_fakes.dart';
import 'support/memory_store.dart';

/// The real app with no machine saved, as on the first open.
Future<AppServices> _firstRun(WidgetTester tester) async {
  final services = AppServices(
    machines: MachinesRepository(
      store: MachineStore(MemorySecretStore()),
      linkFactory: FakeLink.new,
    ),
    cache: MemoryCache(),
    chatCache: MemoryChatCache(),
    prefs: MemoryPrefs(),
  );
  await tester.runAsync(services.start);
  await tester.pumpWidget(PocketDevDeskApp(services: services));
  await tester.pumpAndSettle();
  return services;
}

void main() {
  testWidgets('the_plus_adds_a_machine_when_there_is_none', (tester) async {
    await _firstRun(tester);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.byType(MachineForm), findsOneWidget);
  });

  testWidgets('open_folder_adds_a_machine_when_there_is_none', (tester) async {
    await _firstRun(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Projects'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open folder'));
    await tester.pumpAndSettle();
    expect(find.byType(MachineForm), findsOneWidget);
  });
}
