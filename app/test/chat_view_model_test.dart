import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/models/chat_state.dart';
import 'package:pocket_herdr/data/services/pocketd_client.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/ui/chat/chat_view_model.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

Future<void> settle() => Future<void>.delayed(Duration.zero);

Future<(ChatViewModel, FakeBackend, FakeSource, Toasts)> make({
  Agent? a,
}) async {
  final backend = FakeBackend();
  final item = onMachine('m1', a ?? agent('t1', phase: Phase.working));
  final source = FakeSource([item]);
  final toasts = Toasts();
  final vm = ChatViewModel(
    backend: backend,
    source: source,
    initial: item,
    toasts: toasts,
  );
  vm.start();
  await settle();
  return (vm, backend, source, toasts);
}

void main() {
  test('failed_send_restores_draft_and_toasts', () async {
    final (vm, backend, _, toasts) = await make();
    backend.sendError = const RpcException(-32050, 'hc refused', null);
    vm.draft = 'do the thing';
    await vm.send();
    expect(vm.draft, 'do the thing');
    expect(toasts.message, 'Not sent: hc refused');
    expect(vm.sending, isFalse);
  });

  test('a good send clears the draft', () async {
    final (vm, backend, _, _) = await make();
    vm.draft = 'go';
    await vm.send();
    expect(backend.sent, ['go']);
    expect(vm.draft, isEmpty);
  });

  test('an empty draft sends nothing', () async {
    final (vm, backend, _, _) = await make();
    vm.draft = '   ';
    await vm.send();
    expect(backend.sent, isEmpty);
  });

  test('stop interrupts the agent', () async {
    final (vm, backend, _, _) = await make();
    await vm.stop();
    expect(backend.interrupts, 1);
  });

  test('loadOlder prepends once and stops when there is no more', () async {
    final (vm, backend, _, _) = await make();
    backend.controller.add(
      const ChatState(hasOlder: true)
          .apply([agentMsg('b', 'b')], cur(50))
          .copyWith(start: cur(40)),
    );
    await settle();
    backend.older = OlderPage(
      events: [agentMsg('a', 'a')],
      start: cur(0),
      hasOlder: false,
    );
    await vm.loadOlder();
    expect(vm.state.events.map((e) => e.id), ['a', 'b']);
    expect(vm.state.hasOlder, isFalse);
    backend.older = null;
    await vm.loadOlder(); // would throw if it asked again
  });

  test('the pinned ask is the agent current ask', () async {
    final (vm, _, _, _) = await make(
      a: agent('t1', phase: Phase.needsYou, ask: ask()),
    );
    expect(vm.pinnedAsk?.id, 'a1');
  });

  test(
    'answering reuses the home guard: prompt changed clears the pin',
    () async {
      final a = agent('t1', phase: Phase.needsYou, ask: ask());
      final (vm, _, source, toasts) = await make(a: a);
      source.answerError = PromptChanged();
      await vm.answer('1');
      expect(toasts.message, 'Already answered at the desk');
      expect(vm.pinnedAsk, isNull);
    },
  );

  test('a stale agent shows no stop and cannot send', () async {
    final backend = FakeBackend();
    final item = onMachine(
      'm1',
      agent('t1', phase: Phase.working),
      stale: true,
      reason: 'Offline',
    );
    final toasts = Toasts();
    final vm = ChatViewModel(
      backend: backend,
      source: FakeSource([item]),
      initial: item,
      toasts: toasts,
    )..start();
    await settle();
    vm.draft = 'hi';
    await vm.send();
    expect(backend.sent, isEmpty);
    expect(vm.draft, 'hi');
    expect(toasts.message, startsWith('Not sent'));
  });
}
