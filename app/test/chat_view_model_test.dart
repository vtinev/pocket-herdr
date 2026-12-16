import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/services/drafts.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/models/model_choice.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_model.dart';
import 'package:pocketdevdesk/ui/home/answerer.dart';
import 'package:pocketdevdesk/ui/home/home_view_model.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';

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

/// A source whose list the test pushes: the first list, then every push.
class _Feed extends FakeSource {
  _Feed(super.list);
  final ctrl = StreamController<List<MachineAgent>>.broadcast();

  @override
  Stream<List<MachineAgent>> get agents async* {
    yield list;
    yield* ctrl.stream;
  }
}

Agent _withRun(Agent a, String? run) =>
    Agent.fromJson({...a.toJson(), 'run_id': ?run});

Future<(ChatViewModel, FakeBackend, _Feed)> _live(
  Agent a, {
  String? sendWhenReady,
  List<MachineAgent> others = const [],
}) async {
  final backend = FakeBackend();
  final item = onMachine('m1', a);
  final feed = _Feed([item, ...others]);
  final vm = ChatViewModel(
    backend: backend,
    source: feed,
    initial: item,
    toasts: Toasts(),
    sendWhenReady: sendWhenReady,
  )..start();
  await settle();
  return (vm, backend, feed);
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
    final before = toasts.message;
    await vm.send();
    expect(
      vm.outbox.last.reason,
      "Couldn't tell if it was sent — check the screen",
      reason: 'pocketd\'s words alone: it does not say "Not sent"',
    );
    expect(toasts.message, before, reason: 'said under the message, no toast');
    expect(vm.draft, isEmpty, reason: 'it may have gone: never refilled');
  });

  test('sendClearsBoxAndShowsBubbleBeforeAwait', () async {
    final (vm, backend, _, _) = await make();
    backend.sendGate = Completer<void>();
    vm.draft = 'hi';
    final done = vm.send();
    expect(vm.draft, isEmpty);
    expect(vm.outbox.single.state, OutgoingState.sending);
    expect(vm.outbox.single.text, 'hi');
    backend.sendGate!.complete();
    await done;
  });

  test('echoRemovesBubble', () async {
    final (vm, backend, _, _) = await make();
    vm.draft = 'hi';
    await vm.send();
    expect(vm.outbox, hasLength(1), reason: 'seen, but no echo yet');
    backend.controller.add(
      const ChatState().apply([userMsg('u1', 'hi')], cur(10)),
    );
    await settle();
    expect(vm.outbox, isEmpty);
  });

  test('two identical messages each wait for their own echo', () async {
    final (vm, backend, _, _) = await make();
    vm.draft = 'yes';
    await vm.send();
    vm.draft = 'yes';
    await vm.send();
    backend.controller.add(
      const ChatState().apply([userMsg('u1', 'yes')], cur(10)),
    );
    await settle();
    expect(vm.outbox, hasLength(1));
  });

  test('refusedPutsTextBack', () async {
    final (vm, backend, _, _) = await make();
    backend.sendError = const PromptShowing('Answer it from its card');
    vm.draft = 'hi';
    await vm.send();
    expect(vm.draft, 'hi');
    expect(vm.outbox, isEmpty, reason: 'back in the box, not twice on screen');
  });

  test('refusedKeepsNewDraft', () async {
    final (vm, backend, _, _) = await make();
    backend.sendGate = Completer<void>();
    backend.sendError = const PromptShowing('Answer it from its card');
    vm.draft = 'hi';
    final done = vm.send();
    vm.draft = 'x';
    backend.sendGate!.complete();
    await done;
    expect(vm.draft, 'x');
    expect(vm.outbox.single.state, OutgoingState.refused);
    expect(vm.outbox.single.text, 'hi');
    vm.draft = '';
    vm.takeBack(vm.outbox.single.id);
    expect(vm.draft, 'hi');
    expect(vm.outbox, isEmpty);
  });

  test('unsureNeverRefills', () async {
    final (vm, backend, _, _) = await make();
    backend.sendError = const Unconfirmed();
    vm.draft = 'hi';
    await vm.send();
    expect(vm.draft, isEmpty);
    expect(vm.outbox.single.state, OutgoingState.unsure);
  });

  test('a dropped link is unsure, not refused', () async {
    final (vm, backend, _, _) = await make();
    backend.sendError = const LinkError(LinkFailure.closed);
    vm.draft = 'hi';
    await vm.send();
    expect(vm.draft, isEmpty);
    expect(vm.outbox.single.state, OutgoingState.unsure);
  });

  test('resendPassesRetryAndSince', () async {
    final (vm, backend, _, _) = await make();
    backend.sendError = const Unconfirmed('unsure', 42);
    vm.draft = 'hi';
    await vm.send();
    backend.sendError = null;
    await vm.resend(vm.outbox.single.id);
    expect(backend.sendRetries.last, (true, 42));
    expect(backend.sent, ['hi']);
    expect(
      vm.outbox.single.state,
      OutgoingState.sending,
      reason: 'until its echo',
    );
  });

  test(
    'a retry after a dropped link asks the log from the chat\'s cursor',
    () async {
      final (vm, backend, _, _) = await make();
      backend.controller.add(
        const ChatState().apply([
          userMsg('u0', 'earlier'),
        ], cur(120, 's.jsonl')),
      );
      await settle();
      backend.sendError = const LinkError(LinkFailure.closed);
      vm.draft = 'hi';
      await vm.send();
      backend.sendError = null;
      await vm.resend(vm.outbox.single.id);
      expect(backend.sendRetries.last, (true, 120));
      expect(backend.sendSinceFiles.last, 's.jsonl');
    },
  );

  test('a refused retry stays unsure, never back in the box', () async {
    final (vm, backend, _, _) = await make();
    backend.sendError = const Unconfirmed();
    vm.draft = 'hi';
    await vm.send();
    backend.sendError = const PromptShowing('Answer it from its card');
    await vm.resend(vm.outbox.single.id);
    expect(vm.draft, isEmpty, reason: 'the first try may have landed');
    expect(vm.outbox.single.state, OutgoingState.unsure);
    expect(vm.outbox.single.reason, 'Answer it from its card');
  });

  test('an old message with the same words is not this one\'s echo', () async {
    final (vm, backend, _, _) = await make();
    final before = const ChatState().apply([userMsg('u1', 'yes')], cur(10));
    backend.controller.add(before);
    await settle();
    vm.draft = 'yes';
    await vm.send();
    backend.controller.add(before.apply([], cur(11)));
    await settle();
    expect(vm.outbox, hasLength(1));
    backend.controller.add(before.apply([userMsg('u2', 'yes')], cur(20)));
    await settle();
    expect(vm.outbox, isEmpty);
  });

  test('leaving the chat while a send is out does not throw', () async {
    final (vm, backend, _, _) = await make();
    backend.sendGate = Completer<void>();
    vm.draft = 'hi';
    final done = vm.send();
    vm.dispose();
    backend.sendGate!.complete();
    await done;
  });

  test('a queued send says so', () async {
    final (vm, backend, _, _) = await make();
    backend.sendResult = const SendResult(SendOutcome.queued, logOffset: 7);
    vm.draft = 'hi';
    await vm.send();
    expect(vm.outbox.single.state, OutgoingState.queued);
  });

  test('a trusted send without a log leaves no bubble behind', () async {
    final (vm, backend, _, _) = await make();
    backend.sendResult = const SendResult(SendOutcome.trusted);
    vm.draft = 'hi';
    await vm.send();
    expect(vm.outbox, isEmpty);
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

  test(
    'a_dropped_link_while_answering_says_look_again_not_try_again',
    () async {
      final a = onMachine('m1', agent('t1', phase: Phase.needsYou, ask: ask()));
      final source = FakeSource([a])
        ..answerError = const LinkError(LinkFailure.closed, 'gone');
      final toasts = Toasts();
      final answerer = Answerer(source: source, toasts: toasts);
      await answerer.answer(a, '1');
      expect(toasts.message, isNot(contains('Try again')));
      expect(toasts.message, contains('look again'));
    },
  );

  test('a_dropped_link_during_a_panel_key_is_unsure', () async {
    final (vm, backend, _, toasts) = await make();
    backend.pressError = const LinkError(LinkFailure.closed, 'gone');
    await vm.press(['down']);
    expect(toasts.message, ChatViewModel.unsureKeys);
  });

  test('each_tapped_action_names_the_run_on_screen_at_the_tap', () async {
    final (vm, backend, feed) = await _live(
      _withRun(agent('t1', phase: Phase.working), 'p1-1'),
    );
    backend.modelList = const [ModelChoice(id: 'x', label: 'X')];
    await vm.stop();
    await vm.press(['esc']);
    await vm.setModel(const ModelChoice(id: 'x', label: 'X'));
    await vm.attach(Uint8List.fromList([1]), 'a.png');
    expect(await vm.end(), isTrue);
    expect(backend.runs, [
      ('interrupt', 'p1-1'),
      ('pressKeys', 'p1-1'),
      ('setModel', 'p1-1'),
      ('put', 'p1-1'),
      ('end', 'p1-1'),
    ]);
    feed.ctrl.add([
      onMachine('m1', _withRun(agent('t1', phase: Phase.working), 'p2-2')),
    ]);
    await settle();
    backend.runs.clear();
    await vm.stop();
    expect(backend.runs, [('interrupt', 'p2-2')]);
  });

  test('a_retry_goes_to_the_run_it_was_typed_for', () async {
    final (vm, backend, feed) = await _live(_withRun(agent('t1'), 'p1-1'));
    backend.sendError = const Unconfirmed();
    vm.draft = 'hi';
    await vm.send();
    expect(vm.outbox.single.runId, 'p1-1');
    feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
    await settle();
    backend.sendError = null;
    await vm.resend(vm.outbox.single.id);
    expect(backend.runs, [('send', 'p1-1'), ('send', 'p1-1')]);
  });

  test('a_message_to_an_agent_without_a_run_names_none', () async {
    final (vm, backend, _, _) = await make();
    vm.draft = 'hi';
    await vm.send();
    expect(backend.runs, [('send', null)]);
  });

  test('a_replaced_agent_refuses_a_send_and_gives_the_text_back', () async {
    final (vm, backend, _, toasts) = await make();
    backend.sendError = const AgentChanged();
    vm.draft = 'do the thing';
    await vm.send();
    expect(toasts.message, 'Not sent: A new agent started here');
    expect(vm.draft, 'do the thing');
    expect(vm.outbox, isEmpty);
    expect(backend.runs, hasLength(1), reason: 'never retried by itself');
  });

  test('a_replaced_agent_says_so_on_keys', () async {
    final (vm, backend, _, toasts) = await make();
    backend.pressError = const AgentChanged();
    await vm.press(['esc']);
    expect(toasts.message, 'Not pressed: A new agent started here');
  });

  group('another agent at the address', () {
    test('replacement_with_a_queued_first_message_sends_nothing_and_keeps_the_text', () async {
      final (vm, backend, feed) = await _live(
        _withRun(agent('t1', phase: Phase.needsYou), 'p1-1'),
        sendWhenReady: 'fix the build',
      );
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
      await settle();
      expect(backend.runs, isEmpty, reason: 'nothing was even tried');
      expect(vm.draft, 'fix the build');
      expect(vm.agentNotice, 'A new agent started here');
      expect(vm.ended, isFalse);
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
      await settle();
      expect(backend.runs, isEmpty, reason: 'it now waits for a tap');
    });

    test('the_same_run_after_a_reconnect_still_sends', () async {
      final a = _withRun(agent('t1', phase: Phase.needsYou), 'p1-1');
      final (vm, backend, feed) = await _live(
        a,
        sendWhenReady: 'fix the build',
      );
      feed.ctrl.add([onMachine('m1', a, stale: true)]);
      await settle();
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p1-1'))]);
      await settle();
      expect(backend.sent, ['fix the build']);
      expect(backend.runs, [('send', 'p1-1')]);
      expect(vm.agentNotice, isNull);
    });

    test(
      'queued_and_sending_messages_are_refused_and_can_be_taken_back',
      () async {
        final (vm, backend, feed) = await _live(_withRun(agent('t1'), 'p1-1'));
        backend.sendResult = const SendResult(SendOutcome.queued);
        vm.draft = 'one';
        await vm.send();
        expect(vm.outbox.single.state, OutgoingState.queued);
        backend.sendGate = Completer<void>();
        vm.draft = 'two';
        final second = vm.send();
        await settle();
        feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
        await settle();
        expect(vm.outbox.map((o) => o.state), [
          OutgoingState.refused,
          OutgoingState.refused,
        ]);
        expect(vm.outbox.map((o) => o.reason), [
          'A new agent started here',
          'A new agent started here',
        ]);
        backend.sendGate!.complete();
        await second;
        expect(
          vm.outbox.last.state,
          OutgoingState.refused,
          reason: 'a late "queued" reply does not undo it',
        );
        expect(vm.draft, isEmpty);
        vm.takeBack(vm.outbox.first.id);
        expect(vm.draft, 'one');
      },
    );

    test('an_unsure_message_stays_unsure', () async {
      final (vm, backend, feed) = await _live(_withRun(agent('t1'), 'p1-1'));
      backend.sendError = const Unconfirmed();
      vm.draft = 'hi';
      await vm.send();
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
      await settle();
      expect(vm.outbox.single.state, OutgoingState.unsure);
    });

    test('a_chat_opened_without_a_run_takes_the_first_it_sees', () async {
      final (vm, _, feed) = await _live(agent('t1'));
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p1-1'))]);
      await settle();
      expect(vm.agentNotice, isNull);
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
      await settle();
      expect(vm.agentNotice, 'A new agent started here');
    });

    test('the_next_send_clears_the_notice', () async {
      final (vm, _, feed) = await _live(_withRun(agent('t1'), 'p1-1'));
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p2-2'))]);
      await settle();
      vm.draft = 'hello new agent';
      await vm.send();
      expect(vm.agentNotice, isNull);
    });

    test('a_stale_entry_with_another_run_changes_nothing', () async {
      final (vm, _, feed) = await _live(_withRun(agent('t1'), 'p1-1'));
      feed.ctrl.add([
        onMachine('m1', _withRun(agent('t1'), 'p9-9'), stale: true),
      ]);
      await settle();
      expect(vm.agentNotice, isNull);
    });
  });

  group('an agent that ended', () {
    test('gone_from_a_fresh_list_has_ended_and_keeps_the_text', () async {
      final other = onMachine('m1', agent('t2'));
      final (vm, backend, feed) = await _live(
        _withRun(agent('t1'), 'p1-1'),
        others: [other],
      );
      vm.edit('half typed');
      feed.ctrl.add([other]);
      await settle();
      expect(vm.ended, isTrue);
      expect(vm.agentNotice, 'This agent has ended');
      expect(vm.draft, 'half typed');
      expect(vm.canSend, isFalse);
      await vm.send();
      expect(backend.runs, isEmpty);
      expect(vm.draft, 'half typed');
    });

    test(
      'the_last_agent_of_a_machine_ending_has_ended_and_coming_back_is_not',
      () async {
        final a = _withRun(agent('t1'), 'p1-1');
        final (vm, _, feed) = await _live(a);
        feed.ctrl.add([]);
        await settle();
        expect(vm.ended, isTrue);
        feed.ctrl.add([onMachine('m1', a)]);
        await settle();
        expect(vm.ended, isFalse);
        expect(vm.agentNotice, isNull);
      },
    );

    test('a_shell_left_behind_means_ended', () async {
      final (vm, _, feed) = await _live(_withRun(agent('t1'), 'p1-1'));
      feed.ctrl.add([
        onMachine('m1', _withRun(agent('t1', kind: AgentKind.shell), 't5')),
      ]);
      await settle();
      expect(vm.ended, isTrue);
      expect(vm.agentNotice, 'This agent has ended');
    });

    test('a_stale_list_changes_nothing', () async {
      final a = _withRun(agent('t1'), 'p1-1');
      final (vm, _, feed) = await _live(
        a,
        others: [onMachine('m1', agent('t2'))],
      );
      vm.edit('half typed');
      feed.ctrl.add([onMachine('m1', agent('t2'), stale: true)]);
      await settle();
      expect(vm.ended, isFalse);
      feed.ctrl.add([onMachine('m1', a, stale: true)]);
      await settle();
      feed.ctrl.add([]);
      await settle();
      expect(
        vm.ended,
        isFalse,
        reason: 'last seen stale: an empty list proves nothing',
      );
      expect(vm.agentNotice, isNull);
      expect(vm.canSend, isTrue);
    });

    test('a_waiting_first_message_is_dropped_but_its_text_stays', () async {
      final (vm, backend, feed) = await _live(
        _withRun(agent('t1', phase: Phase.needsYou), 'p1-1'),
        sendWhenReady: 'fix the build',
      );
      feed.ctrl.add([]);
      await settle();
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p1-1'))]);
      await settle();
      expect(backend.runs, isEmpty, reason: 'ended once: it waits for a tap');
      expect(vm.draft, 'fix the build');
    });
  });

  group('a first message waiting for the agent', () {
    test('an_edited_first_message_waits_for_a_tap', () async {
      final (vm, backend, feed) = await _live(
        _withRun(agent('t1', phase: Phase.needsYou), 'p1-1'),
        sendWhenReady: 'fix the build',
      );
      vm.edit('fix the bu');
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p1-1'))]);
      await settle();
      expect(backend.sent, isEmpty, reason: 'half edited: never sent alone');
      expect(vm.draft, 'fix the bu');
    });

    test('the_unchanged_first_message_still_goes', () async {
      final (vm, backend, feed) = await _live(
        _withRun(agent('t1', phase: Phase.needsYou), 'p1-1'),
        sendWhenReady: 'fix the build',
      );
      vm.edit('fix the build');
      feed.ctrl.add([onMachine('m1', _withRun(agent('t1'), 'p1-1'))]);
      await settle();
      expect(backend.sent, ['fix the build']);
    });
  });

  group('the text of an unsure or refused message', () {
    final key = Drafts.keyOf('m1', 't1');

    Future<(ChatViewModel, FakeBackend, Drafts)> withDrafts() async {
      final backend = FakeBackend();
      final item = onMachine('m1', agent('t1', phase: Phase.working));
      final drafts = Drafts(MemoryPrefs());
      final vm = ChatViewModel(
        backend: backend,
        source: FakeSource([item]),
        initial: item,
        toasts: Toasts(),
        drafts: drafts,
      )..start();
      await settle();
      return (vm, backend, drafts);
    }

    test('an_unsure_message_is_kept_as_a_waiting_draft', () async {
      final (vm, backend, drafts) = await withDrafts();
      backend.sendError = const LinkError(LinkFailure.closed);
      vm.draft = 'deploy it';
      await vm.send();
      expect(drafts.entry(key).waiting.map((d) => d.text), ['deploy it']);
      await drafts.saved;
      expect(drafts.dirty, isFalse, reason: 'written down at once');
      expect(vm.restoreOffer, isNull, reason: 'its bubble offers it here');
    });

    test('its_echo_removes_the_kept_text', () async {
      final (vm, backend, drafts) = await withDrafts();
      backend.sendError = const Unconfirmed();
      vm.draft = 'deploy it';
      await vm.send();
      backend.controller.add(
        const ChatState().apply([userMsg('u1', 'deploy it')], cur(10)),
      );
      await settle();
      expect(vm.outbox, isEmpty);
      expect(drafts.entry(key).waiting, isEmpty);
    });

    test('a_retry_that_lands_removes_the_kept_text', () async {
      final (vm, backend, drafts) = await withDrafts();
      backend.sendError = const Unconfirmed();
      vm.draft = 'deploy it';
      await vm.send();
      backend.sendError = null;
      await vm.resend(vm.outbox.single.id);
      expect(drafts.entry(key).waiting, isEmpty);
    });

    test('a_refused_message_is_kept_until_taken_back', () async {
      final (vm, backend, drafts) = await withDrafts();
      backend.sendGate = Completer<void>();
      backend.sendError = const PromptShowing('Answer it from its card');
      vm.draft = 'hi';
      final done = vm.send();
      vm.draft = 'x';
      backend.sendGate!.complete();
      await done;
      expect(drafts.entry(key).waiting.map((d) => d.text), ['hi']);
      vm.draft = '';
      vm.takeBack(vm.outbox.single.id);
      expect(vm.draft, 'hi');
      expect(drafts.entry(key).waiting, isEmpty, reason: 'never twice');
    });

    test('a_new_chat_offers_the_kept_text_to_restore', () async {
      final (vm, backend, drafts) = await withDrafts();
      backend.sendError = const Unconfirmed();
      vm.draft = 'deploy it';
      await vm.send();
      vm.dispose();
      final item = onMachine('m1', agent('t1', phase: Phase.working));
      final again = ChatViewModel(
        backend: FakeBackend(),
        source: FakeSource([item]),
        initial: item,
        toasts: Toasts(),
        drafts: drafts,
      );
      expect(again.restoreOffer?.text, 'deploy it');
    });
  });
}
