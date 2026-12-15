// Renders the home-screen widgets' previews for Android's widget picker from the real
// painters and fonts, with sample content. Not part of the suite (no _test suffix).
// Run: cd app && flutter test test/previews/widget_previews.dart --update-goldens
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'screens_preview.dart' show setUpPhone;
import 'widget_replica.dart';

const out = '../../android/app/src/main/res/drawable-nodpi';

void main() {
  testWidgets('widget previews', (tester) async {
    await setUpPhone(tester);
    // Room for the doubled pictures, and no status bar above them.
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = FakeViewPadding.zero;
    tester.view.viewPadding = FakeViewPadding.zero;
    final (icons, rings) = await paintSamples(tester);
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
        Align(
          alignment: Alignment.topCenter,
          child: SizedBox(height: 300, child: agentsWidget(icons)),
        ),
        'agents',
      ),
    );
    await decodeImages(tester, icons);
    await expectLater(
      find.byKey(const Key('agents')),
      matchesGoldenFile('$out/widget_preview_agents.png'),
    );

    await tester.pumpWidget(
      frame(const Size(320, 84), ringsPill(rings), 'mod'),
    );
    await decodeImages(tester, rings);
    await expectLater(
      find.byKey(const Key('mod')),
      matchesGoldenFile('$out/widget_preview_mod.png'),
    );
  });
}
