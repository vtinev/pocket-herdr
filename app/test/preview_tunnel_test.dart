import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/services/preview_tunnel.dart';
import 'package:pocketdevdesk/data/wire/preview.dart';

/// The machine's end of one forwarded channel: the test plays the dev server.
class FakeChannel implements SSHSocket {
  FakeChannel() {
    _sink.stream.listen(
      (b) {
        received.addAll(b);
        _changed.add(null);
      },
      onDone: () {
        sinkClosed = true;
        _changed.add(null);
      },
    );
  }

  /// What the dev server sends; `close()` on it is the server's half-close.
  final fromMachine = StreamController<Uint8List>(onPause: () => pauses++);
  static int pauses = 0;

  /// Bytes that reached the machine.
  final received = <int>[];
  bool sinkClosed = false;
  bool destroyed = false;
  final _sink = StreamController<List<int>>();
  final _changed = StreamController<void>.broadcast();

  String get text => utf8.decode(received);

  /// Completes once [test] holds.
  Future<void> until(bool Function() test) async {
    while (!test()) {
      await _changed.stream.first;
    }
  }

  void send(String s) => fromMachine.add(Uint8List.fromList(utf8.encode(s)));

  @override
  Stream<Uint8List> get stream => fromMachine.stream;

  @override
  StreamSink<List<int>> get sink => _sink.sink;

  @override
  Future<void> get done => _sink.done;

  @override
  Future<void> close() async => destroy();

  @override
  void destroy() {
    destroyed = true;
    if (!fromMachine.isClosed) fromMachine.close();
    _changed.add(null);
  }

  @override
  Future<void> flush() async {}
}

/// Dials hand out fake channels in order; `fail` makes the next dials throw.
class FakeMachine {
  final dials = <(String, int)>[];
  final channels = <FakeChannel>[];
  bool fail = false;
  final _dialed = StreamController<void>.broadcast();

  Future<SSHSocket> dial(String host, int port) async {
    dials.add((host, port));
    if (fail) throw StateError('connect failed: Connection refused');
    final c = FakeChannel();
    channels.add(c);
    _dialed.add(null);
    return c;
  }

  /// The channel of the [n]th dial (the open's check is dial 0).
  Future<FakeChannel> channel(int n) async {
    while (channels.length <= n) {
      await _dialed.stream.first;
    }
    return channels[n];
  }
}

/// Everything the phone side reads, as text, and when it ended.
class Reader {
  Reader(this.socket) {
    socket.listen(
      (b) {
        bytes.addAll(b);
        _changed.add(null);
      },
      onDone: () {
        ended = true;
        _changed.add(null);
      },
      onError: (Object _) {
        ended = true;
        _changed.add(null);
      },
    );
  }

  final Socket socket;
  final bytes = <int>[];
  bool ended = false;
  final _changed = StreamController<void>.broadcast();

  String get text => utf8.decode(bytes);

  Future<void> until(bool Function() test) async {
    while (!test()) {
      await _changed.stream.first;
    }
  }
}

Future<Reader> connect(PreviewTunnel t) async =>
    Reader(await Socket.connect(InternetAddress.loopbackIPv4, t.localPort));

void main() {
  late FakeMachine machine;
  setUp(() => machine = FakeMachine());

  Future<PreviewTunnel> open(int port, {int maxConnections = 32}) =>
      PreviewTunnel.open(
        port: port,
        address: PreviewAddress.v4,
        dial: machine.dial,
        maxConnections: maxConnections,
      );

  test(
    'a_port_outside_1_to_65535_is_refused_before_anything_is_dialed',
    () async {
      for (final port in [0, -1, 65536]) {
        await expectLater(open(port), throwsA(isA<PreviewException>()));
      }
      expect(machine.dials, isEmpty);
    },
  );

  test('bytes_go_both_ways_to_the_address_asked_for', () async {
    final t = await PreviewTunnel.open(
      port: 5173,
      address: PreviewAddress.v6,
      dial: machine.dial,
    );
    addTearDown(t.close);
    final browser = await connect(t);
    final ch = await machine.channel(1);
    browser.socket.add(utf8.encode('GET / HTTP/1.1\r\n\r\n'));
    await ch.until(() => ch.text.contains('GET /'));
    ch.send('HTTP/1.1 200 OK\r\n\r\nhello');
    await browser.until(() => browser.text.contains('hello'));
    expect(machine.dials, everyElement(('::1', 5173)));
  });

  test('the_same_port_when_free_another_when_taken_or_privileged', () async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final free = probe.port;
    await probe.close();
    final a = await open(free);
    addTearDown(a.close);
    expect(a.localPort, free);

    // `free` is now held by `a`: a second tunnel for it gets another port.
    final b = await open(free);
    addTearDown(b.close);
    expect(b.localPort, isNot(free));

    final c = await open(80);
    addTearDown(c.close);
    expect(c.localPort, isNot(80));
    expect(c.localPort, greaterThanOrEqualTo(1024));
  });

  test('nothing_answering_on_the_machine_fails_the_open_in_words', () async {
    machine.fail = true;
    await expectLater(
      open(5173),
      throwsA(
        isA<PreviewException>().having(
          (e) => e.message,
          'message',
          contains('Nothing answers on port 5173'),
        ),
      ),
    );
  });

  test('concurrent_connections_each_get_their_own_channel', () async {
    final t = await open(5173);
    addTearDown(t.close);
    final one = await connect(t);
    final two = await connect(t);
    final c1 = await machine.channel(1);
    final c2 = await machine.channel(2);
    // Which browser socket got which channel depends on accept order: find out.
    one.socket.add(utf8.encode('one'));
    two.socket.add(utf8.encode('two'));
    await c1.until(() => c1.received.length == 3);
    await c2.until(() => c2.received.length == 3);
    expect({c1.text, c2.text}, {'one', 'two'});
    final forOne = c1.text == 'one' ? c1 : c2;
    final forTwo = c1.text == 'one' ? c2 : c1;
    forOne.send('to one');
    forTwo.send('to two');
    await one.until(() => one.text == 'to one');
    await two.until(() => two.text == 'to two');
    expect(t.connections, 2);
  });

  test('a_websocket_upgrade_keeps_the_connection_flowing_both_ways', () async {
    final t = await open(5173);
    addTearDown(t.close);
    final browser = await connect(t);
    final ch = await machine.channel(1);
    browser.socket.add(
      utf8.encode(
        'GET /hmr HTTP/1.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n',
      ),
    );
    await ch.until(() => ch.text.endsWith('\r\n\r\n'));
    ch.send('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\r\n');
    await browser.until(() => browser.text.contains('101'));
    // Frames after the upgrade, both ways, on the same connection.
    for (var i = 0; i < 3; i++) {
      ch.send('update $i;');
      browser.socket.add(utf8.encode('ping $i;'));
    }
    await browser.until(() => browser.text.endsWith('update 2;'));
    await ch.until(() => ch.text.endsWith('ping 2;'));
    expect(browser.ended, isFalse);
  });

  test('a_failed_forward_drops_that_connection_and_the_tunnel_stays', () async {
    final t = await open(5173);
    addTearDown(t.close);
    machine.fail = true;
    final lost = await connect(t);
    await lost.until(() => lost.ended);
    expect(lost.bytes, isEmpty);
    machine.fail = false;
    final next = await connect(t);
    final ch = await machine.channel(1);
    ch.send('ok');
    await next.until(() => next.text == 'ok');
  });

  test('half_close_from_the_browser_still_delivers_the_answer', () async {
    final t = await open(5173);
    addTearDown(t.close);
    final browser = await connect(t);
    final ch = await machine.channel(1);
    browser.socket.add(utf8.encode('request'));
    await browser.socket.flush();
    await browser.socket.close(); // write side only: the read side stays open
    await ch.until(() => ch.sinkClosed);
    expect(ch.text, 'request');
    ch.send('answer');
    await ch.fromMachine.close(); // the server's half-close
    await browser.until(() => browser.ended);
    expect(browser.text, 'answer');
    await ch.until(() => ch.destroyed);
  });

  test('a_slow_browser_pauses_the_machine_side', () async {
    final t = await open(5173);
    addTearDown(t.close);
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      t.localPort,
    );
    addTearDown(socket.destroy);
    // The browser reads nothing: the phone's socket fills and the channel must pause.
    final reading = socket.listen((_) {})..pause();
    addTearDown(reading.cancel);
    final ch = await machine.channel(1);
    FakeChannel.pauses = 0;
    final chunk = Uint8List(1 << 20);
    var sent = 0;
    while (FakeChannel.pauses == 0 && sent < 512) {
      ch.fromMachine.add(chunk);
      sent++;
      await Future<void>.delayed(Duration.zero);
    }
    expect(
      FakeChannel.pauses,
      greaterThan(0),
      reason: 'sent $sent MiB unpaused',
    );
  });

  test('connections_over_the_bound_are_refused', () async {
    final t = await open(5173, maxConnections: 2);
    addTearDown(t.close);
    final one = await connect(t);
    final two = await connect(t);
    await machine.channel(2);
    final three = await connect(t);
    await three.until(() => three.ended);
    expect(t.connections, 2);
    expect(machine.channels, hasLength(3), reason: 'the check and two');
    expect(one.ended || two.ended, isFalse);
  });

  test('activity_per_connection_and_close_ends_everything', () async {
    final t = await open(5173);
    var seen = 0;
    var done = false;
    t.activity.listen((_) => seen++, onDone: () => done = true);
    final browser = await connect(t);
    final ch = await machine.channel(1);
    expect(seen, 1);
    await t.close();
    await browser.until(() => browser.ended);
    expect(ch.destroyed, isTrue);
    expect(done, isTrue);
    await expectLater(
      Socket.connect(InternetAddress.loopbackIPv4, t.localPort),
      throwsA(isA<SocketException>()),
    );
    await t.close(); // twice is fine
  });

  test('an_open_connection_keeps_reporting_activity_until_it_ends', () async {
    final t = await PreviewTunnel.open(
      port: 5173,
      address: PreviewAddress.v4,
      dial: machine.dial,
      heartbeat: const Duration(milliseconds: 5),
    );
    addTearDown(t.close);
    final events = StreamIterator(t.activity);
    expect(t.beating, isFalse, reason: 'no connection, no heartbeat');
    final browser = await connect(t);
    // The connection's own event, then heartbeats while it stays open.
    for (var i = 0; i < 3; i++) {
      expect(await events.moveNext(), isTrue);
    }
    expect(t.beating, isTrue);
    final ch = await machine.channel(1);
    browser.socket.destroy();
    // The dev server sees the end and closes its side too.
    await ch.until(() => ch.sinkClosed);
    await ch.fromMachine.close();
    while (t.connections > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(t.beating, isFalse, reason: 'the last connection stops it');
    await events.cancel();
  });
}
