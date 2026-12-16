import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/ui/chat/widgets/composer.dart';
import 'package:pocketdevdesk/ui/shell/drop_focus.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

void main() {
  testWidgets('coming_back_to_the_app_leaves_the_keyboard_closed', (
    tester,
  ) async {
    // Android can hide the keyboard while the app is away without telling it, which
    // left an empty keyboard-sized space on return: the field lets go before it leaves.
    final leaving = dropFocusWhenLeaving();
    addTearDown(leaving.dispose);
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
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(tester.testTextInput.hasAnyClients, isFalse, reason: 'let go first');
    for (final s in [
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
    for (final command in [
      '/compact',
      r'$review',
      'ls | wc -l',
      'make && ./run',
    ]) {
      await tester.enterText(find.byKey(const Key('composer')), command);
      await tester.pump();
      expect(
        field().textCapitalization,
        TextCapitalization.none,
        reason: command,
      );
      expect(field().autocorrect, isFalse, reason: command);
      expect(field().enableSuggestions, isFalse, reason: command);
    }
    await tester.enterText(find.byKey(const Key('composer')), 'fix the build');
    await tester.pump();
    expect(field().textCapitalization, TextCapitalization.sentences);
    expect(field().autocorrect, isTrue);
  });

  testWidgets('an_image_pasted_from_the_keyboard_is_attached', (tester) async {
    final pasted = <(Uint8List, String)>[];
    Widget box({ValueChanged<(Uint8List, String)>? onPaste}) => MaterialApp(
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
          onPaste: onPaste,
        ),
      ),
    );
    TextField field() =>
        tester.widget<TextField>(find.byKey(const Key('composer')));

    await tester.pumpWidget(box());
    expect(
      field().contentInsertionConfiguration,
      isNull,
      reason: 'no attaching, no image keyboard',
    );

    await tester.pumpWidget(box(onPaste: pasted.add));
    final config = field().contentInsertionConfiguration!;
    expect(config.allowedMimeTypes, containsAll(['image/png', 'image/jpeg']));
    final bytes = Uint8List.fromList([1, 2, 3]);
    config.onContentInserted(
      KeyboardInsertedContent(
        mimeType: 'image/png',
        uri: 'content://com.google.android.inputmethod.latin/clip/123',
        data: bytes,
      ),
    );
    config.onContentInserted(
      const KeyboardInsertedContent(
        mimeType: 'image/gif',
        uri: 'x',
        data: null,
      ),
    );
    expect(pasted.length, 1, reason: 'nothing without bytes');
    expect(pasted.single.$1, bytes);
    expect(pasted.single.$2, endsWith('.png'));
  });
}
