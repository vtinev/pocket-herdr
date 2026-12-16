import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/models/model_choice.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/chat/chat_screen.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_model.dart';
import 'package:pocketdevdesk/ui/chat/model_label.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

const _models = [
  ModelChoice(id: 'Opus 5.5', label: 'Opus 5.5', current: true),
  ModelChoice(
    id: 'Sonnet 5.5',
    label: 'Sonnet 5.5',
    note: 'Most efficient for simpler tasks',
  ),
];

Future<(ChatViewModel, FakeBackend, Toasts)> _open(
  WidgetTester tester, {
  AgentKind kind = AgentKind.claude,
  bool stale = false,
}) async {
  tester.view.physicalSize = const Size(411, 891);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = FakeBackend()..modelList = _models;
  final toasts = Toasts();
  final item = onMachine(
    'm1',
    agent('t1', kind: kind),
    stale: stale,
    reason: stale ? 'Offline' : null,
  );
  final vm = ChatViewModel(
    backend: backend,
    source: FakeSource([item]),
    initial: item,
    toasts: toasts,
  )..start();
  await tester.pumpWidget(
    MaterialApp(
      theme: PocketTheme.current(),
      home: ChatScreen(viewModel: vm),
    ),
  );
  backend.controller.add(const ChatState(model: 'claude-opus-5-5'));
  await tester.pump();
  await tester.pump();
  return (vm, backend, toasts);
}

void main() {
  testWidgets('the_model_in_the_header_opens_its_models_and_a_tap_switches', (
    tester,
  ) async {
    final (vm, backend, toasts) = await _open(tester);
    await tester.tap(find.byKey(const Key('model-switch')));
    await tester.pumpAndSettle();
    expect(find.text('Sonnet 5.5'), findsOneWidget);
    expect(find.text('Most efficient for simpler tasks'), findsOneWidget);
    // The current one is ticked and does nothing.
    expect(
      find.descendant(
        of: find.byKey(const Key('model-Opus 5.5')),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('model-Sonnet 5.5')));
    await tester.pumpAndSettle();
    expect(backend.modelsSet, ['Sonnet 5.5']);
    expect(
      find.byKey(const Key('model-Sonnet 5.5')),
      findsNothing,
      reason: 'closed',
    );
    expect(toasts.message, 'Now on Sonnet 5.5');
    expect(find.text('Sonnet 5.5'), findsOneWidget, reason: 'header');
    expect(vm.shownModel, 'Sonnet 5.5');

    // The log names a model with the next reply: that is shown from then on.
    backend.controller.add(const ChatState(model: 'claude-haiku-5-5'));
    await tester.pump();
    expect(vm.shownModel, modelLabel('claude-haiku-5-5'));
  });

  testWidgets('a_failed_switch_stays_open_and_says_why', (tester) async {
    final (_, backend, _) = await _open(tester);
    backend.setModelError = const ScreenChanged();
    await tester.tap(find.byKey(const Key('model-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('model-Sonnet 5.5')));
    await tester.pumpAndSettle();
    expect(
      find.text('Not switched: the screen changed, look again'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('model-Sonnet 5.5')), findsOneWidget);
  });

  testWidgets('a_list_that_cannot_be_read_says_why_and_can_try_again', (
    tester,
  ) async {
    final (_, backend, _) = await _open(tester);
    backend.modelsError = const RpcException(
      -32025,
      'Switch models when it stops working',
    );
    await tester.tap(find.byKey(const Key('model-switch')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        "Couldn't list its models: Switch models when it stops working",
      ),
      findsOneWidget,
    );
    backend.modelsError = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Sonnet 5.5'), findsOneWidget);
  });

  testWidgets('typing_model_opens_the_sheet_and_sends_nothing', (tester) async {
    final (vm, backend, _) = await _open(tester);
    await tester.enterText(find.byKey(const Key('composer')), '/model');
    await tester.pump();
    await tester.tap(find.byKey(const Key('send')));
    await tester.pumpAndSettle();
    expect(find.text('Sonnet 5.5'), findsOneWidget);
    expect(backend.sent, isEmpty);
    expect(vm.draft, isEmpty);
  });

  testWidgets('an_agent_without_a_known_picker_has_no_switch', (tester) async {
    final (vm, _, _) = await _open(tester, kind: AgentKind.gemini);
    expect(vm.canSwitchModel, isFalse);
    expect(find.byIcon(Icons.expand_more), findsNothing);
    await tester.tap(find.byKey(const Key('model-switch')));
    await tester.pumpAndSettle();
    expect(find.text('Sonnet 5.5'), findsNothing);
  });

  testWidgets('agy_switches_and_says_it_becomes_the_default', (tester) async {
    final (vm, backend, _) = await _open(tester, kind: AgentKind.agy);
    expect(vm.canSwitchModel, isTrue);
    await tester.tap(find.byKey(const Key('model-switch')));
    await tester.pumpAndSettle();
    expect(
      find.text("Also becomes agy's default for new sessions."),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('model-Sonnet 5.5')));
    await tester.pumpAndSettle();
    expect(backend.modelsSet, ['Sonnet 5.5']);
  });

  testWidgets('the_chat_menu_has_the_model_too', (tester) async {
    await _open(tester);
    await tester.tap(find.byKey(const Key('chat-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('menu-model')));
    await tester.pumpAndSettle();
    expect(find.text('Sonnet 5.5'), findsOneWidget);
  });
}
