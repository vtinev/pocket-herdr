import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/repositories/agents_repository.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/services/pocketd_client.dart';
import 'package:pocket_herdr/ui/chat/agent_screen_page.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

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

void main() {
  testWidgets('the_agent_screen_view_has_a_keyboard', (tester) async {
    final backend = FakeBackend()..screen = 'Run ls?\n 1. Yes\n 2. No';
    await open(tester, backend);
    expect(find.textContaining('Run ls?'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('composer')), 'y');
    await tester.pump();
    await tester.tap(find.byKey(const Key('send')));
    await tester.pump();
    expect(backend.sent, ['y']);
    expect(backend.sentHashes, ['h1'], reason: 'the screen it was typed for');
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

  testWidgets('a_changed_screen_refreshes_and_says_look_again', (tester) async {
    final backend = FakeBackend()..screen = 'Edit a.dart?';
    final toasts = await open(tester, backend);
    backend
      ..pressError = const ScreenChanged()
      ..screen = 'Run rm -rf build?'
      ..screenHash = 'h2';
    final reads = backend.screenReads;
    await tester.tap(find.byKey(const Key('key-enter')));
    await tester.pump();
    await tester.pump();
    expect(backend.keys, isEmpty);
    expect(toasts.message, 'The screen changed — look again');
    expect(backend.screenReads, greaterThan(reads), reason: 'looked again');
    expect(find.textContaining('rm -rf build'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('enter_is_dimmed_while_offline', (tester) async {
    final backend = FakeBackend();
    await open(tester, backend, stale: true);
    expect(backend.screenReads, 0, reason: 'no reads while the link is down');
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
      tester.widget<TextField>(find.byKey(const Key('composer'))).enabled ??
      true;

  testWidgets('the_composer_waits_for_the_first_read', (tester) async {
    final backend = FakeBackend()..readGate = Completer<void>();
    await open(tester, backend);
    expect(composerOn(tester), isFalse);
    for (final k in ['key-esc', 'key-tab', 'key-down', 'key-enter']) {
      expect(tappable(tester, k), isFalse, reason: k);
    }
    backend.readGate!.complete();
    await tester.pump();
    await tester.pump();
    expect(composerOn(tester), isTrue);
    for (final k in ['key-esc', 'key-tab', 'key-down', 'key-enter']) {
      expect(tappable(tester, k), isTrue, reason: k);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the_screen_page_notices_going_offline', (tester) async {
    final backend = FakeBackend();
    await open(tester, backend);
    expect(tappable(tester, 'key-enter'), isTrue);
    live.ctrl.add([
      onMachine(
        'm1',
        agent('t1', title: 'Fix login'),
        stale: true,
        reason: 'Offline',
      ),
    ]);
    await tester.pump();
    await tester.pump();
    final reads = backend.screenReads;
    await tester.pump(const Duration(seconds: 10));
    expect(composerOn(tester), isFalse);
    expect(tappable(tester, 'key-down'), isFalse);
    expect(tappable(tester, 'key-enter'), isFalse);
    expect(find.textContaining('Offline'), findsOneWidget);
    expect(backend.screenReads, reads, reason: 'no reads while offline');
    // Back: nothing is allowed until a fresh read has painted.
    backend.readGate = Completer<void>();
    live.ctrl.add([onMachine('m1', agent('t1', title: 'Fix login'))]);
    await tester.pump();
    await tester.pump();
    expect(tappable(tester, 'key-enter'), isFalse);
    backend.readGate!.complete();
    await tester.pump();
    await tester.pump();
    expect(tappable(tester, 'key-enter'), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('resume_needs_a_fresh_read_before_enter', (tester) async {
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
    backend.readGate = Completer<void>();
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    expect(tappable(tester, 'key-enter'), isFalse, reason: 'not yet read');
    expect(tappable(tester, 'key-down'), isFalse);
    backend.readGate!.complete();
    await tester.pump();
    await tester.pump();
    expect(tappable(tester, 'key-enter'), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('terminalSendClearsAtOnceAndRefillsOnRefusal', (tester) async {
    final backend = FakeBackend()..screen = 'idle';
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
}
