import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/ui/chat/widgets/terminal_pane.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

/// A plain terminal's pane with a live screen; what it pressed, sent and typed.
class _Pane {
  final pressed = <String>[];
  final sent = <String>[];
  final typed = <String>[];
  final toasts = Toasts();

  Future<void> open(WidgetTester tester, {bool direct = true}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: TerminalPane(
            updates: () => Stream.fromIterable([
              const ScreenStart(80, 24),
              ScreenBytes(1, Uint8List.fromList(utf8.encode(r'$ '))),
              const ScreenHash(1, 'h1'),
            ]),
            send: (text, _) async => sent.add(text),
            press: (key, _) async => pressed.add(key),
            toasts: toasts,
            guarded: false,
            typeText: direct ? (t) async => typed.add(t) : null,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }
}

void main() {
  testWidgets('ctrl_then_a_letter_presses_them_together_and_types_nothing', (
    tester,
  ) async {
    final p = _Pane();
    await p.open(tester);
    await tester.tap(find.byKey(const Key('key-ctrl')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('composer')), 'C');
    await tester.pump();
    await tester.pump();
    expect(p.pressed, ['ctrl+c']);
    final field = tester.widget<TextField>(find.byKey(const Key('composer')));
    expect(field.controller!.text, '', reason: 'the letter went with Ctrl');
    // Once: the next letter types as itself.
    await tester.enterText(find.byKey(const Key('composer')), 'c');
    await tester.pump();
    expect(p.pressed, ['ctrl+c']);
    expect(field.controller!.text, 'c');
  });

  testWidgets('ctrl_with_a_digit_is_refused_and_says_why', (tester) async {
    final p = _Pane();
    await p.open(tester);
    await tester.tap(find.byKey(const Key('key-ctrl')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('composer')), '1');
    await tester.pump();
    expect(p.pressed, isEmpty);
    expect(p.toasts.message, 'Ctrl goes with a letter');
  });

  testWidgets('the_arrows_open_in_a_pad_and_close_again', (tester) async {
    final p = _Pane();
    await p.open(tester);
    expect(find.byKey(const Key('key-up')), findsNothing);
    await tester.tap(find.byKey(const Key('key-arrows')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('key-up')));
    await tester.tap(find.byKey(const Key('key-left')));
    await tester.pump();
    expect(p.pressed, ['up', 'left']);
    await tester.tap(find.byKey(const Key('key-arrows')));
    await tester.pump();
    expect(find.byKey(const Key('arrow-pad')), findsNothing);
  });

  testWidgets('typing_straight_in_sends_each_key_in_order', (tester) async {
    final p = _Pane();
    await p.open(tester);
    await tester.tap(find.byKey(const Key('typing-mode')));
    await tester.pump();
    expect(find.byKey(const Key('composer')), findsNothing);
    final input = find.byKey(const Key('direct-input'));
    await tester.enterText(input, '\u200b\u200bls');
    await tester.pump();
    await tester.enterText(input, '\u200b');
    await tester.pump();
    await tester.enterText(input, '\u200b\u200ba');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    await tester.pump();
    expect(p.typed, ['ls', 'a']);
    expect(p.pressed, ['backspace', 'enter']);
    expect(
      tester.testTextInput.hasAnyClients,
      isTrue,
      reason: 'Enter keeps the keyboard up',
    );
    // Back to a line and Send.
    await tester.tap(find.byKey(const Key('typing-mode')));
    await tester.pump();
    expect(find.byKey(const Key('composer')), findsOneWidget);
  });

  testWidgets('an_agent_screen_has_no_typing_straight_in', (tester) async {
    final p = _Pane();
    await p.open(tester, direct: false);
    expect(find.byKey(const Key('typing-mode')), findsNothing);
    expect(find.byKey(const Key('key-ctrl')), findsOneWidget);
  });
}
