import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/models/chat_state.dart';
import 'package:pocketdevdesk/data/services/drafts.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_model.dart';
import 'package:pocketdevdesk/ui/chat/chat_view_models.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/ui/shell/toast.dart';

import 'support/chat_fakes.dart';
import 'support/home_fakes.dart';

/// Counts its disposals, to see each evicted chat disposed exactly once.
class _Counted extends ChatViewModel {
  _Counted({
    required super.backend,
    required super.source,
    required super.initial,
    required super.toasts,
    super.sendWhenReady,
    super.drafts,
  });

  int disposals = 0;

  @override
  void dispose() {
    disposals++;
    super.dispose();
  }
}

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

  test(
    'in_the_background_an_open_chat_drops_its_stream_and_keeps_its_page',
    () async {
      final vm = chats.open(item(Phase.idle));
      await pumpEventQueue();
      backend.controller.add(const ChatState(events: []));
      await pumpEventQueue();
      chats.didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(backend.controller.hasListener, isFalse);
      expect(
        vm.state.stale,
        isFalse,
        reason: 'the last page stays for the return',
      );
      chats.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(backend.controller.hasListener, isTrue);
      chats.close(vm);
      chats.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(
        backend.controller.hasListener,
        isFalse,
        reason: 'a left chat stays left',
      );
    },
  );

  test('a_new_agent_on_a_reused_address_gets_its_first_message', () async {
    final old = chats.open(item(Phase.idle));
    old.draft = 'old words';
    chats.close(old);
    final vm = chats.open(item(Phase.needsYou), sendWhenReady: 'fix the build');
    expect(vm.draft, 'fix the build');
    chats.close(vm);
  });

  group('memory', () {
    late List<_Counted> made;
    Drafts? drafts;
    late ChatViewModels kept;
    MachineAgent at(String t, {Phase phase = Phase.idle}) =>
        onMachine('m1', agent(t, phase: phase));

    setUp(() {
      made = [];
      drafts = null;
      final source = _Streamed([at('t0')], agents.stream);
      kept = ChatViewModels((initial, sendWhenReady) {
        final vm = _Counted(
          backend: backend,
          source: source,
          initial: initial,
          toasts: Toasts(),
          sendWhenReady: sendWhenReady,
          drafts: drafts,
        );
        made.add(vm);
        return vm;
      });
    });

    /// Opens and leaves chats t1..t9: nine clean chats.
    void cycleNine() {
      for (var i = 1; i <= 9; i++) {
        kept.close(kept.open(at('t$i')));
      }
    }

    test(
      'the_oldest_of_nine_clean_chats_is_built_again_a_recent_one_is_reused',
      () {
        for (var i = 0; i <= 8; i++) {
          kept.close(kept.open(at('t$i')));
        }
        final oldest = made.first;
        final recent = made.last;
        expect(oldest.disposals, 1);
        expect([for (final vm in made.skip(1)) vm.disposals], everyElement(0));
        final again = kept.open(at('t0'));
        expect(again, isNot(same(oldest)));
        expect(kept.open(at('t8')), same(recent));
        expect(oldest.disposals, 1, reason: 'disposed exactly once');
        kept.close(again);
      },
    );

    test('opening_a_chat_again_makes_it_the_most_recent', () {
      for (var i = 0; i <= 7; i++) {
        kept.close(kept.open(at('t$i')));
      }
      final t0 = made[0];
      final t1 = made[1];
      kept.close(kept.open(at('t0')));
      kept.close(kept.open(at('t8')));
      expect(t1.disposals, 1);
      expect(t0.disposals, 0);
    });

    test('a_chat_open_twice_and_closed_once_is_never_evicted', () {
      final vm = kept.open(at('t0')) as _Counted;
      kept.open(at('t0'));
      kept.close(vm);
      cycleNine();
      expect(vm.disposals, 0);
      expect(kept.open(at('t0')), same(vm));
    });

    test('unsaved_text_keeps_a_chat', () {
      final vm = kept.open(at('t0')) as _Counted;
      vm.edit('half typed');
      kept.close(vm);
      cycleNine();
      expect(vm.disposals, 0);
      expect(kept.open(at('t0')).draft, 'half typed');
    });

    test('text_already_on_disk_does_not_keep_a_chat_and_comes_back', () async {
      drafts = Drafts(MemoryPrefs());
      final vm = kept.open(at('t0')) as _Counted;
      vm.edit('half typed');
      kept.close(vm);
      await drafts!.saved;
      cycleNine();
      expect(vm.disposals, 1);
      final again = kept.open(at('t0'));
      expect(again, isNot(same(vm)));
      expect(again.draft, 'half typed');
    });

    test('photos_keep_a_chat', () {
      final vm = kept.open(at('t0')) as _Counted;
      vm.attachments.add(Attachment(name: 'a.png', bytes: Uint8List(1)));
      kept.close(vm);
      cycleNine();
      expect(vm.disposals, 0);
    });

    test('a_first_message_still_waiting_keeps_a_chat', () {
      final vm = kept.open(
        at('t0', phase: Phase.needsYou),
        sendWhenReady: 'go',
      ) as _Counted;
      kept.close(vm);
      cycleNine();
      expect(vm.disposals, 0);
    });

    test('a_message_of_uncertain_delivery_keeps_a_chat', () async {
      final vm = kept.open(at('t0')) as _Counted;
      backend.sendError = const Unconfirmed("Couldn't tell if it was sent");
      vm.edit('run the tests');
      await vm.send();
      backend.sendError = null;
      expect(vm.outbox.single.state, OutgoingState.unsure);
      kept.close(vm);
      cycleNine();
      expect(vm.disposals, 0);
      expect(kept.open(at('t0')).outbox.single.state, OutgoingState.unsure);
    });
  });
}
