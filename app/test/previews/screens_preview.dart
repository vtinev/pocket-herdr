// Renders the README's phone screens from the real widgets with demo data.
// Not part of the suite (no _test suffix). Run with tool/launch.sh.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/repositories/project_info_repository.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/data/wire/ask.dart';
import 'package:pocketdevdesk/data/wire/project_info.dart';
import 'package:pocketdevdesk/ui/files/file_viewer.dart';
import 'package:pocketdevdesk/ui/home/home_screen.dart';
import 'package:pocketdevdesk/ui/home/home_view_model.dart';
import 'package:pocketdevdesk/ui/mods/home_strips.dart';
import 'package:pocketdevdesk/ui/mods/mods_controller.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/themes.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import '../support/files_fakes.dart';
import '../support/home_fakes.dart';
import '../support/mods_fakes.dart';

const out = '../../../docs/images/screens';
final now = DateTime(2026, 12, 10, 9, 41);
int ago(int minutes) =>
    now.subtract(Duration(minutes: minutes)).millisecondsSinceEpoch;

Future<void> font(String family, String path) async {
  final l = FontLoader(family)
    ..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
  await l.load();
}

class DemoInfo implements ProjectInfoBackend {
  static const branches = {
    'shop-web': ProjectInfo(branch: 'feat/checkout', ahead: 2),
    'api-server': ProjectInfo(branch: 'main'),
    'mobile-app': ProjectInfo(branch: 'fix/login-crash', ahead: 1),
    'docs-site': ProjectInfo(branch: 'main'),
    'data-jobs': ProjectInfo(branch: 'nightly-export'),
  };
  @override
  ProjectInfo? cached(String machineId, String path) =>
      branches[path.split('/').last];
  @override
  Future<ProjectInfo?> load(String machineId, String path) async =>
      cached(machineId, path);
  @override
  Stream<String> get machineReady => const Stream.empty();
}

MachineAgent on(String machine, Agent a) => MachineAgent(
  machineId: machine.toLowerCase(),
  machineName: machine,
  agent: a,
  stale: false,
);

Agent demo(
  String t,
  String project,
  String title, {
  Phase phase = Phase.idle,
  int minutes = 5,
  AgentKind kind = AgentKind.claude,
  Ask? ask,
  String? activity,
}) => Agent(
  terminal: t,
  kind: kind,
  title: title,
  cwd: '/home/dev/code/$project',
  projectRoot: '/home/dev/code/$project',
  phase: phase,
  phaseSinceMs: ago(minutes),
  hasChat: true,
  ask: ask,
  activity: activity,
);

final agents = [
  on(
    'Workstation',
    demo(
      't1',
      'shop-web',
      'Clean the build before the release',
      phase: Phase.needsYou,
      minutes: 2,
      ask: const Ask(
        id: 'a1',
        kind: AskKind.permission,
        subject: 'Run a command',
        command: 'rm -rf dist/ && npm run build',
        risk: Risk.high,
        choices: [
          Choice(id: '1', label: 'Yes', primary: true),
          Choice(id: '2', label: 'No', primary: false),
        ],
      ),
    ),
  ),
  on(
    'Home server',
    demo(
      't2',
      'api-server',
      'Add rate limiting to the public API',
      phase: Phase.needsYou,
      minutes: 4,
      kind: AgentKind.codex,
      ask: const Ask(
        id: 'a2',
        kind: AskKind.question,
        subject: 'Which store should hold the counters?',
        risk: Risk.normal,
        choices: [
          Choice(id: '1', label: 'Redis', primary: true),
          Choice(id: '2', label: 'In memory', primary: false),
          Choice(id: '3', label: 'Postgres', primary: false),
        ],
      ),
    ),
  ),
  on(
    'Workstation',
    demo(
      't3',
      'mobile-app',
      'Fix the crash after login on Android 15',
      phase: Phase.working,
      minutes: 12,
      activity: 'Running the widget tests',
    ),
  ),
  on(
    'Laptop',
    demo(
      't4',
      'docs-site',
      'Write the upgrade guide for 2.0',
      phase: Phase.working,
      minutes: 7,
      kind: AgentKind.gemini,
      activity: 'Editing docs/upgrade.md',
    ),
  ),
  on(
    'Home server',
    demo(
      't5',
      'data-jobs',
      'Nightly export is green again',
      minutes: 48,
      kind: AgentKind.opencode,
    ),
  ),
  on('Laptop', demo('t6', 'docs-site', 'Fix broken links', minutes: 95)),
];

final quotas = {
  'strip': {'text': 'Claude 7-Day 82% used', 'tone': 'warn'},
  'blocks': [
    {
      'type': 'card',
      'title': 'Claude Code',
      'logo': 'claude',
      'children': [
        {'type': 'badge', 'text': 'Max'},
        {
          'type': 'meter',
          'label': '5-Hour Window',
          'value': 34,
          'max': 100,
          'suffix': 'used',
          'note': 'Resets at 11:00',
        },
        {
          'type': 'meter',
          'label': '7-Day Window',
          'value': 82,
          'max': 100,
          'suffix': 'used',
          'note': 'Heading for 95% by reset',
        },
      ],
    },
    {
      'type': 'card',
      'title': 'Codex',
      'logo': 'openai',
      'children': [
        {'type': 'badge', 'text': 'Plus'},
        {
          'type': 'meter',
          'label': '7-Day Window',
          'value': 41,
          'max': 100,
          'suffix': 'used',
        },
        {'type': 'stat', 'label': 'Credits left', 'value': r'$12.40'},
      ],
    },
    {
      'type': 'card',
      'title': 'Copilot',
      'logo': 'copilot',
      'children': [
        {'type': 'badge', 'text': 'Individual'},
        {
          'type': 'meter',
          'label': 'Completions',
          'value': 7,
          'max': 100,
          'suffix': 'used',
          'note': 'Resets in 20 d',
        },
      ],
    },
  ],
};

const note = """# Release checklist

Before **0.8** goes out:

- Phone test, section H and I
- Check the widget previews
- `cargo update -w` on the release PR

> Tag only after CI is green.
""";

Future<void> setUpPhone(WidgetTester tester) async {
  // Keep the working agent's repeating pulse still for both galleries.
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await font('Inter', 'assets/fonts/Inter.ttf');
  await font('JetBrains Mono', 'assets/fonts/JetBrainsMono.ttf');
  await font(
    'Symbols Nerd Font Mono',
    'assets/fonts/SymbolsNerdFontMono-Regular.ttf',
  );
  final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  await font(
    'MaterialIcons',
    '${sdk.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.75;
  // Android's status bar: the frame draws it, the app lays out below it.
  tester.view.padding = const FakeViewPadding(top: 110);
  tester.view.viewPadding = const FakeViewPadding(top: 110);
  addTearDown(tester.view.reset);
}

Future<void> shot(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('$out/$name.png'),
  );
}

Future<HomeViewModel> home() async {
  final m = HomeViewModel(
    source: FakeSource(agents),
    prefs: MemoryPrefs(),
    toasts: Toasts(),
  );
  await m.load();
  return m;
}

Future<ModsController> modsWithStrip() async {
  final mods = FakeMods()
    ..mods['workstation'] = [modInfo('plan-quotas')]
    ..outputs['plan-quotas'] = quotas;
  final c = ModsController(
    backend: mods,
    prefs: MemoryPrefs(),
    machines: () => const [('workstation', 'Workstation')],
    clock: () => now,
  );
  await c.load();
  await c.setEnabled('workstation', 'plan-quotas', true);
  await c.refreshStrips();
  return c;
}

void main() {
  tearDown(() => Tk.use(Themes.dark));

  for (final t in Themes.all) {
    testWidgets('home ${t.id}', (tester) async {
      await setUpPhone(tester);
      Tk.use(t);
      final m = await home();
      final mods = await tester.runAsync(modsWithStrip);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PocketTheme.current(),
          home: HomeScreen(
            viewModel: m,
            onOpen: (_) {},
            onNew: () {},
            info: DemoInfo(),
            clock: () => now,
            top: HomeStrips(controller: mods!),
          ),
        ),
      );
      await shot(tester, 'home-${t.id}');
    });
  }

  for (final editing in [false, true]) {
    testWidgets('editor ${editing ? 'edit' : 'preview'}', (tester) async {
      await setUpPhone(tester);
      const path = '/home/dev/work/shop-web/RELEASE.md';
      final files = FakeFiles()..files[path] = textFile(path, note);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PocketTheme.current(),
          home: FileViewer(
            files: files,
            machineId: 'workstation',
            machineName: 'Workstation',
            path: path,
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (editing) {
        await tester.tap(find.byTooltip('Edit'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField),
          note.replaceFirst('- Check', '- Bump Plan Quotas\n- Check'),
        );
        // No caret blinking in the picture.
        FocusManager.instance.primaryFocus?.unfocus();
      }
      await shot(tester, editing ? 'editor-edit' : 'editor');
    });
  }
}
