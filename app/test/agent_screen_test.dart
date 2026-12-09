import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/data/services/pocketd_client.dart';
import 'package:pocket_herdr/ui/chat/agent_screen_page.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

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
  await tester.pumpWidget(
    MaterialApp(
      theme: PocketTheme.current(),
      home: ToastHost(
        toasts: toasts,
        child: AgentScreenPage(backend: backend, item: item, toasts: toasts),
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
    expect(find.textContaining('Offline'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
