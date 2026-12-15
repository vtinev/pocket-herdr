import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/repositories/preview_repository.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/wire/preview.dart';
import 'package:pocketdevdesk/ui/chat/chat_screen.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_model.dart';
import 'package:pocketdevdesk/ui/chat/preview_controller.dart';
import 'package:pocketdevdesk/ui/chat/widgets/preview_sheet.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

class FakePreviewBackend implements PreviewBackend {
  List<PreviewPort> listed = const [];
  Object? portsError;
  List<int> recentPorts = const [];
  final remembered = <int>[];

  @override
  Future<List<PreviewPort>> ports(String machineId) async {
    if (portsError case final e?) throw e;
    return listed;
  }

  @override
  Future<List<int>> recent(String machineId) async => recentPorts;

  @override
  Future<void> remember(String machineId, int port) async =>
      remembered.add(port);
}

class FakeTransport implements PreviewTransport {
  final opens = <(int, PreviewAddress)>[];
  final activities = <StreamController<void>>[];
  PreviewException? failWith;

  @override
  Future<PreviewLease> openPreview(int port, PreviewAddress address) async {
    opens.add((port, address));
    if (failWith case final e?) throw e;
    final activity = StreamController<void>.broadcast();
    activities.add(activity);
    return PreviewLease(
      localPort: 10000 + port,
      activity: activity.stream,
      closer: () async {
        if (!activity.isClosed) await activity.close();
      },
    );
  }
}

void main() {
  late FakePreviewBackend backend;
  late FakeTransport transport;
  late PreviewController controller;
  late List<String> launches;
  late bool launchWorks;
  late ChatPreview preview;

  setUp(() {
    backend = FakePreviewBackend();
    transport = FakeTransport();
    controller = PreviewController(transportFor: (_) => transport);
    launches = [];
    launchWorks = true;
    preview = ChatPreview(
      backend: backend,
      controller: controller,
      launch: (url) async {
        launches.add('$url');
        return launchWorks;
      },
    );
  });

  /// A widget test that closes the preview at its end: the idle timer of a preview left
  /// open must not outlive the test.
  void previewTest(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        await body(tester);
        await controller.close();
      });

  /// A chat-like page with the bar on top and a button that opens the sheet.
  Future<void> showSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                PreviewBar(preview: preview),
                TextButton(
                  onPressed: () => showPreviewSheet(
                    context,
                    preview,
                    machineId: 'm1',
                    machineName: 'WSL',
                  ),
                  child: const Text('menu'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('menu'));
    await tester.pumpAndSettle();
  }

  Future<void> typeAndOpen(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const Key('preview-port-field')), text);
    await tester.tap(find.byKey(const Key('preview-open')));
    await tester.pumpAndSettle();
  }

  previewTest('a_listed_port_shows_program_and_folder_and_opens_on_tap', (
    tester,
  ) async {
    backend.listed = const [
      PreviewPort(
        port: 5173,
        address: PreviewAddress.v6,
        program: 'node',
        cwd: '/home/u/app',
      ),
      PreviewPort(port: 8080, address: PreviewAddress.v4),
    ];
    await showSheet(tester);
    expect(find.text('Preview on WSL'), findsOneWidget);
    expect(find.text('5173  node'), findsOneWidget);
    expect(find.text('/home/u/app'), findsOneWidget);
    expect(find.text('8080'), findsOneWidget);
    await tester.tap(find.byKey(const Key('preview-port-5173')));
    await tester.pumpAndSettle();
    expect(transport.opens, [(5173, PreviewAddress.v6)]);
    expect(launches, ['http://127.0.0.1:15173/']);
    expect(backend.remembered, [5173]);
    expect(find.byType(PreviewSheet), findsNothing, reason: 'the sheet closes');
  });

  previewTest('a_typed_port_opens_on_127_0_0_1', (tester) async {
    await showSheet(tester);
    await typeAndOpen(tester, '3000');
    expect(transport.opens, [(3000, PreviewAddress.v4)]);
    expect(launches, ['http://127.0.0.1:13000/']);
  });

  previewTest('an_invalid_port_says_so_and_keeps_the_text', (tester) async {
    await showSheet(tester);
    await typeAndOpen(tester, '70000');
    expect(find.text('Type a port from 1 to 65535.'), findsOneWidget);
    expect(find.text('70000'), findsOneWidget);
    expect(transport.opens, isEmpty);
    // Editing clears the error.
    await tester.enterText(find.byKey(const Key('preview-port-field')), '7000');
    await tester.pump();
    expect(find.byKey(const Key('preview-error')), findsNothing);
  });

  previewTest('a_failed_open_says_what_happened_and_keeps_the_typed_port', (
    tester,
  ) async {
    transport.failWith = const PreviewException(
      'Nothing answers on port 4000: Connection refused',
    );
    await showSheet(tester);
    await typeAndOpen(tester, '4000');
    expect(
      find.text(
        "Couldn't open port 4000: Nothing answers on port 4000: Connection refused",
      ),
      findsOneWidget,
    );
    expect(find.text('4000'), findsOneWidget);
    expect(find.byType(PreviewSheet), findsOneWidget);
    expect(controller.current, isNull);
    expect(launches, isEmpty);
  });

  previewTest('no_browser_tab_says_so_and_the_preview_stays_open', (
    tester,
  ) async {
    launchWorks = false;
    await showSheet(tester);
    await typeAndOpen(tester, '5173');
    expect(
      find.text(
        "Couldn't open a browser tab. The preview is open at http://127.0.0.1:15173/",
      ),
      findsOneWidget,
    );
    expect(controller.current, isNotNull);
  });

  previewTest('recent_ports_are_offered', (tester) async {
    backend.recentPorts = const [3000, 8000];
    await showSheet(tester);
    await tester.tap(find.byKey(const Key('preview-recent-8000')));
    await tester.pumpAndSettle();
    expect(transport.opens, [(8000, PreviewAddress.v4)]);
  });

  previewTest('no_listed_ports_still_offers_the_typed_port', (tester) async {
    await showSheet(tester);
    expect(
      find.text('No program is listening on this machine. Type a port below.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('preview-port-field')), findsOneWidget);
  });

  previewTest('a_listing_failure_says_so_and_keeps_the_field', (tester) async {
    backend.portsError = const RpcException(-32000, 'proc is unreadable');
    await showSheet(tester);
    expect(
      find.text("Couldn't list the ports: proc is unreadable"),
      findsOneWidget,
    );
    await typeAndOpen(tester, '5173');
    expect(transport.opens, [(5173, PreviewAddress.v4)]);
  });

  previewTest('the_bar_opens_again_and_closes', (tester) async {
    await showSheet(tester);
    expect(find.byKey(const Key('preview-bar')), findsNothing);
    await typeAndOpen(tester, '5173');
    expect(find.text('Preview open: WSL, port 5173'), findsOneWidget);
    await tester.tap(find.byKey(const Key('preview-again')));
    await tester.pump();
    expect(launches, hasLength(2));
    expect(launches.last, 'http://127.0.0.1:15173/');
    await tester.tap(find.byKey(const Key('preview-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('preview-bar')), findsNothing);
    expect(controller.current, isNull);
    expect(transport.activities.single.isClosed, isTrue);
  });

  group('in the chat', () {
    Future<void> openChat(WidgetTester tester, {bool stale = false}) async {
      tester.view.physicalSize = const Size(411, 891);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final item = onMachine(
        'm1',
        agent('t1'),
        stale: stale,
        reason: stale ? 'Offline' : null,
      );
      final vm = ChatViewModel(
        backend: FakeBackend(),
        source: FakeSource([item]),
        initial: item,
        toasts: Toasts(),
      )..start();
      await tester.pumpWidget(
        MaterialApp(
          theme: PocketTheme.current(),
          home: ChatScreen(viewModel: vm, preview: preview),
        ),
      );
      await tester.pump();
    }

    previewTest('the_menu_opens_preview_for_the_agents_machine', (
      tester,
    ) async {
      await openChat(tester);
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('menu-preview')));
      await tester.pumpAndSettle();
      expect(find.text('Preview on machine m1'), findsOneWidget);
    });

    previewTest('a_stale_machine_keeps_preview_dimmed_with_its_reason', (
      tester,
    ) async {
      await openChat(tester, stale: true);
      await tester.tap(find.byKey(const Key('chat-menu')));
      await tester.pumpAndSettle();
      final tile = tester.widget<ListTile>(
        find.byKey(const Key('menu-preview')),
      );
      expect(tile.enabled, isFalse);
      expect(
        find.descendant(
          of: find.byKey(const Key('menu-preview')),
          matching: find.text('Offline'),
        ),
        findsOneWidget,
      );
    });

    previewTest('the_chat_shows_the_bar_while_a_preview_is_open', (
      tester,
    ) async {
      await openChat(tester);
      expect(find.byKey(const Key('preview-bar')), findsNothing);
      await controller.open(
        machineId: 'm1',
        machineName: 'machine m1',
        port: 5173,
        address: PreviewAddress.v4,
      );
      await tester.pump();
      expect(find.text('Preview open: machine m1, port 5173'), findsOneWidget);
    });
  });
}
