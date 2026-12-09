import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/app.dart';

void main() {
  testWidgets('app_starts', (tester) async {
    await tester.pumpWidget(const PocketHerdrApp());
    expect(find.text('pocket-herdr'), findsOneWidget);
  });
}
