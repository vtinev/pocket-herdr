import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/services/home_widgets.dart';
import '../mods/mods_controller.dart';
import 'widget_feed.dart';

/// Keeps the home-screen widgets on what the app knows. It never polls: it writes when
/// the agents, the links, the mod strips or the theme change, and only what differs
/// from its last write (the "as of" minute included, so at most once a minute).
class HomeWidgetsController {
  HomeWidgetsController({
    required this.out,
    required this.source,
    required this.links,
    required this.live,
    required this.mods,
    required this.theme,
    this.clock = DateTime.now,
  });

  final HomeWidgets out;
  final AgentsSource source;

  /// Emits when any machine's link changes; [live] then says whether one is connected.
  final Stream<Object?> links;
  final bool Function() live;
  final ModsController mods;
  final Listenable theme;
  final DateTime Function() clock;

  List<MachineAgent>? _agents;
  final _last = <String, String>{};
  final _subs = <StreamSubscription<Object?>>[];

  void start() {
    _subs
      ..add(
        source.agents.listen((a) {
          _agents = a;
          _needsYou();
        }),
      )
      ..add(links.listen((_) => _needsYou()));
    mods.addListener(_mods);
    theme.addListener(_all);
  }

  void _all() {
    _needsYou();
    _mods();
  }

  void _needsYou() {
    final agents = _agents;
    if (agents == null) return;
    _write('needs_you', needsYouData(agents, live: live(), now: clock()));
  }

  void _mods() {
    // Never "no strips" before they were looked for.
    if (!mods.stripsRead) return;
    _write('mods', stripsData(mods.strips, now: clock()));
  }

  void _write(String name, Map<String, Object?> data) {
    final json = jsonEncode(data);
    if (_last[name] == json) return;
    _last[name] = json;
    // A widget that misses a write shows the one before, with its time.
    unawaited(out.write(name, data).catchError((Object _) {}));
  }

  void dispose() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    mods.removeListener(_mods);
    theme.removeListener(_all);
  }
}
