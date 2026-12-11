// Renders the home-screen widgets' previews for Android's widget picker from the real
// painters and fonts, with sample content. Not part of the suite (no _test suffix).
// Run: cd app && flutter test test/previews/widget_previews.dart --update-goldens
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/data/wire/mods.dart';
import 'package:pocket_herdr/ui/shell/provider_logo.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';
import 'package:pocket_herdr/ui/widgets/widget_painter.dart';

import 'screens_preview.dart' show setUpPhone;

const out = '../../android/app/src/main/res/drawable-nodpi';

/// A row card as the Android layout draws it (widget_agent_row.xml).
Widget _row(
  Uint8List icon,
  String title,
  String detail, {
  Color? dot,
  String age = '',
  Color? detailColor,
}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 3),
  child: Container(
    padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
    decoration: BoxDecoration(
      color: Tk.raised,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        Image.memory(icon, width: 34, height: 34),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, color: Tk.text),
                    ),
                  ),
                  if (dot != null) ...[
                    const SizedBox(width: 8),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: dot,
                        shape: BoxShape.circle,
                      ),
                      child: const SizedBox.square(dimension: 7),
                    ),
                  ],
                  if (age.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(age, style: TextStyle(fontSize: 13, color: Tk.muted)),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  color: detailColor ?? Tk.muted,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  ),
);

/// Memory images decode off the test's fake clock: let them, then draw.
Future<void> _decode(WidgetTester tester, List<Uint8List> images) async {
  await tester.runAsync(() async {
    for (final b in images) {
      await precacheImage(
        MemoryImage(b),
        tester.element(find.byType(Scaffold)),
      );
    }
  });
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('widget previews', (tester) async {
    await setUpPhone(tester);
    // Room for the doubled pictures, and no status bar above them.
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = FakeViewPadding.zero;
    tester.view.viewPadding = FakeViewPadding.zero;
    final icons = <Uint8List>[];
    final rings = <Uint8List>[];
    await tester.runAsync(() async {
      for (final (name, kind) in [
        ('shop-web', AgentKind.claude),
        ('api-server', AgentKind.codex),
        ('mobile-app', AgentKind.opencode),
      ]) {
        icons.add(
          await paintRowIcon(ProjectLook(name: name), kind, card: Tk.raised),
        );
      }
      for (final r in const [
        ModRing(label: 'Claude', logo: 'claude', value: 38, max: 100),
        ModRing(label: 'Copilot', logo: 'copilot', value: 64, max: 100),
        ModRing(label: 'Gemini', logo: 'gemini', value: 12, max: 100),
      ]) {
        rings.add(await paintRing(r, unit: 'used'));
      }
    });
    Widget frame(Size size, Widget child, String key) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: PocketTheme.current(),
      home: Scaffold(
        backgroundColor: Colors.transparent,
        body: Align(
          alignment: Alignment.topLeft,
          // Drawn at twice the size: the picker shows it large.
          child: RepaintBoundary(
            key: Key(key),
            child: SizedBox.fromSize(
              size: size * 2,
              child: FittedBox(
                child: SizedBox.fromSize(size: size, child: child),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(
      frame(
        const Size(320, 300),
        Container(
          padding: const EdgeInsets.fromLTRB(10, 12, 10, 8),
          decoration: BoxDecoration(
            color: Tk.sheet,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '1 needs you · 1 working',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Tk.attention,
                        ),
                      ),
                    ),
                    Text(
                      '09:41',
                      style: TextStyle(fontSize: 13, color: Tk.muted),
                    ),
                    const SizedBox(width: 10),
                    Icon(Icons.refresh, size: 20, color: Tk.muted),
                  ],
                ),
              ),
              _row(
                icons[0],
                'Fix the checkout total',
                'Run npm test? · shop-web',
                dot: Tk.attention,
                age: '2m',
                detailColor: Tk.attention,
              ),
              _row(
                icons[1],
                'Add rate limits',
                'Running tests · api-server',
                dot: Tk.accent,
                age: '14m',
              ),
              _row(icons[2], 'Login crash on Android 15', 'mobile-app'),
            ],
          ),
        ),
        'agents',
      ),
    );
    await _decode(tester, icons);
    await expectLater(
      find.byKey(const Key('agents')),
      matchesGoldenFile('$out/widget_preview_agents.png'),
    );

    await tester.pumpWidget(
      frame(
        const Size(320, 84),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: Tk.sheet,
            borderRadius: BorderRadius.circular(42),
          ),
          child: Row(
            children: [
              for (final r in rings)
                Expanded(child: Image.memory(r, fit: BoxFit.contain)),
            ],
          ),
        ),
        'mod',
      ),
    );
    await _decode(tester, rings);
    await expectLater(
      find.byKey(const Key('mod')),
      matchesGoldenFile('$out/widget_preview_mod.png'),
    );
    // Keep ProviderLogo's assets in the bundle this test loads.
    expect(ProviderLogo.assetFor(AgentKind.claude), isNotEmpty);
  });
}
