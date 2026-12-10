import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/models/chat_state.dart';
import 'package:pocket_herdr/data/services/pocketd_client.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/ui/chat/chat_view_model.dart';
import 'package:pocket_herdr/ui/chat/chat_view_models.dart';
import 'package:pocket_herdr/data/repositories/agents_repository.dart';
import 'package:pocket_herdr/ui/shell/toast.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

class _Streamed extends FakeSource {
  _Streamed(super.list, this.stream);
  final Stream<List<MachineAgent>> stream;

  @override
  Stream<List<MachineAgent>> get agents => stream;
}

void main() {
  late FakeBackend backend;
  late StreamController<List<MachineAgent>> agents;
  late ChatViewModels chats;
  MachineAgent item(Phase p) => onMachine('m1', agent('t1', phase: p));

  setUp(() {
    backend = FakeBackend();
    agents = StreamController<List<MachineAgent>>.broadcast();
    final source = _Streamed([item(Phase.idle)], agents.stream);
    chats = ChatViewModels(
      (initial, sendWhenReady) => ChatViewModel(
        backend: backend,
        source: source,
        initial: initial,
        toasts: Toasts(),
        sendWhenReady: sendWhenReady,
      ),
    );
  });

  test('leaving_a_chat_keeps_its_draft_and_unsure_messages', () async {
    final vm = chats.open(item(Phase.idle));
    backend.sendError = const Unconfirmed("Couldn't tell if it was sent");
    vm.draft = 'run the tests';
    await vm.send();
    vm.draft = 'half typed';
    chats.close(vm);
    expect(backend.controller.hasListener, isFalse, reason: 'no chat stream');
    final again = chats.open(item(Phase.idle));
    expect(again.draft, 'half typed');
    expect(again.outbox.single.state, OutgoingState.unsure);
    expect(backend.controller.hasListener, isTrue);
    chats.close(again);
  });

  test(
    'a_first_message_goes_once_the_agent_is_ready_even_if_the_chat_was_left',
    () async {
      final vm = chats.open(
        item(Phase.needsYou),
        sendWhenReady: 'fix the build',
      );
      chats.close(vm);
      agents.add([item(Phase.needsYou)]);
      await pumpEventQueue();
      expect(backend.sent, isEmpty, reason: 'not into a trust prompt');
      agents.add([item(Phase.idle)]);
      await pumpEventQueue();
      agents.add([item(Phase.idle)]);
      await pumpEventQueue();
      expect(backend.sent, ['fix the build']);
    },
  );

  test('a_sent_message_cancels_the_waiting_first_message', () async {
    final vm = chats.open(item(Phase.needsYou), sendWhenReady: 'fix the build');
    await vm.send();
    vm.draft = 'half';
    agents.add([item(Phase.idle)]);
    await pumpEventQueue();
    expect(backend.sent, ['fix the build'], reason: 'the half draft stays put');
    expect(vm.draft, 'half');
    chats.close(vm);
  });

  test('in_the_background_an_open_chat_drops_its_stream_and_keeps_its_page', () async {
    final vm = chats.open(item(Phase.idle));
    await pumpEventQueue();
    backend.controller.add(const ChatState(events: []));
    await pumpEventQueue();
    chats.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(backend.controller.hasListener, isFalse);
    expect(vm.state.stale, isFalse, reason: 'the last page stays for the return');
    chats.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(backend.controller.hasListener, isTrue);
    chats.close(vm);
    chats.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(backend.controller.hasListener, isFalse, reason: 'a left chat stays left');
  });

  test('a_new_agent_on_a_reused_address_gets_its_first_message', () async {
    final old = chats.open(item(Phase.idle));
    old.draft = 'old words';
    chats.close(old);
    final vm = chats.open(item(Phase.needsYou), sendWhenReady: 'fix the build');
    expect(vm.draft, 'fix the build');
    chats.close(vm);
  });
}
