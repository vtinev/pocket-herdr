import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/ui/chat/agent_screen_page.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';
import 'support/terminal_text.dart';

class _Live extends FakeSource {
  _Live(super.list);
  final ctrl = StreamController<List<MachineAgent>>.broadcast();

  @override
  Stream<List<MachineAgent>> get agents => ctrl.stream;
}

// ignore: library_private_types_in_public_api
late _Live live;

Future<Toasts> open(
  WidgetTester tester,
  FakeBackend backend, {
  bool stale = false,
}) async {
  tester.view.physicalSize = const Size(411, 891);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final toasts = Toasts();
  final item = onMachine(
    'm1',
    agent('t1', title: 'Fix login'),
    stale: stale,
    reason: stale ? 'Offline' : null,
  );
  live = _Live([item]);
  await tester.pumpWidget(
    MaterialApp(
      theme: PocketTheme.current(),
      home: ToastHost(
        toasts: toasts,
        child: AgentScreenPage(
          backend: backend,
          source: live,
          item: item,
          toasts: toasts,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return toasts;
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

bool tappable(WidgetTester tester, String key) =>
    tester
        .widget<InkWell>(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(InkWell),
          ),
        )
        .onTap !=
    null;

bool composerOn(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(const Key('composer'))).enabled ?? true;

void main() {
  testWidgets('the_agent_screen_view_has_a_keyboard', (tester) async {
    final backend = FakeBackend()..screenText = 'Run ls?\n 1. Yes\n 2. No';
    await open(tester, backend);
    expect(shown(tester), contains('Run ls?'));
    await tester.enterText(find.byKey(const Key('composer')), 'y');
    await tester.pump();
    await tester.tap(find.byKey(const Key('send')));
    await tester.pump();
    expect(backend.sent, ['y']);
    expect(backend.sentHashes, ['h1'], reason: 'the screen it was typed for');
    // The arrows are in their pad.
    await tester.tap(find.byKey(const Key('key-arrows')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('key-down')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('key-enter')));
    await tester.pump();
    expect(backend.keys, [
      ['down'],
      ['enter'],
    ]);
    expect(backend.keyHashes, ['h1', 'h1']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a_changed_screen_drops_the_hash_and_says_look_again', (
    tester,
  ) async {
    final backend = FakeBackend()..screenText = 'Edit a.dart?';
    final toasts = await open(tester, backend);
    backend.pressError = const ScreenChanged();
    await tester.tap(find.byKey(const Key('key-enter')));
    await tester.pump();
    await tester.pump();
    expect(backend.keys, isEmpty);
    expect(toasts.message, 'The screen changed - look again');
    expect(tappable(tester, 'key-enter'), isFalse, reason: 'no hash yet');
    expect(backend.screenSubs, 1, reason: 'the stream keeps it current');
    backend
      ..pressError = null
      ..showScreen('\x1b[2J\x1b[HRun rm -rf build?', hash: 'h2');
    await settle(tester);
    expect(shown(tester), contains('rm -rf build'));
    expect(tappable(tester, 'key-enter'), isTrue);
    await tester.tap(find.byKey(const Key('key-enter')));
    await tester.pump();
    expect(backend.keyHashes, ['h2']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('aRefusalKeepsANewerHash', (tester) async {
    final backend = FakeBackend()..screenText = 'Edit a.dart?';
    await open(tester, backend);
    backend
      ..pressGate = Completer<void>()
      ..pressError = const ScreenChanged();
    await tester.tap(find.byKey(const Key('key-enter')));
    await tester.pump();
    backend.showScreen('\x1b[2J\x1b[HRun rm -rf build?', hash: 'h2');
    await settle(tester);
    backend.pressGate!.complete();
    await settle(tester);
    expect(
      tappable(tester, 'key-enter'),
      isTrue,
      reason: 'the refusal was for h1; h2 is the screen now',
    );
    backend
      ..pressGate = null
      ..pressError = null;
    await tester.tap(find.byKey(const Key('key-enter')));
    await tester.pump();
    expect(backend.keyHashes, ['h2']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('enter_is_dimmed_while_offline', (tester) async {
    final backend = FakeBackend();
    await open(tester, backend, stale: true);
    expect(backend.screenSubs, 0, reason: 'no stream while the link is down');
    final enter = tester.widget<InkWell>(
      find.descendant(
        of: find.byKey(const Key('key-enter')),
        matching: find.byType(InkWell),
      ),
    );
    expect(enter.onTap, isNull);
    expect(
      find.text('Offline. Typing is off until the screen is live.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the_composer_waits_for_the_first_hash', (tester) async {
    final backend = FakeBackend()..autoScreen = false;
    await open(tester, backend);
    expect(composerOn(tester), isFalse);
    for (final k in [
      'key-esc',
      'key-tab',
      'key-ctrl',
      'key-backspace',
      'key-enter',
    ]) {
      expect(tappable(tester, k), isFalse, reason: k);
    }
    backend.showScreen('hello');
    await settle(tester);
    expect(composerOn(tester), isTrue);
    for (final k in [
      'key-esc',
      'key-tab',
      'key-ctrl',
      'key-backspace',
      'key-enter',
    ]) {
      expect(tappable(tester, k), isTrue, reason: k);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('enterWaitsForHash', (tester) async {
    final backend = FakeBackend()..autoScreen = false;
    await open(tester, backend);
    backend.screenCtrl
      ..add(const ScreenStart(80, 24))
      ..add(ScreenBytes(1, Uint8List.fromList('Run ls?'.codeUnits)));
    await settle(tester);
    expect(shown(tester), contains('Run ls?'), reason: 'drawn, but no hash');
    expect(tappable(tester, 'key-enter'), isFalse);
    backend.screenCtrl.add(const ScreenHash(1, 'h1'));
    await settle(tester);
    expect(tappable(tester, 'key-enter'), isTrue);
    backend.screenCtrl.add(const ScreenReset('lagged'));
    await settle(tester);
    expect(tappable(tester, 'key-enter'), isFalse, reason: 'a reset drops it');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a_terminal_that_is_gone_says_so_and_takes_no_typing', (
    tester,
  ) async {
    final backend = FakeBackend()..screenText = 'last screen';
    await open(tester, backend);
    expect(composerOn(tester), isTrue);
    backend.screenCtrl.add(const ScreenClosed('gone'));
    await settle(tester);
    // Its last screen stays, dimmed; it says what happened instead of waiting for ever.
    expect(shown(tester), contains('last screen'));
    expect(
      find.textContaining("It's gone: the terminal was closed"),
      findsOneWidget,
    );
    expect(find.textContaining('Waiting for the screen'), findsNothing);
    expect(composerOn(tester), isFalse);
    expect(tappable(tester, 'key-enter'), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the_screen_page_notices_going_offline', (tester) async {
    final backend = FakeBackend();
    await open(tester, backend);
    expect(tappable(tester, 'key-enter'), isTrue);
    expect(backend.screenSubs, 1);
    live.ctrl.add([
      onMachine(
        'm1',
        agent('t1', title: 'Fix login'),
        stale: true,
        reason: 'Offline',
      ),
    ]);
    await settle(tester);
    await tester.pump(const Duration(seconds: 10));
    expect(composerOn(tester), isFalse);
    expect(tappable(tester, 'key-esc'), isFalse);
    expect(tappable(tester, 'key-enter'), isFalse);
    expect(find.text('Offline - showing the last screen'), findsOneWidget);
    expect(find.textContaining('Offline. Typing is off'), findsOneWidget);
    expect(backend.screenCancels, 1, reason: 'no stream while offline');
    // Back: nothing is allowed until a hash arrives on the new stream.
    backend.autoScreen = false;
    live.ctrl.add([onMachine('m1', agent('t1', title: 'Fix login'))]);
    await settle(tester);
    expect(backend.screenSubs, 2);
    expect(tappable(tester, 'key-enter'), isFalse);
    backend.showScreen('back');
    await settle(tester);
    expect(tappable(tester, 'key-enter'), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('resume_needs_a_fresh_hash_before_enter', (tester) async {
    final backend = FakeBackend();
    await open(tester, backend);
    expect(tappable(tester, 'key-enter'), isTrue);
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await settle(tester);
    expect(backend.screenCancels, 1, reason: 'nobody looks: no stream');
    backend.autoScreen = false;
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await settle(tester);
    expect(backend.screenSubs, 2, reason: 'a fresh stream, a full redraw');
    expect(tappable(tester, 'key-enter'), isFalse, reason: 'no hash yet');
    expect(tappable(tester, 'key-esc'), isFalse);
    backend.showScreen('again');
    await settle(tester);
    expect(tappable(tester, 'key-enter'), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('terminalSendClearsAtOnceAndRefillsOnRefusal', (tester) async {
    final backend = FakeBackend()..screenText = 'idle';
    final toasts = await open(tester, backend);
    String box() => tester
        .widget<TextField>(find.byKey(const Key('composer')))
        .controller!
        .text;
    backend
      ..sendGate = Completer<void>()
      ..sendError = const ScreenChanged();
    await tester.enterText(find.byKey(const Key('composer')), 'ls -la');
    await tester.pump();
    await tester.tap(find.byKey(const Key('send')));
    await tester.pump();
    expect(box(), isEmpty, reason: 'cleared on the tap');
    backend.sendGate!.complete();
    await tester.pump();
    await tester.pump();
    expect(box(), 'ls -la', reason: 'refused: back in the box');
    // The screen moved on: the stream brings the next hash, and typing is back.
    backend.showScreen('idle', hash: 'h2');
    await settle(tester);

    backend
      ..sendGate = null
      ..sendError = const Unconfirmed("Couldn't tell if it was sent");
    await tester.tap(find.byKey(const Key('send')));
    await tester.pump();
    await tester.pump();
    expect(box(), isEmpty, reason: 'it may have gone: never refilled');
    expect(toasts.message, "Couldn't tell if it was sent");

    backend.sendError = const LinkError(LinkFailure.closed);
    await tester.enterText(find.byKey(const Key('composer')), 'pwd');
    await tester.pump();
    await tester.tap(find.byKey(const Key('send')));
    await tester.pump();
    await tester.pump();
    expect(box(), isEmpty, reason: 'a dropped link may have sent it too');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a_prompt_showing_says_so', (tester) async {
    final backend = FakeBackend()
      ..pressError = const PromptShowing('Answer it from its card');
    final toasts = await open(tester, backend);
    await tester.tap(find.byKey(const Key('key-enter')));
    await tester.pump();
    await tester.pump();
    expect(toasts.message, 'Answer it from its card');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('keys_that_may_have_landed_are_not_called_not_pressed', (
    tester,
  ) async {
    final backend = FakeBackend()
      ..pressError = const Unconfirmed(
        "Couldn't tell if the keys landed - look at the screen",
      );
    final toasts = await open(tester, backend);
    await tester.tap(find.byKey(const Key('key-esc')));
    await tester.pump();
    await tester.pump();
    expect(
      toasts.message,
      "Couldn't tell if the keys landed - look at the screen",
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a_dropped_link_during_a_key_press_is_unsure', (tester) async {
    final backend = FakeBackend()
      ..pressError = const LinkError(
        LinkFailure.closed,
        'the connection closed',
      );
    final toasts = await open(tester, backend);
    await tester.tap(find.byKey(const Key('key-esc')));
    await tester.pump();
    await tester.pump();
    expect(
      toasts.message,
      "Couldn't tell if the keys landed - look at the screen",
    );
    await tester.pumpWidget(const SizedBox());
  });
}
