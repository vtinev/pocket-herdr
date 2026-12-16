import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/services/cache_store.dart';
import '../../data/services/notifier.dart';
import '../../data/wire/agent.dart';
import 'notify_policy.dart';

/// Settings › Notifications and the watch behind it. While it is on and an agent is
/// working or needs the person, the app keeps its links open in the background behind
/// a quiet "Watching N agents" service; once nothing is busy it stops, and the links
/// close ([onIdleInBackground]).
class NotifyController extends ChangeNotifier with WidgetsBindingObserver {
  NotifyController({
    required this.notifier,
    required this.source,
    required this.prefs,
    this.onIdleInBackground,
    this.clock = DateTime.now,
  });

  final Notifier notifier;
  final AgentsSource source;
  final PrefStore prefs;
  final VoidCallback? onIdleInBackground;
  final DateTime Function() clock;

  static const _enabledKey = 'notify.enabled';
  static const _finishedKey = 'notify.finished';
  static const _failuresKey = 'notify.failures';
  static const _batteryKey = 'notify.battery_asked';

  bool enabled = false;
  bool finished = false;
  bool failures = false;

  /// Why it is off after being turned on: the permission was refused.
  String? refused;

  NotifyPolicy _policy = NotifyPolicy();
  List<MachineAgent> _last = const [];
  bool _foreground = true;
  bool _watching = false;
  String? _watchText;
  StreamSubscription<List<MachineAgent>>? _sub;

  /// The service's line for an open preview, or null.
  String? _preview;

  /// Busy: an agent is working or needs the person, as last known. A stale one counts:
  /// a link that drops for a moment in the background must keep reconnecting behind the
  /// service, not close until the app is opened again.
  bool get _busy => _last.any(
    (a) =>
        a.agent.kind != AgentKind.shell &&
        (a.agent.phase == Phase.working || a.agent.phase == Phase.needsYou),
  );

  /// Whether links should stay open when the app goes to the background.
  bool get shouldWatch => enabled && _busy;

  Future<void> load() async {
    enabled = await prefs.read(_enabledKey) == '1';
    finished = await prefs.read(_finishedKey) == '1';
    failures = await prefs.read(_failuresKey) == '1';
    _policy = _newPolicy();
    notifyListeners();
  }

  NotifyPolicy _newPolicy() =>
      NotifyPolicy(finished: finished, failures: failures);

  void start() {
    _sub = source.agents.listen((list) {
      _last = list;
      unawaited(_apply());
    });
  }

  Future<void> setEnabled(bool on) async {
    refused = null;
    if (on && !await notifier.requestPermission()) {
      refused =
          'Notifications are turned off for PocketDevDesk in Android settings.';
      enabled = false;
      notifyListeners();
      return;
    }
    enabled = on;
    _policy = _newPolicy();
    notifyListeners();
    await prefs.write(_enabledKey, on ? '1' : '0');
    if (on && await prefs.read(_batteryKey) != '1') {
      await prefs.write(_batteryKey, '1');
      await notifier.askBatteryExemption();
    }
    await _apply();
  }

  /// Shows [line] in the keep-alive service while a preview is open, with a Close
  /// button, whether or not notifications are on; null when it has closed.
  Future<void> setPreview(String? line) async {
    if (line == _preview) return;
    _preview = line;
    await _apply();
  }

  Future<void> setFinished(bool on) async {
    finished = on;
    _policy = _newPolicy();
    notifyListeners();
    await prefs.write(_finishedKey, on ? '1' : '0');
  }

  Future<void> setFailures(bool on) async {
    failures = on;
    _policy = _newPolicy();
    notifyListeners();
    await prefs.write(_failuresKey, on ? '1' : '0');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg == _foreground) return;
    _foreground = fg;
    unawaited(_apply());
  }

  Future<void> _apply() async {
    if (enabled) {
      for (final a in _policy.update(_last, clock(), foreground: _foreground)) {
        switch (a) {
          case final Show s:
            await notifier.show(s);
          case Cancel(:final key):
            await notifier.cancel(key);
        }
      }
    }
    final watch = enabled && !_foreground && _busy;
    final parts = [?_preview, if (watch) _watchLine()];
    if (parts.isNotEmpty) {
      final text = parts.join(' · ');
      if (!_watching || text != _watchText) {
        _watching = true;
        _watchText = text;
        await notifier.startWatching(text, closeAction: _preview != null);
      }
    } else if (_watching) {
      await _stop();
      if (!_foreground) onIdleInBackground?.call();
    }
  }

  String _watchLine() {
    final n = _last
        .where(
          (a) =>
              a.agent.kind != AgentKind.shell &&
              !a.stale &&
              a.agent.phase != Phase.idle,
        )
        .length;
    return 'Watching $n agent${n == 1 ? '' : 's'}';
  }

  Future<void> _stop() async {
    _watching = false;
    _watchText = null;
    await notifier.stopWatching();
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }
}
