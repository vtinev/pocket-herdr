import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/models/chat_state.dart';
import 'package:pocket_herdr/data/services/pocketd_client.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/ui/chat/chat_view_model.dart';
import 'package:pocket_herdr/ui/home/answerer.dart';
import 'package:pocket_herdr/ui/home/home_view_model.dart';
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

  test('the_composer_says_why_a_send_was_refused', () async {
    final (vm, backend, _, toasts) = await make();
    vm.draft = 'ok, run it';
    backend.sendError = const PromptShowing('Answer it from its card');
    await vm.send();
    expect(toasts.message, 'Not sent: Answer it from its card');
    expect(vm.draft, 'ok, run it', reason: 'typed text survives');
    backend.sendError = const ScreenChanged();
    await vm.send();
    expect(toasts.message, 'Not sent: the screen changed, look again');
    expect(vm.draft, 'ok, run it');
    backend.sendError = const Unconfirmed(
      "Couldn't tell if it was sent — check the screen",
    );
    await vm.send();
    expect(
      toasts.message,
      "Couldn't tell if it was sent — check the screen",
      reason: 'pocketd\'s words alone: it does not say "Not sent"',
    );
    expect(vm.draft, 'ok, run it');
  });

  test('rename_failure_says_why', () async {
    final (vm, backend, _, toasts) = await make();
    backend.renameError = const RpcException(-32050, 'hc refused', null);
    expect(await vm.rename('Fix login'), isFalse);
    expect(toasts.message, "Couldn't rename: hc refused");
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

  test('answering in the chat also clears the card on the home list (one guard for the app)', () async {
    final a = onMachine('m1', agent('t1', phase: Phase.needsYou, ask: ask()));
    final source = FakeSource([a]);
    final toasts = Toasts();
    final answerer = Answerer(source: source, toasts: toasts);
    final home = HomeViewModel(
      source: source,
      prefs: MemoryPrefs(),
      toasts: toasts,
      answerer: answerer,
    );
    await home.load();
    await settle();
    final chat = ChatViewModel(
      backend: FakeBackend(),
      source: source,
      initial: a,
      toasts: toasts,
      answerer: answerer,
    )..start();
    await settle();
    await chat.answer('1');
    expect(home.askFor(a), isNull);
    expect(source.answers, [
      ('t1', '1'),
    ], reason: 'and a second tap from home sends nothing more');
    await home.answer(a, '1');
    expect(source.answers, hasLength(1));
  });

  test('older history survives the next live state', () async {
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
    backend.controller.add(
      const ChatState(hasOlder: true)
          .apply([agentMsg('b', 'b'), agentMsg('c', 'c')], cur(60))
          .copyWith(start: cur(40)),
    );
    await settle();
    expect(vm.state.events.map((e) => e.id), ['a', 'b', 'c']);
    expect(vm.state.hasOlder, isFalse);
  });

  test('older history of another session is dropped', () async {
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
    // The terminal now runs a new session: its own log.
    backend.controller.add(
      const ChatState().apply([agentMsg('n', 'n')], cur(5, 'new.jsonl')),
    );
    await settle();
    expect(vm.state.events.map((e) => e.id), ['n']);
  });

  test('a chat that fails to open shows why and can be tried again', () async {
    final (vm, backend, _, _) = await make();
    backend.controller.addError(const RpcException(-32042, 'no log yet'));
    await settle();
    expect(vm.error, isNotNull);
    expect(vm.errorText, contains('no log yet'));
    vm.reopen();
    expect(vm.error, isNull);
    expect(backend.opens, 2);
  });
}
