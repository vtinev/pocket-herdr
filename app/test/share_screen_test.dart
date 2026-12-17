import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/services/incoming_share.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/share/share_screen.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/home_fakes.dart';

const _receipt = ShareReceipt(
  id: 's1',
  text: 'https://example.com/a',
  items: [
    SharedItem(name: 'photo.png', mime: 'image/png', path: '/x', size: 1200000),
  ],
  rejected: [Rejected(name: 'big.zip', reason: 'Over 8 MB')],
);

Future<void> _pump(
  WidgetTester tester, {
  List<MachineAgent> agents = const [],
  bool canStartAgent = true,
  void Function(MachineAgent)? onAgent,
  VoidCallback? onNewAgent,
  VoidCallback? onDiscard,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: PocketTheme.current(),
      home: ShareScreen(
        receipt: _receipt,
        agents: agents,
        canStartAgent: canStartAgent,
        onAgent: onAgent ?? (_) {},
        onNewAgent: onNewAgent ?? () {},
        onDiscard: onDiscard ?? () {},
      ),
    ),
  );
}

void main() {
  testWidgets('lists_chats_and_dims_others_with_reasons', (tester) async {
    await _pump(
      tester,
      agents: [
        onMachine('m1', agent('t1', title: 'Ready one')),
        onMachine('m1', agent('t2', title: 'Stale one'), stale: true),
        onMachine('m1', agent('t3', title: 'Chatless one', hasChat: false)),
        onMachine('m1', agent('t4', title: 'A shell', kind: AgentKind.shell)),
      ],
    );
    expect(find.text('A shell'), findsNothing);
    ListTile row(String t) =>
        tester.widget<ListTile>(find.byKey(Key('share-agent-m1/$t')));
    expect(row('t1').enabled, isTrue);
    expect(row('t2').enabled, isFalse);
    expect(row('t3').enabled, isFalse);
    expect(find.text('Offline'), findsOneWidget);
    expect(find.textContaining('No chat'), findsOneWidget);
  });

  testWidgets('shows_text_items_and_rejections', (tester) async {
    await _pump(tester);
    expect(find.text('https://example.com/a'), findsOneWidget);
    expect(find.textContaining('photo.png'), findsOneWidget);
    expect(find.textContaining('1.2 MB'), findsOneWidget);
    expect(find.text('big.zip — Over 8 MB'), findsOneWidget);
  });

  testWidgets('new_agent_disabled_without_a_machine', (tester) async {
    var tapped = false;
    await _pump(tester, canStartAgent: false, onNewAgent: () => tapped = true);
    final tile = find.byKey(const Key('share-new-agent'));
    expect(tester.widget<ListTile>(tile).enabled, isFalse);
    expect(find.text('No machine is reachable right now.'), findsOneWidget);
    await tester.tap(tile);
    expect(tapped, isFalse);
  });

  testWidgets('discard_and_agent_taps_call_back', (tester) async {
    MachineAgent? picked;
    var discarded = false;
    var started = false;
    await _pump(
      tester,
      agents: [onMachine('m1', agent('t1'))],
      onAgent: (a) => picked = a,
      onDiscard: () => discarded = true,
      onNewAgent: () => started = true,
    );
    await tester.tap(find.byKey(const Key('share-agent-m1/t1')));
    expect(picked?.agent.terminal, 't1');
    await tester.tap(find.byKey(const Key('share-discard')));
    expect(discarded, isTrue);
    await tester.tap(find.byKey(const Key('share-new-agent')));
    expect(started, isTrue);
  });

  testWidgets('a_share_that_opens_the_app_fills_in_as_machines_connect', (
    tester,
  ) async {
    final links = StreamController<Map<String, LinkState>>.broadcast();
    final agents = StreamController<List<MachineAgent>>();
    addTearDown(links.close);
    addTearDown(agents.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: LiveShareScreen(
          receipt: _receipt,
          agents: agents.stream,
          links: links.stream,
          linksNow: const {'m1': LinkState.connecting},
          onAgent: (_) {},
          onNewAgent: () {},
          onDiscard: () {},
        ),
      ),
    );
    agents.add(const []);
    await tester.pump();
    expect(find.text('No machine is reachable right now.'), findsOneWidget);
    links.add(const {'m1': LinkState.ready});
    agents.add([
      MachineAgent(
        machineId: 'm1',
        machineName: 'desk',
        agent: agent('t1', phase: Phase.working),
        stale: false,
      ),
    ]);
    await tester.pump();
    await tester.pump();
    expect(find.text('No machine is reachable right now.'), findsNothing);
    expect(find.text('desk'), findsOneWidget);
  });
}
