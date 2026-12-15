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
