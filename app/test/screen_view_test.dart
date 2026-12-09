import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/ui/chat/widgets/screen_view.dart';

void main() {
  testWidgets('the_screen_poll_pauses_while_offline', (tester) async {
    var reads = 0;
    Widget view({required bool paused}) => MaterialApp(
      home: Scaffold(
        body: ScreenView(
          paused: paused,
          read: () async {
            reads++;
            return 'screen';
          },
        ),
      ),
    );
    await tester.pumpWidget(view(paused: false));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    expect(reads, greaterThanOrEqualTo(3), reason: 'first read plus two polls');

    await tester.pumpWidget(view(paused: true));
    final before = reads;
    await tester.pump(const Duration(seconds: 10));
    expect(reads, before, reason: 'no reads while the link is down');

    await tester.pumpWidget(view(paused: false));
    await tester.pump(const Duration(seconds: 2));
    expect(reads, greaterThan(before), reason: 'back when it is live');
    await tester.pumpWidget(const SizedBox());
  });
}
