import 'dart:async';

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

/// The real app with one machine `m` whose pocketd lists [a] with [run], and a stream of
/// tapped links.
Future<AppServices> _appWith(
  WidgetTester tester,
  Agent a,
  String run,
  Stream<String> taps,
) async {
  final services = AppServices(
    notifyTaps: taps,
    machines: MachinesRepository(
      store: MachineStore(MemorySecretStore()),
      linkFactory: () {
        final link = FakeLink();
        link.handlers['agents.subscribe'] = (_) => {
          'agents': [
            {...a.toJson(), 'run_id': run},
          ],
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
  return services;
}

/// Taps [link] and lets the app open it. The agent feed lives outside the test's fake
/// time, so a short real wait is needed as well as pumps (found by trying: pumps alone
/// never open the chat).
Future<void> _tap(
  WidgetTester tester,
  StreamController<String> taps,
  String link,
) async {
  taps.add(link);
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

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

  testWidgets(
    'a_link_to_a_run_that_is_gone_opens_the_current_chat_and_says_so',
    (tester) async {
      final taps = StreamController<String>.broadcast();
      final a = agent('t1', phase: Phase.working, title: 'Fix the build');
      final services = await _appWith(tester, a, 'p2-2', taps.stream);
      await _tap(tester, taps, 'pocketherdr://agent/m/t1?run=p1-1');
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(
        services.toasts.message,
        'A new agent started here since this alert',
      );
      await tester.pumpWidget(PocketHerdrApp(services: services));
    },
  );

  testWidgets('a_link_to_the_run_still_there_opens_quietly', (tester) async {
    final taps = StreamController<String>.broadcast();
    final a = agent('t1', phase: Phase.working, title: 'Fix the build');
    final services = await _appWith(tester, a, 'p2-2', taps.stream);
    await _tap(tester, taps, 'pocketherdr://agent/m/t1?run=p2-2');
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(services.toasts.message, isNull);
    await tester.pumpWidget(PocketHerdrApp(services: services));
  });

  testWidgets('a_link_from_before_runs_opens_as_before', (tester) async {
    final taps = StreamController<String>.broadcast();
    final a = agent('t1', phase: Phase.working, title: 'Fix the build');
    final services = await _appWith(tester, a, 'p2-2', taps.stream);
    await _tap(tester, taps, 'pocketherdr://agent/m/t1');
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(services.toasts.message, isNull);
    await tester.pumpWidget(PocketHerdrApp(services: services));
  });
}
