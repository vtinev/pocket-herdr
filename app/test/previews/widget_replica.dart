// The home-screen widgets as their Android layouts draw them (widget_list.xml,
// widget_agent_row.xml, widget_mod.xml), with pictures from the real painters, for
// the widget picker's previews and the README.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/data/wire/mods.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';
import 'package:pocketdevdesk/ui/widgets/widget_painter.dart';

/// A sample agent row: project, agent, title, detail, dot, age, attention.
typedef SampleRow = (String, AgentKind, String, String, Color?, String, bool);

List<SampleRow> sampleRows() => [
  (
    'shop-web',
    AgentKind.claude,
    'Fix the checkout total',
    'Run npm test? · shop-web',
    Tk.attention,
    '2m',
    true,
  ),
  (
    'api-server',
    AgentKind.codex,
    'Add rate limits',
    'Running tests · api-server',
    Tk.accent,
    '14m',
    false,
  ),
  (
    'mobile-app',
    AgentKind.opencode,
    'Login crash on Android 15',
    'mobile-app',
    null,
    '1h',
    false,
  ),
  (
    'docs-site',
    AgentKind.gemini,
    'Fix broken links',
    'docs-site',
    null,
    '3h',
    false,
  ),
];

const sampleRings = [
  ModRing(label: 'Claude', logo: 'claude', value: 38, max: 100),
  ModRing(label: 'Codex', logo: 'openai', value: 13, max: 100),
  ModRing(label: 'Copilot', logo: 'copilot', value: 64, max: 100),
  ModRing(label: 'Antigravity', logo: 'agy', value: 22, max: 100),
];

/// The pictures Android would show, drawn by the app's own painters.
Future<(List<Uint8List>, List<Uint8List>)> paintSamples(
  WidgetTester tester,
) async {
  final icons = <Uint8List>[];
  final rings = <Uint8List>[];
  await tester.runAsync(() async {
    for (final r in sampleRows()) {
      icons.add(
        await paintRowIcon(ProjectLook(name: r.$1), r.$2, card: Tk.raised),
      );
    }
    for (final r in sampleRings) {
      rings.add(await paintRing(r, unit: 'used'));
    }
  });
  return (icons, rings);
}

/// Memory images decode off the test's fake clock: let them, then draw.
Future<void> decodeImages(
  WidgetTester tester,
  Iterable<Uint8List> images,
) async {
  await tester.runAsync(() async {
    final context = tester.element(find.byType(Scaffold).first);
    for (final b in images) {
      await precacheImage(MemoryImage(b), context);
    }
  });
  await tester.pumpAndSettle();
}

Widget _row(Uint8List icon, SampleRow r) => Padding(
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
                      r.$3,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, color: Tk.text),
                    ),
                  ),
                  if (r.$5 case final dot?) ...[
                    const SizedBox(width: 8),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: dot,
                        shape: BoxShape.circle,
                      ),
                      child: const SizedBox.square(dimension: 7),
                    ),
                  ],
                  const SizedBox(width: 6),
                  Text(r.$6, style: TextStyle(fontSize: 13, color: Tk.muted)),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                r.$4,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  color: r.$7 ? Tk.attention : Tk.muted,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  ),
);

/// The agents widget with the first [count] sample rows.
Widget agentsWidget(List<Uint8List> icons, {int count = 3}) {
  final rows = sampleRows();
  return Container(
    padding: const EdgeInsets.fromLTRB(10, 12, 10, 8),
    decoration: BoxDecoration(
      color: Tk.sheet,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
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
              Text('09:41', style: TextStyle(fontSize: 13, color: Tk.muted)),
              const SizedBox(width: 10),
              Icon(Icons.refresh, size: 20, color: Tk.muted),
            ],
          ),
        ),
        for (var i = 0; i < count; i++) _row(icons[i], rows[i]),
      ],
    ),
  );
}

/// The mod widget's pill with the first [count] rings.
Widget ringsPill(List<Uint8List> rings, {int count = 3, double height = 84}) =>
    Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: Tk.sheet,
        borderRadius: BorderRadius.circular(height / 2),
      ),
      child: Row(
        children: [
          for (final r in rings.take(count))
            Expanded(child: Image.memory(r, fit: BoxFit.contain)),
        ],
      ),
    );
