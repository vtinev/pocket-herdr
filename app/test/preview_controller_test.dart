import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/wire/preview.dart';
import 'package:pocketdevdesk/ui/chat/preview_controller.dart';

/// One lease the test controls: its activity, and how often it was closed.
class FakeLease {
  FakeLease(int localPort) {
    lease = PreviewLease(
      localPort: localPort,
      activity: activity.stream,
      closer: () async {
        closes++;
        if (!activity.isClosed) await activity.close();
      },
    );
  }

  final activity = StreamController<void>.broadcast();
  late final PreviewLease lease;
  int closes = 0;
}

class FakeTransport implements PreviewTransport {
  final opens = <(int, PreviewAddress)>[];
  final leases = <FakeLease>[];
  PreviewException? failWith;

  /// When set, opens wait for it.
  Completer<void>? gate;

  @override
  Future<PreviewLease> openPreview(int port, PreviewAddress address) async {
    opens.add((port, address));
    if (gate case final g?) await g.future;
    if (failWith case final e?) throw e;
    final l = FakeLease(10000 + port);
    leases.add(l);
    return l.lease;
  }
}

void main() {
  late FakeTransport transport;
  late PreviewController c;
  late int changes;

  setUp(() {
    transport = FakeTransport();
    c = PreviewController(transportFor: (id) => id == 'm' ? transport : null);
    changes = 0;
    c.addListener(() => changes++);
  });

  Future<PreviewSession> open(int port) => c.open(
    machineId: 'm',
    machineName: 'WSL',
    port: port,
    address: PreviewAddress.v4,
  );

  test('open_gives_the_url_and_the_service_line', () async {
    final s = await open(5173);
    expect(transport.opens, [(5173, PreviewAddress.v4)]);
    expect(s.url.toString(), 'http://127.0.0.1:15173/');
    expect(s.serviceLine, 'Preview open: WSL, port 5173');
    expect(c.current, same(s));
    expect(changes, 1);
  });

  test('a_second_preview_closes_the_first', () async {
    await open(5173);
    final second = await open(3000);
    expect(transport.leases.first.closes, 1);
    expect(transport.leases.last.closes, 0);
    expect(c.current, same(second));
  });

  test('close_closes_the_lease_once_and_twice_is_fine', () async {
    await open(5173);
    await c.close();
    await c.close();
    expect(transport.leases.single.closes, 1);
    expect(c.current, isNull);
    expect(changes, 2);
  });

  test('losing_the_link_ends_the_preview', () async {
    await open(5173);
    await transport.leases.single.activity.close(); // what a lost link does
    await pumpEventQueue();
    expect(c.current, isNull);
    expect(changes, 2);
  });

  test('a_failed_open_says_why_and_leaves_nothing_open', () async {
    transport.failWith = const PreviewException('Nothing answers on port 4000');
    await expectLater(
      open(4000),
      throwsA(
        isA<PreviewException>().having(
          (e) => e.message,
          'message',
          'Nothing answers on port 4000',
        ),
      ),
    );
    expect(c.current, isNull);
  });

  test('a_machine_that_is_not_connected_says_so', () async {
    await expectLater(
      c.open(
        machineId: 'other',
        machineName: 'Laptop',
        port: 5173,
        address: PreviewAddress.v4,
      ),
      throwsA(
        isA<PreviewException>().having(
          (e) => e.message,
          'message',
          'Laptop is not connected.',
        ),
      ),
    );
  });

  test('of_two_opens_in_flight_the_newer_wins', () async {
    transport.gate = Completer<void>();
    final first = open(5173);
    final second = open(3000);
    transport.gate!.complete();
    await expectLater(first, throwsA(isA<PreviewException>()));
    final s = await second;
    expect(c.current, same(s));
    expect(
      transport.leases.first.closes,
      1,
      reason: 'the older lease is closed',
    );
  });

  test('ten_minutes_without_a_connection_closes_it', () {
    fakeAsync((async) {
      unawaited(open(5173));
      async.flushMicrotasks();
      final lease = transport.leases.single;
      async.elapse(const Duration(minutes: 9, seconds: 59));
      expect(c.current, isNotNull);
      lease.activity.add(
        null,
      ); // a browser connection: the ten minutes start again
      async.elapse(const Duration(minutes: 9, seconds: 59));
      expect(c.current, isNotNull);
      async.elapse(const Duration(seconds: 2));
      expect(c.current, isNull);
      expect(lease.closes, 1);
    });
  });
}
