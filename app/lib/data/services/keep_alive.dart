import 'dart:async';

/// How often a link is pinged, and how long a ping may wait for its reply: long enough
/// for ~2 MB (an install or a photo) queued ahead of it on a weak uplink, so a dead
/// link is found within a minute.
const keepAliveInterval = Duration(seconds: 15);
const keepAliveTimeout = Duration(seconds: 45);

/// Pings every [keepAliveInterval]; a ping not answered within [keepAliveTimeout] (a
/// half-open link after a wifi → cellular switch) calls [dead] once. Returns a stop.
void Function() keepAlive(Future<void> Function() ping, void Function() dead) {
  var stopped = false;
  var waiting = false;
  late final Timer timer;
  timer = Timer.periodic(keepAliveInterval, (_) async {
    if (waiting) return; // one ping at a time
    waiting = true;
    try {
      await ping().timeout(keepAliveTimeout);
      waiting = false;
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
