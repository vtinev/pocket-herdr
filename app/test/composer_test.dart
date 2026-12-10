import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/ui/chat/widgets/composer.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';

void main() {
  testWidgets('coming_back_to_the_app_leaves_the_keyboard_closed', (
    tester,
  ) async {
    // Android can hide the keyboard while the app is away without telling it, which
    // left an empty keyboard-sized space on return.
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: Composer(
            draft: () => '',
            listenable: ChangeNotifier(),
            onChanged: (_) {},
            onSend: () {},
            onStop: () {},
            canStop: false,
            sending: false,
            canSend: false,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('composer')));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
      await tester.pump();
    }
    await tester.pump();
    final field = tester.widget<TextField>(find.byKey(const Key('composer')));
    expect(field.focusNode!.hasFocus, isFalse);
    expect(tester.testTextInput.hasAnyClients, isFalse);
  });

  testWidgets('a_command_line_types_without_capitals_or_autocorrect', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: Composer(
            draft: () => '',
            listenable: ChangeNotifier(),
            onChanged: (_) {},
            onSend: () {},
            onStop: () {},
            canStop: false,
            sending: false,
            canSend: false,
          ),
        ),
      ),
    );
    TextField field() =>
        tester.widget<TextField>(find.byKey(const Key('composer')));
    expect(field().textCapitalization, TextCapitalization.sentences);
    expect(field().autocorrect, isTrue);
    for (final command in ['/compact', r'$review', 'ls | wc -l', 'make && ./run']) {
      await tester.enterText(find.byKey(const Key('composer')), command);
      await tester.pump();
      expect(field().textCapitalization, TextCapitalization.none, reason: command);
      expect(field().autocorrect, isFalse, reason: command);
      expect(field().enableSuggestions, isFalse, reason: command);
    }
    await tester.enterText(find.byKey(const Key('composer')), 'fix the build');
    await tester.pump();
    expect(field().textCapitalization, TextCapitalization.sentences);
    expect(field().autocorrect, isTrue);
  });
}
