import 'dart:async';
import 'dart:convert';

import 'link.dart';

/// JSON-RPC 2.0 over lines: ids, pending calls, notifications.
class JsonRpcPeer {
  JsonRpcPeer(Stream<String> lines, this._write) {
    _subscription = lines.listen(
      _onLine,
      onDone: _onClosed,
      onError: (Object _) => _onClosed(),
    );
  }

  final void Function(String line) _write;
  late final StreamSubscription<String> _subscription;
  final _pending = <int, Completer<Map<String, Object?>>>{};
  final _notifications = StreamController<RpcNotification>.broadcast();
  final _closed = Completer<void>();
  int _nextId = 1;

  /// No answer by then and the call fails as a dropped link: it may or may not have run.
  /// Longer than pocketd's slowest call (a mod may run 60 s); the keepalive catches a
  /// dead link sooner.
  static const callTimeout = Duration(seconds: 90);

  Stream<RpcNotification> get notifications => _notifications.stream;

  /// Completes when the other side hangs up.
  Future<void> get closed => _closed.future;

  Future<Map<String, Object?>> call(
    String method,
    Map<String, Object?> params,
  ) {
    if (_closed.isCompleted) {
      return Future.error(
        const LinkError(LinkFailure.closed, 'the connection is closed'),
      );
    }
    final id = _nextId++;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;
    final timer = Timer(callTimeout, () {
      if (_pending.remove(id) == null) return;
      completer.completeError(
        const LinkError(LinkFailure.closed, 'no answer from the machine'),
      );
    });
    completer.future.then<void>(
      (_) => timer.cancel(),
      onError: (Object _) => timer.cancel(),
    );
    _write(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }),
    );
    return completer.future;
  }

  void _onLine(String line) {
    final Object? message;
    try {
      message = jsonDecode(line);
    } on FormatException {
      return; // not for us: a stray line on the channel
    }
    if (message is! Map<String, Object?>) return;
    final id = message['id'];
    if (id is int) {
      final completer = _pending.remove(id);
      if (completer == null) return;
      final error = message['error'];
      if (error is Map<String, Object?>) {
        completer.completeError(
          RpcException(
            error['code']! as int,
            error['message']! as String,
            error['data'] as Map<String, Object?>?,
          ),
        );
      } else {
        completer.complete(
          (message['result'] as Map<String, Object?>?) ?? <String, Object?>{},
        );
      }
    } else if (message['method'] is String) {
      _notifications.add(
        RpcNotification(
          message['method']! as String,
          (message['params'] as Map<String, Object?>?) ?? <String, Object?>{},
        ),
      );
    }
  }

  void _onClosed() {
    if (_closed.isCompleted) return;
    _closed.complete();
    for (final c in _pending.values) {
      c.completeError(
        const LinkError(LinkFailure.closed, 'the connection closed'),
      );
    }
    _pending.clear();
    _notifications.close();
  }

  Future<void> close() async {
    await _subscription.cancel();
    _onClosed();
  }
}
