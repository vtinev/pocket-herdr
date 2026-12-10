import 'dart:async';

/// How often a link is pinged, and how long a ping may wait for its reply.
const keepAliveInterval = Duration(seconds: 15);
const keepAliveTimeout = Duration(seconds: 15);

/// Pings every [keepAliveInterval]; a ping not answered within [keepAliveTimeout] (a
/// half-open link after a wifi → cellular switch) calls [dead] once. Returns a stop.
void Function() keepAlive(Future<void> Function() ping, void Function() dead) {
  var stopped = false;
  late final Timer timer;
  timer = Timer.periodic(keepAliveInterval, (_) async {
    try {
      await ping().timeout(keepAliveTimeout);
    } on Object {
      if (stopped) return;
      stopped = true;
      timer.cancel();
      dead();
    }
  });
  return () {
    stopped = true;
    timer.cancel();
  };
}
