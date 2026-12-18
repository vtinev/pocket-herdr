import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/app.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/models/machine_profile.dart';
import 'package:pocketdevdesk/data/repositories/machines_repository.dart';
import 'package:pocketdevdesk/data/services/incoming_share.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/services/machine_store.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/chat/chat_screen.dart';
import 'package:pocketdevdesk/ui/home/ask_card.dart';
import 'package:pocketdevdesk/ui/new_agent/new_agent_screen.dart';
import 'package:pocketdevdesk/ui/share/share_screen.dart';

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
  Stream<String> taps, {
  ShareSource? shares,
  List<FakeLink>? links,
}) async {
  final services = AppServices(
    notifyTaps: taps,
    shares: shares,
    machines: MachinesRepository(
      store: MachineStore(MemorySecretStore()),
      linkFactory: () {
        final link = FakeLink();
        links?.add(link);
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
  await tester.pumpWidget(PocketDevDeskApp(services: services));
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

/// Lets the app act on something from outside the test's fake time (the agent feed).
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

class _Shares implements ShareSource {
  _Shares(this.waiting);

  final List<ShareReceipt> waiting;
  final acked = <String>[];

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Future<List<ShareReceipt>> pending() async => [...waiting];

  @override
  Future<void> acknowledge(String id) async {
    acked.add(id);
    waiting.removeWhere((r) => r.id == id);
  }
}

class _OfflineLink extends FakeLink {
  @override
  Future<void> connect(MachineProfile profile) async =>
      throw const LinkError(LinkFailure.unreachable, 'no route');
}

void main() {
  // Working agents' chats pulse forever: with animations off they stand still, so a
  // route can settle.
  setUp(() {
    TestWidgetsFlutterBinding
        .instance
        .platformDispatcher
        .accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
  });
  tearDown(
    () => TestWidgetsFlutterBinding.instance.platformDispatcher
        .clearAccessibilityFeaturesTestValue(),
  );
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
    await tester.pumpWidget(PocketDevDeskApp(services: services));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Fix the build'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    await tester.pumpWidget(PocketDevDeskApp(services: services));
  });

  testWidgets('a_notification_opens_the_saved_chat_while_offline', (
    tester,
  ) async {
    final links = <_OfflineLink>[];
    final chatCache = MemoryChatCache()
      ..data['m/t1'] = ChatState(
        events: [agentMsg('e1', 'Saved reply')],
        cursor: cur(10),
      );
    final services = AppServices(
      machines: MachinesRepository(
        store: MachineStore(MemorySecretStore()),
        linkFactory: () {
          final l = _OfflineLink();
          links.add(l);
          return l;
        },
        reconnectDelay: (_) => const Duration(hours: 1),
      ),
      cache: MemoryCache({
        'm': [
          agent(
            't1',
            phase: Phase.needsYou,
            title: 'Fix the build',
            ask: ask(),
          ),
        ],
      }),
      chatCache: chatCache,
      prefs: MemoryPrefs(),
      launchLink: 'pocketdevdesk://agent/m/t1',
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
      for (var i = 0; i < 100; i++) {
        if (services.machines.linkStates['m'] == LinkState.closed) break;
        await Future<void>.delayed(Duration.zero);
      }
    });
    expect(services.machines.linkStates['m'], LinkState.closed);
    await tester.pumpWidget(PocketDevDeskApp(services: services));
    // The link opens the chat once the agents list has it.
    for (var i = 0; i < 50; i++) {
      if (find.byType(ChatScreen).evaluate().isNotEmpty) break;
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 1)); // the route slides in
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.text('Saved reply'), findsOneWidget);
    expect(
      find.text('Last seen from a saved copy · reconnecting'),
      findsOneWidget,
    );
    final card = tester.widget<AskCard>(
      find.descendant(
        of: find.byType(ChatScreen),
        matching: find.byType(AskCard),
      ),
    );
    expect(card.enabled, isFalse);
    // Typing stays possible offline; a send never reaches the machine and the
    // text stays on screen to take back.
    final composer = find.descendant(
      of: find.byType(ChatScreen),
      matching: find.byKey(const Key('composer')),
    );
    await tester.enterText(composer, 'are you there');
    await tester.pump();
    final send = find.descendant(
      of: find.byType(ChatScreen),
      matching: find.byKey(const Key('send')),
    );
    expect(tester.widget<IconButton>(send).onPressed, isNotNull);
    await tester.tap(send);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('are you there'), findsWidgets);
    expect(
      links.expand((l) => l.calls).map((c) => c.$1),
      isEmpty,
      reason: 'nothing reaches the machine from a saved copy',
    );
    await tester.runAsync(() => services.machines.dispose());
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a_link_to_a_run_that_is_gone_opens_the_current_chat_and_says_so',
    (tester) async {
      final taps = StreamController<String>.broadcast();
      final a = agent('t1', phase: Phase.working, title: 'Fix the build');
      final services = await _appWith(tester, a, 'p2-2', taps.stream);
      await _tap(tester, taps, 'pocketdevdesk://agent/m/t1?run=p1-1');
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(
        services.toasts.message,
        'A new agent started here since this alert',
      );
      await tester.pumpWidget(PocketDevDeskApp(services: services));
    },
  );

  testWidgets('a_link_to_the_run_still_there_opens_quietly', (tester) async {
    final taps = StreamController<String>.broadcast();
    final a = agent('t1', phase: Phase.working, title: 'Fix the build');
    final services = await _appWith(tester, a, 'p2-2', taps.stream);
    await _tap(tester, taps, 'pocketdevdesk://agent/m/t1?run=p2-2');
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(services.toasts.message, isNull);
    await tester.pumpWidget(PocketDevDeskApp(services: services));
  });

  testWidgets('a_link_from_before_runs_opens_as_before', (tester) async {
    final taps = StreamController<String>.broadcast();
    final a = agent('t1', phase: Phase.working, title: 'Fix the build');
    final services = await _appWith(tester, a, 'p2-2', taps.stream);
    await _tap(tester, taps, 'pocketdevdesk://agent/m/t1');
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(services.toasts.message, isNull);
    await tester.pumpWidget(PocketDevDeskApp(services: services));
  });

  testWidgets('sharing_into_a_chat_never_sends', (tester) async {
    final shares = _Shares([
      const ShareReceipt(id: 's1', text: 'look at this'),
    ]);
    final links = <FakeLink>[];
    final a = agent('t1', title: 'Fix the build');
    final services = await _appWith(
      tester,
      a,
      'p2-2',
      const Stream.empty(),
      shares: shares,
      links: links,
    );
    await _settle(tester);
    expect(find.byType(ShareScreen), findsOneWidget);
    await tester.tap(find.byKey(const Key('share-agent-m/t1')));
    await _settle(tester);
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.text('look at this'), findsOneWidget);
    expect(shares.acked, ['s1']);
    expect(
      links.expand((l) => l.calls).map((c) => c.$1),
      isNot(contains('agent.send')),
    );
    await tester.pumpWidget(PocketDevDeskApp(services: services));
  });

  testWidgets('back_from_a_new_agent_for_a_share_returns_to_share_to', (
    tester,
  ) async {
    final shares = _Shares([
      const ShareReceipt(id: 's1', text: 'https://example.com'),
    ]);
    final services = await _appWith(
      tester,
      agent('t1', title: 'Fix the build'),
      'p2-2',
      const Stream.empty(),
      shares: shares,
    );
    await _settle(tester);
    await tester.tap(find.byKey(const Key('share-new-agent')));
    await _settle(tester);
    expect(find.byType(NewAgentScreen), findsOneWidget);
    await tester.pageBack();
    await _settle(tester);
    expect(find.byType(ShareScreen), findsOneWidget);
    expect(shares.acked, isEmpty, reason: 'nothing was done with it yet');
    await tester.pumpWidget(PocketDevDeskApp(services: services));
  });

  group('a tmux pane', () {
    final pane = Agent.fromJson({
      ...agent('tmux-7', phase: Phase.working, title: 'Tidy the docs').toJson(),
      'backend': 'tmux',
      'capabilities': ['screen', 'history'],
    });

    testWidgets('its_link_opens_its_chat', (tester) async {
      final taps = StreamController<String>.broadcast();
      final services = await _appWith(tester, pane, 'p2-2', taps.stream);
      await _tap(tester, taps, 'pocketdevdesk://agent/m/tmux-7?run=p2-2');
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ChatScreen),
          matching: find.text('Tidy the docs'),
        ),
        findsOneWidget,
      );
      expect(services.toasts.message, isNull);
      await tester.pumpWidget(PocketDevDeskApp(services: services));
    });

    testWidgets('a_link_to_a_run_that_is_gone_says_so', (tester) async {
      final taps = StreamController<String>.broadcast();
      final services = await _appWith(tester, pane, 'p2-2', taps.stream);
      await _tap(tester, taps, 'pocketdevdesk://agent/m/tmux-7?run=p1-1');
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(
        services.toasts.message,
        'A new agent started here since this alert',
      );
      await tester.pumpWidget(PocketDevDeskApp(services: services));
    });
  });
}
