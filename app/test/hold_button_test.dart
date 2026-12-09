import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/ui/shell/hold_button.dart';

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
}
