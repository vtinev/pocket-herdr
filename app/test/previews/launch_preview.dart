// Renders the Product Hunt gallery's screens from the real widgets with demo data, in
// the dark theme. Not part of the suite (no _test suffix). Run with tool/launch.sh.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/wire/chat_event.dart';
import 'package:pocketdevdesk/ui/chat/chat_screen.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_model.dart';
import 'package:pocketdevdesk/ui/files/file_viewer.dart';
import 'package:pocketdevdesk/ui/home/home_screen.dart';
import 'package:pocketdevdesk/ui/mods/home_strips.dart';
import 'package:pocketdevdesk/ui/mods/mod_page.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import '../support/chat_fakes.dart';
import '../support/files_fakes.dart';
import '../support/home_fakes.dart';
import '../support/mods_fakes.dart';
import 'screens_preview.dart'
    show
        agents,
        DemoInfo,
        home,
        modsWithStrip,
        note,
        now,
        quotas,
        setUpPhone;
import 'widget_replica.dart';

const out = '../../../docs/images/launch/screens';

Future<void> shot(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('$out/$name.png'),
  );
}

Widget app(Widget home) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: PocketTheme.current(),
  home: home,
);

void main() {

  testWidgets('home', (tester) async {
    await setUpPhone(tester);
    final m = await home();
    final mods = await tester.runAsync(modsWithStrip);
    await tester.pumpWidget(
      app(
        HomeScreen(
          viewModel: m,
          onOpen: (_) {},
          onNew: () {},
          info: DemoInfo(),
          clock: () => now,
          top: HomeStrips(controller: mods!),
        ),
      ),
    );
    await shot(tester, 'home');
  });

  testWidgets('chat', (tester) async {
    await setUpPhone(tester);
    final backend = FakeBackend();
    final item = agents[2];
    final vm = ChatViewModel(
      backend: backend,
      source: FakeSource([item]),
      initial: item,
      toasts: Toasts(),
    )..start();
    // A screenshot of the app and a log: what a person really sends an agent.
    final photo = File(
      '../docs/images/screens/home-dark.png',
    ).readAsBytesSync();
    await tester.pumpWidget(app(ChatScreen(viewModel: vm)));
    backend.controller.add(
      ChatState(
        model: 'claude-opus-5-5',
        events: [
          userMsg('u0', 'Pull main and run the app tests first.'),
          agentMsg('m0', 'Done. `main` is at 4f2c1a9 and all 212 tests pass.'),
          userMsg(
            'u1',
            'The app crashes right after login on Android 15. Find out why '
                'and fix it, with a test.',
          ),
          agentMsg(
            'm1',
            'The crash is a null `session.user` when the token refresh '
                'finishes after the home screen has already built.',
          ),
          tool(
            'x1',
            kind: ToolKind.read,
            name: 'Read',
            title: 'lib/auth/session.dart',
          ),
          tool(
            'x2',
            kind: ToolKind.edit,
            name: 'Edit',
            title: 'lib/home/home_screen.dart',
            diff:
                '@@ -41,3 +41,4 @@\n-    final name = session.user!.name;\n'
                '+    final user = session.user;\n'
                '+    if (user == null) return const Loading();\n'
                '+    final name = user.name;\n',
          ),
          tool(
            'x3',
            title: 'flutter test test/home_test.dart',
            out: '00:03 +14: All tests passed!',
          ),
          agentMsg(
            'm2',
            'Fixed. The home screen now waits for the session, and '
                '`late_refresh_shows_loading` covers it. All 14 tests pass.',
          ),
        ],
      ),
    );
    await tester.pump();
    vm.edit('Same crash on the tablet. Log and screenshot attached.');
    await vm.attach(photo, 'tablet.png');
    await vm.attach(
      Uint8List.fromList('E/flutter: Null check operator'.codeUnits),
      'crash-log.txt',
    );
    await tester.pump();
    // The thumbnail decodes at the composer's size, off the fake clock.
    await tester.runAsync(
      () => precacheImage(
        ResizeImage(MemoryImage(photo), width: 180),
        tester.element(find.byType(Scaffold).first),
      ),
    );
    await shot(tester, 'chat');
  });

  testWidgets('widgets', (tester) async {
    await setUpPhone(tester);
    final (icons, rings) = await paintSamples(tester);
    await tester.pumpWidget(
      app(
        Scaffold(
          // A plain, dark wallpaper: the widgets are the subject.
          backgroundColor: const Color(0xFF2A2724),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 28, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ringsPill(rings, count: 4, height: 92),
                  const SizedBox(height: 18),
                  agentsWidget(icons, count: 4),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await decodeImages(tester, [...icons, ...rings]);
    await shot(tester, 'widgets');
  });

  testWidgets('mod', (tester) async {
    await setUpPhone(tester);
    final mods = FakeMods()..outputs['plan-quotas'] = quotas;
    await tester.pumpWidget(
      app(
        ModPage(
          mods: mods,
          machineId: 'workstation',
          machineName: 'Workstation',
          mod: modInfo('plan-quotas'),
        ),
      ),
    );
    await shot(tester, 'mod');
  });

  testWidgets('editor', (tester) async {
    await setUpPhone(tester);
    const path = '/home/dev/work/shop-web/RELEASE.md';
    final files = FakeFiles()..files[path] = textFile(path, note);
    await tester.pumpWidget(
      app(
        FileViewer(
          files: files,
          machineId: 'workstation',
          machineName: 'Workstation',
          path: path,
        ),
      ),
    );
    await shot(tester, 'editor');
  });
}
