import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/ui/shell/hold_button.dart';

Widget host(VoidCallback onFire) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: HoldButton(label: 'Run it', onFire: onFire),
    ),
  ),
);

void main() {
  testWidgets('fires_only_after_600ms_hold', (tester) async {
    var fired = 0;
    await tester.pumpWidget(host(() => fired++));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldButton)),
    );
    await tester.pump(); // the first frame starts the fill
    await tester.pump(const Duration(milliseconds: 599));
    expect(fired, 0);
    await tester.pump(const Duration(milliseconds: 2));
    expect(fired, 1);
    await tester.pump(const Duration(seconds: 2));
    expect(fired, 1, reason: 'once per hold');
    await gesture.up();
  });

  testWidgets('release_early_does_not_fire', (tester) async {
    var fired = 0;
    await tester.pumpWidget(host(() => fired++));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldButton)),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await gesture.up();
    await tester.pump(const Duration(seconds: 2));
    expect(fired, 0);
  });

  testWidgets('sliding off the button cancels the hold', (tester) async {
    var fired = 0;
    await tester.pumpWidget(host(() => fired++));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldButton)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.moveTo(const Offset(5, 5));
    await tester.pump(const Duration(seconds: 2));
    expect(fired, 0);
    await gesture.up();
  });

  testWidgets('a disabled button never fires', (tester) async {
    var fired = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: HoldButton(
              label: 'Run it',
              onFire: () => fired++,
              enabled: false,
            ),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(HoldButton)),
    );
    await tester.pump(const Duration(seconds: 2));
    await gesture.up();
    expect(fired, 0);
  });

  testWidgets(
    'a hold in progress is cancelled when the button is disabled or replaced',
    (tester) async {
      var fired = 0;
      Widget build(bool enabled, Key key) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: HoldButton(
              key: key,
              label: 'Run it',
              onFire: () => fired++,
              enabled: enabled,
            ),
          ),
        ),
      );
      await tester.pumpWidget(build(true, const ValueKey('x')));
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(HoldButton)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(build(false, const ValueKey('x')));
      await tester.pump(const Duration(seconds: 2));
      expect(fired, 0, reason: 'disabled mid-hold');
      await gesture.up();

      await tester.pumpWidget(build(true, const ValueKey('x')));
      final g2 = await tester.startGesture(
        tester.getCenter(find.byType(HoldButton)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(build(true, const ValueKey('other')));
      await tester.pump(const Duration(seconds: 2));
      expect(fired, 0, reason: 'a different prompt took this place');
      await g2.up();
    },
  );

  testWidgets('a_tap_says_hold_and_never_reaches_the_card_under_it', (
    tester,
  ) async {
    var opened = 0;
    var fired = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InkWell(
            onTap: () => opened++,
            child: Center(
              child: HoldButton(label: 'Run it', onFire: () => fired++),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(HoldButton));
    await tester.pump();
    expect(opened, 0, reason: 'a slip on the button does not open the chat');
    expect(fired, 0);
    expect(find.text('Hold to confirm'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Hold: Run it'), findsOneWidget);
  });

  testWidgets('a_full_hold_fires_without_the_tap_hint', (tester) async {
    var fired = 0;
    await tester.pumpWidget(host(() => fired++));
    final g = await tester.startGesture(
      tester.getCenter(find.byType(HoldButton)),
    );
    await tester.pump(); // the first frame starts the fill
    await tester.pump(const Duration(milliseconds: 700));
    await g.up();
    await tester.pump();
    expect(fired, 1);
    expect(find.text('Hold to confirm'), findsNothing);
  });
}
