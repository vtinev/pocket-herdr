# 02a. Preview tunnel: the types and the forwarder (no SSH yet)

**Scope:** `app/lib/data/wire/preview.dart` (new), `app/lib/data/services/link.dart`,
`app/lib/data/services/preview_tunnel.dart` (new), `app/test/preview_tunnel_test.dart` (new).
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §A, second checkbox ("Tunnel"),
first half: the types every later plan uses and the forwarder itself, tested with fake SSH
channels and real loopback sockets. Plan 02b wires it into the SSH worker.
Names come from `00-contracts.md`: `PreviewTransport.openPreview(int port, PreviewAddress
address)`, `PreviewLease {localPort, close(), activity}`, `enum PreviewAddress { v4, v6 }` in
`app/lib/data/wire/preview.dart`. This plan adds two names the contracts file does not list:
`PreviewException` (link.dart) and `PreviewTunnel` / `PreviewDial` (preview_tunnel.dart).
Plan 04 adds `PreviewPort` to `wire/preview.dart`; do not add it here.

**Prerequisites:** none (independent of plan 01). Proof the starting point is as expected
(must print `ok`):

```sh
grep -q 'abstract interface class Link {' app/lib/data/services/link.dart && ! test -e app/lib/data/wire/preview.dart && ! grep -q PreviewTransport app/lib/data/services/link.dart && echo ok
```

## Behaviour (rules)

1. `PreviewAddress` has exactly two values, `v4` (host `127.0.0.1`) and `v6` (host `::1`).
   Why: the address the tunnel connects to on the machine is never a string from the screen.
2. `PreviewTunnel.open` refuses a port outside 1–65535 with `PreviewException` BEFORE it
   dials anything.
3. FIRST it dials the machine once (`dial(address.host, port)`) and drops that channel; if the
   dial throws, `open` throws `PreviewException('Nothing answers on port <port>: <error>')`.
   THEN it binds a `ServerSocket` on the phone's `InternetAddress.loopbackIPv4`: on the same
   port number when that port is at least 1024 and free, otherwise on port 0 (the system
   picks). A failing port-0 bind throws `PreviewException("Couldn't listen on the phone: ...")`.
4. Each accepted connection: if the tunnel is closed or already holds `maxConnections`
   (default 32) connections, it is destroyed at once. Otherwise one event goes on `activity`,
   a fresh channel is dialed for it, and bytes are copied both ways with `addStream`
   (backpressure: a slow side pauses the other). A dial that fails destroys only that
   connection; the tunnel keeps listening.
4b. Heartbeat: while at least one connection is open, `activity` also gets one event per
   `heartbeat` (default 1 minute, a parameter so the test can make it 5 ms); the timer
   starts with the first open connection and stops with the last, and on `close()`.
   Why: plan 03 closes a preview after 10 minutes without activity; a page that keeps one
   connection open (keep-alive, a hot-reload WebSocket) is in use and must not be closed.
5. Half-close: when one side ends its stream, the other side's write half is closed and the
   other direction keeps flowing; when both directions have ended (or either errors) both
   ends are destroyed and the connection leaves the set.
6. `close()` destroys every connection, closes the listener and closes `activity` (its done
   event means "this tunnel has ended"; the close of `activity` is not awaited, so a paused
   listener cannot hold `close()`). A second `close()` does nothing. The tunnel never
   reopens by itself. A listener error or end also closes it.
7. `PreviewLease` is a plain holder: `localPort`, `activity` (done when the preview ended for
   any reason) and `close()` which calls the function it was built with.

Tests run with real loopback sockets on the phone side and fake channels on the machine side;
they use `test()` (not `testWidgets`, whose fake clock would stall real sockets). Every wait is
on an event (`until(...)`) or polls a condition, never a fixed sleep. All 12 tests below were run against exactly this
code on 2026-12-14 and pass; the backpressure test was checked to FAIL when the copy
machine→phone uses `listen(local.add)` instead of `addStream`.

## Steps

- [x] 1. **Add the failing test file.** Create `app/test/preview_tunnel_test.dart` with exactly
  this content:

```dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/services/preview_tunnel.dart';
import 'package:pocket_herdr/data/wire/preview.dart';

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
```

  Check: it fails to compile (the imports do not exist yet):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/preview_tunnel_test.dart) ; echo "exit=$?  (expected: non-zero, compile errors)"
```

- [x] 2. **The address enum.** Create `app/lib/data/wire/preview.dart` with exactly:

```dart
/// Which loopback address on the machine a preview connects to. Never a string from the
/// screen: only these two can be reached.
enum PreviewAddress {
  v4('127.0.0.1'),
  v6('::1');

  const PreviewAddress(this.host);

  /// The address as the machine's SSH server takes it.
  final String host;
}
```

  Check: `grep -q "v6('::1')" app/lib/data/wire/preview.dart`.

- [x] 3. **The transport types.** In `app/lib/data/services/link.dart`:
  - add `import '../wire/preview.dart';` after the existing first line
    `import '../models/machine_profile.dart';`
  - at the very end of the file, after the closing `}` of `abstract interface class Link`
    (which ends with `  Future<void> close();` and `}`), append:

```dart

/// A preview could not be opened. [message] says what failed, in words for the person.
class PreviewException implements Exception {
  const PreviewException(this.message);

  final String message;

  @override
  String toString() => 'PreviewException($message)';
}

/// Opens web previews: a port on the phone's `127.0.0.1` forwarded to a port on the machine.
abstract interface class PreviewTransport {
  /// Throws [PreviewException] (bad port, nothing answering, nowhere to listen) or
  /// [LinkError] (not connected).
  Future<PreviewLease> openPreview(int port, PreviewAddress address);
}

/// One open preview. [activity] fires once per browser connection and once a minute while
/// any connection is open; it is done when the preview has ended for any reason: [close],
/// an error, or the link going away.
class PreviewLease {
  PreviewLease({
    required this.localPort,
    required this.activity,
    required this._closer,
  });

  /// The port on the phone's `127.0.0.1` that the browser opens.
  final int localPort;

  final Stream<void> activity;

  final Future<void> Function() _closer;

  /// Stops the preview. Safe to call twice.
  Future<void> close() => _closer();
}
```

  Note `required this._closer`: a private named parameter, which this Dart version allows; the
  caller writes `closer: ...`. Keep it as written (the analyzer's `prefer_initializing_formals`
  asks for exactly this form).

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter analyze lib/data/services/link.dart lib/data/wire/preview.dart)
```

- [x] 4. **The forwarder.** Create `app/lib/data/services/preview_tunnel.dart` with exactly:

```dart
import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../wire/preview.dart';
import 'link.dart' show PreviewException;

/// Opens one channel to `host:port` on the machine: `SSHClient.forwardLocal` in the app.
typedef PreviewDial = Future<SSHSocket> Function(String host, int port);

/// A listener on the phone's `127.0.0.1` whose every connection is forwarded, through its
/// own channel, to one port on the machine. It never reopens by itself.
class PreviewTunnel {
  PreviewTunnel._(
    this._server,
    this._dial,
    this._host,
    this._port,
    this._maxConnections,
    this._heartbeat,
  ) {
    _server.listen(_accept, onError: (Object _) => close(), onDone: close);
  }

  /// Checks that something answers on [port] on the machine, then listens on the phone.
  /// Throws [PreviewException] saying what failed.
  static Future<PreviewTunnel> open({
    required int port,
    required PreviewAddress address,
    required PreviewDial dial,
    int maxConnections = 32,
    Duration heartbeat = const Duration(minutes: 1),
  }) async {
    if (port < 1 || port > 65535) {
      throw PreviewException('Port $port is not between 1 and 65535.');
    }
    // FIRST one channel to the machine, so a port where nothing listens fails here.
    final SSHSocket probe;
    try {
      probe = await dial(address.host, port);
    } on Object catch (e) {
      throw PreviewException('Nothing answers on port $port: $e');
    }
    probe.destroy();
    // THEN the phone's side: the same port number when it is free and not privileged.
    ServerSocket? server;
    if (port >= 1024) {
      try {
        server = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
      } on SocketException {
        server = null;
      }
    }
    try {
      server ??= await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    } on SocketException catch (e) {
      throw PreviewException("Couldn't listen on the phone: ${e.message}");
    }
    return PreviewTunnel._(
      server,
      dial,
      address.host,
      port,
      maxConnections,
      heartbeat,
    );
  }

  final ServerSocket _server;
  final PreviewDial _dial;
  final String _host;
  final int _port;
  final int _maxConnections;
  final Duration _heartbeat;
  final _open = <_Forward>{};
  Timer? _beat;
  final _activity = StreamController<void>.broadcast();
  bool _closed = false;

  /// The port on the phone's `127.0.0.1` that the browser opens.
  int get localPort => _server.port;

  /// One event per accepted connection and one per heartbeat (a minute) while any
  /// connection is open; done when the tunnel has closed.
  Stream<void> get activity => _activity.stream;

  /// Connections being forwarded now.
  int get connections => _open.length;

  /// Whether the heartbeat runs (only while a connection is open).
  @visibleForTesting
  bool get beating => _beat != null;

  /// Starts the heartbeat with the first connection and stops it with the last.
  void _track() {
    if (_open.isEmpty || _closed) {
      _beat?.cancel();
      _beat = null;
    } else {
      _beat ??= Timer.periodic(_heartbeat, (_) => _activity.add(null));
    }
  }

  Future<void> _accept(Socket local) async {
    if (_closed || _open.length >= _maxConnections) {
      local.destroy();
      return;
    }
    _activity.add(null);
    final forward = _Forward(local);
    _open.add(forward);
    _track();
    try {
      forward.remote = await _dial(_host, _port);
    } on Object {
      // This connection fails; the tunnel stays for the next one.
      forward.destroy();
      _open.remove(forward);
      _track();
      return;
    }
    if (_closed) {
      forward.destroy();
      return;
    }
    await forward.run();
    _open.remove(forward);
    _track();
  }

  /// Stops listening and drops every connection. Safe to call twice.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _beat?.cancel();
    _beat = null;
    for (final f in _open) {
      f.destroy();
    }
    _open.clear();
    await _server.close();
    // Not awaited: a paused listener would hold the close forever.
    unawaited(_activity.close());
  }
}

/// One browser connection and its channel to the machine.
class _Forward {
  _Forward(this.local);

  final Socket local;
  SSHSocket? remote;

  /// Copies both ways until both directions have ended. `addStream` pauses the side that
  /// is read while the other is busy, so neither side buffers without bound.
  Future<void> run() async {
    final r = remote!;
    // Machine → phone. Its end half-closes the browser's side; the other way goes on.
    final down = local.addStream(r.stream).then((_) {
      unawaited(local.close().then((_) {}, onError: (Object _) {}));
    });
    // Phone → machine, the same.
    final up = r.sink.addStream(local).then((_) {
      unawaited(r.sink.close().then((_) {}, onError: (Object _) {}));
    });
    try {
      await Future.wait([down, up], eagerError: true);
    } on Object {
      // Either side failed: both go.
    } finally {
      destroy();
    }
  }

  void destroy() {
    local.destroy();
    remote?.destroy();
  }
}
```

  Check: all 12 tests pass.

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/preview_tunnel_test.dart)
```

  If a test fails, fix `preview_tunnel.dart`, never the test. Do not add sleeps.

- [x] 5. **Format and analyze.** Run
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/data/wire/preview.dart lib/data/services/link.dart lib/data/services/preview_tunnel.dart test/preview_tunnel_test.dart)`
  then `(cd app && flutter analyze)`. It must say `No issues found!`. Fix any issue in the
  code; never add `// ignore:` comments. Then run the existing link users to prove nothing
  else moved: `(cd app && flutter test test/ssh_link_close_test.dart test/link_session_test.dart)`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/preview_tunnel_test.dart test/ssh_link_close_test.dart test/link_session_test.dart)
(cd app && dart format --output=none --set-exit-if-changed lib/data/wire/preview.dart lib/data/services/link.dart lib/data/services/preview_tunnel.dart test/preview_tunnel_test.dart)
(cd app && flutter analyze)
grep -q 'enum PreviewAddress' app/lib/data/wire/preview.dart
grep -q 'abstract interface class PreviewTransport' app/lib/data/services/link.dart
grep -q 'Future<PreviewLease> openPreview(int port, PreviewAddress address);' app/lib/data/services/link.dart
grep -q 'class PreviewException implements Exception' app/lib/data/services/link.dart
grep -q 'local.addStream(r.stream)' app/lib/data/services/preview_tunnel.dart
grep -q 'r.sink.addStream(local)' app/lib/data/services/preview_tunnel.dart
grep -q 'Timer.periodic(_heartbeat' app/lib/data/services/preview_tunnel.dart
! grep -rn 'ignore:' app/lib/data/services/preview_tunnel.dart app/test/preview_tunnel_test.dart
! grep -n 'PreviewPort' app/lib/data/wire/preview.dart
echo "plan 02a ok"
```
