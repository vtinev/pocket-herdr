import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/services/link.dart';
import '../../data/wire/preview.dart';

/// An open web preview: which machine and port, and the lease that holds its tunnel.
class PreviewSession {
  PreviewSession({
    required this.machineId,
    required this.machineName,
    required this.port,
    required this.lease,
  });

  final String machineId;
  final String machineName;
  final int port;
  final PreviewLease lease;

  /// What the browser opens: the phone's end of the tunnel.
  Uri get url => Uri.parse('http://127.0.0.1:${lease.localPort}/');

  /// The keep-alive service's line while it is open.
  String get serviceLine => 'Preview open: $machineName, port $port';
}

/// The app's one web preview. At most one is open: opening another closes the first. It
/// closes on [close], when its link goes, and after [idleAfter] without a browser
/// connection.
class PreviewController extends ChangeNotifier {
  PreviewController({
    required this.transportFor,
    this.idleAfter = const Duration(minutes: 10),
  });

  /// The preview side of a machine's link; null while it is not connected.
  final PreviewTransport? Function(String machineId) transportFor;

  /// With no browser connection for this long the preview closes (provisional).
  final Duration idleAfter;

  PreviewSession? _current;
  StreamSubscription<void>? _activity;
  Timer? _idle;
  int _opens = 0;

  /// The open preview, or null.
  PreviewSession? get current => _current;

  /// Opens a preview of [port] on a machine, closing the one open before. Throws
  /// [PreviewException] or [LinkError]; then nothing is left open.
  Future<PreviewSession> open({
    required String machineId,
    required String machineName,
    required int port,
    required PreviewAddress address,
  }) async {
    final mine = ++_opens;
    await close();
    final transport = transportFor(machineId);
    if (transport == null) {
      throw PreviewException('$machineName is not connected.');
    }
    final lease = await transport.openPreview(port, address);
    if (mine != _opens) {
      // A newer open started while this one waited: the newer one wins.
      await lease.close();
      throw const PreviewException('Another preview was opened.');
    }
    final session = PreviewSession(
      machineId: machineId,
      machineName: machineName,
      port: port,
      lease: lease,
    );
    _current = session;
    _activity = lease.activity.listen(
      (_) => _armIdle(),
      onDone: () => _ended(session),
    );
    _armIdle();
    notifyListeners();
    return session;
  }

  void _armIdle() {
    _idle?.cancel();
    _idle = Timer(idleAfter, () => unawaited(close()));
  }

  /// Closes the open preview, if any. Safe to call twice.
  Future<void> close() async {
    final session = _current;
    if (session == null) return;
    _ended(session);
    await session.lease.close();
  }

  void _ended(PreviewSession session) {
    if (!identical(_current, session)) return;
    _current = null;
    _idle?.cancel();
    _idle = null;
    unawaited(_activity?.cancel());
    _activity = null;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }
}
