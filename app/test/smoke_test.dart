import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/app.dart';
import 'package:pocketdevdesk/data/repositories/machines_repository.dart';
import 'package:pocketdevdesk/data/services/machine_store.dart';

import 'support/chat_fakes.dart';
import 'support/fakes.dart';
import 'support/home_fakes.dart';
import 'support/memory_store.dart';

void main() {
  testWidgets('app_starts', (tester) async {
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
    await tester.pump();
    expect(find.text('Agents'), findsWidgets);
    expect(find.text('Machines'), findsWidgets);
    expect(find.text('Settings'), findsWidgets);
    await tester.tap(find.text('Settings'));
    await tester.pump();
    // Below the theme tiles: scroll to it.
    await tester.scrollUntilVisible(
      find.text('Version'),
      200,
      // Settings' own list, not the sideways row of themes in it.
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Version'), findsOneWidget);
  });
}
