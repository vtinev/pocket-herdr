import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../data/services/incoming_share.dart';

/// Shows waiting shares one at a time, oldest first, and never over a popup such as an
/// approval sheet. A share left with Back stays pending and comes back on the next resume.
class ShareFlow with WidgetsBindingObserver {
  ShareFlow({
    required this.source,
    required this.present,
    required this.routeIsQuiet,
  });

  final ShareSource source;

  /// Shows one share; completes when the person has dealt with it or left it.
  final Future<void> Function(ShareReceipt) present;

  /// Nothing (a sheet, a dialog) is on top of the page.
  final bool Function() routeIsQuiet;

  /// Shown in this run: not shown again until the next resume (or never, once acknowledged).
  final _shown = <String>{};
  StreamSubscription<void>? _sub;
  bool _busy = false;
  bool _again = false;
  bool _disposed = false;

  void start() {
    _sub = source.changes.listen((_) => check());
    WidgetsBinding.instance.addObserver(this);
    check();
  }

  void dispose() {
    _disposed = true;
    unawaited(_sub?.cancel());
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _shown.clear();
    check();
  }

  /// Looks for a share to show, now that something may have changed.
  void check() => unawaited(_check());

  Future<void> _check() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        if (_disposed || !routeIsQuiet()) return;
        final next = (await source.pending())
            .where((r) => !_shown.contains(r.id))
            .firstOrNull;
        if (next == null || _disposed || !routeIsQuiet()) continue;
        _shown.add(next.id);
        await present(next);
        // A later one may be waiting.
        _again = true;
      } while (_again);
    } finally {
      _busy = false;
    }
  }
}
