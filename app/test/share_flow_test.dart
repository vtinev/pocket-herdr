import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/services/incoming_share.dart';
import 'package:pocketdevdesk/ui/share/share_flow.dart';

class FakeShares implements ShareSource {
  final waiting = <ShareReceipt>[];
  final ctrl = StreamController<void>.broadcast();
  final acked = <String>[];

  @override
  Stream<void> get changes => ctrl.stream;

  @override
  Future<List<ShareReceipt>> pending() async => [...waiting];

  @override
  Future<void> acknowledge(String id) async {
    acked.add(id);
    waiting.removeWhere((r) => r.id == id);
  }
}

/// Lets the flow's awaits run.
Future<void> settle() => pumpEventQueue();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeShares shares;
  late List<String> shown;
  late Completer<void> open;
  var quiet = true;
  late ShareFlow flow;

  setUp(() {
    shares = FakeShares();
    shown = [];
    open = Completer();
    quiet = true;
    flow = ShareFlow(
      source: shares,
      routeIsQuiet: () => quiet,
      present: (r) {
        shown.add(r.id);
        return open.future;
      },
    );
  });
  tearDown(() => flow.dispose());

  void close() {
    final was = open;
    open = Completer();
    was.complete();
  }

  test('presents_one_at_a_time_oldest_first', () async {
    shares.waiting.addAll([
      const ShareReceipt(id: 'a', text: '1'),
      const ShareReceipt(id: 'b', text: '2'),
    ]);
    flow.start();
    await settle();
    expect(shown, ['a']);
    await shares.acknowledge('a');
    close();
    await settle();
    expect(shown, ['a', 'b']);
  });

  test('a_changed_event_while_open_does_not_stack', () async {
    shares.waiting.add(const ShareReceipt(id: 'a', text: '1'));
    flow.start();
    await settle();
    shares.ctrl.add(null);
    await settle();
    expect(shown, ['a']);
  });

  test('waits_while_a_popup_is_on_top_and_presents_after', () async {
    quiet = false;
    shares.waiting.add(const ShareReceipt(id: 'a', text: '1'));
    flow.start();
    await settle();
    expect(shown, isEmpty);
    quiet = true;
    flow.check();
    await settle();
    expect(shown, ['a']);
  });

  test('an_acknowledged_receipt_is_not_presented_again', () async {
    shares.waiting.add(const ShareReceipt(id: 'a', text: '1'));
    flow.start();
    await settle();
    await shares.acknowledge('a');
    close();
    await settle();
    flow.didChangeAppLifecycleState(AppLifecycleState.resumed);
    shares.ctrl.add(null);
    await settle();
    expect(shown, ['a']);
  });

  test('one_left_with_back_comes_back_on_resume', () async {
    shares.waiting.add(const ShareReceipt(id: 'a', text: '1'));
    flow.start();
    await settle();
    close();
    shares.ctrl.add(null);
    await settle();
    expect(shown, ['a'], reason: 'not straight back after Back');
    flow.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await settle();
    expect(shown, ['a', 'a']);
  });
}
