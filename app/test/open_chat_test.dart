import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/app.dart';
import 'package:pocket_herdr/data/models/machine_profile.dart';
import 'package:pocket_herdr/data/repositories/machines_repository.dart';
import 'package:pocket_herdr/data/services/machine_store.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/ui/chat/chat_screen.dart';

import 'support/chat_fakes.dart';
import 'support/fakes.dart';
import 'support/home_fakes.dart';
import 'support/memory_store.dart';

void main() {
  testWidgets('tapping_an_agent_in_the_real_app_opens_its_chat', (
    tester,
  ) async {
    final a = agent('t1', phase: Phase.working, title: 'Fix the build');
    final services = AppServices(
      machines: MachinesRepository(
        store: MachineStore(MemorySecretStore()),
        linkFactory: () {
          final link = FakeLink();
          link.handlers['agents.subscribe'] = (_) => {
            'agents': [a.toJson()],
          };
          link.handlers['chat.subscribe'] = (_) => {
            'sub': 's1',
            'events': [agentMsg('m1', 'Hello from the agent').toJson()],
            'cursor': cur(10).toJson(),
            'start': cur(0).toJson(),
            'has_older': false,
          };
          link.handlers['chat.unsubscribe'] = (_) => <String, Object?>{};
          return link;
        },
      ),
      cache: MemoryCache(),
      chatCache: MemoryChatCache(),
      prefs: MemoryPrefs(),
    );
    await tester.runAsync(() async {
      await services.machines.save(
        const MachineProfile(
          id: 'm',
          name: 'Desk',
          host: 'h',
          user: 'u',
          auth: PasswordAuth('p'),
        ),
      );
      await services.start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpWidget(PocketHerdrApp(services: services));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Fix the build'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    await tester.pumpWidget(PocketHerdrApp(services: services));
  });
}
