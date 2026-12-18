import 'dart:async';

import 'package:flutter/widgets.dart';

import '../models/machine_profile.dart';
import '../services/cache_store.dart';
import '../services/link.dart';
import '../services/pocketd_client.dart';
import '../wire/agent.dart';

/// What the agents list needs to know about machines. [MachinesRepository] is the real one.
abstract interface class MachineFeed {
  List<MachineProfile> get machines;
  Stream<void> get changes;
  PocketdClient? clientFor(String id);
  Map<String, LinkState> get linkStates;
  Stream<Map<String, LinkState>> get links;
}

/// An agent and where it lives. [stale] means the phone is showing a saved or
/// out-of-contact copy: it may be shown, never answered.
class MachineAgent {
  const MachineAgent({
    required this.machineId,
    required this.machineName,
    required this.agent,
    required this.stale,
    this.offlineReason,
    this.seenAt,
  });

  final String machineId;
  final String machineName;
  final Agent agent;
  final bool stale;
  final String? offlineReason;

  /// When its machine stopped being live, if that happened while the app watched.
  final DateTime? seenAt;
}

/// What the home list reads and acts on.
abstract interface class AgentsSource {
  Stream<List<MachineAgent>> get agents;
  Future<void> answer(MachineAgent agent, String choiceId);
  Future<void> answerMany(MachineAgent agent, List<String> choiceIds);

  /// Names of connected machines whose Ovchar is not running: their agents are not
  /// missing, Ovchar is.
  List<String> get ovcharDown;
}

/// Every machine's agents in one list. Starts from the saved copy, goes live per
/// machine as its snapshot arrives, and stops listening while the app is in the background.
class AgentsRepository with WidgetsBindingObserver implements AgentsSource {
  AgentsRepository({
    required this.feed,
    required this.cache,
    this.clock = DateTime.now,
  });

  final DateTime Function() clock;

  /// When each machine stopped being live; gone while it is live again.
  final _seenAt = <String, DateTime>{};
  final _wasLive = <String>{};

  final MachineFeed feed;
  final CacheStore cache;

  final _byMachine = <String, Map<String, Agent>>{};
  final _live = <String>{};

  @override
  List<String> get ovcharDown => [
    for (final m in feed.machines)
      if (feed.linkStates[m.id] == LinkState.ready &&
          (feed.clientFor(m.id)?.down.contains('ovchar') ?? false))
        m.name,
  ];
  final _subs = <String, StreamSubscription<AgentsChanged>>{};

  /// The client each subscription in [_subs] listens to.
  final _subClients = <String, PocketdClient>{};
  final _starting = <String>{};
  final _failed = <String>{};
  final _out = StreamController<List<MachineAgent>>.broadcast();
  List<MachineAgent> _last = const [];
  bool _paused = false;
  bool _saving = false;
  bool _dirty = false;

  /// The current list first, then every change. Each listener gets its own feed, so
  /// nothing emitted between "first value" and "subscribed" is lost.
  @override
  Stream<List<MachineAgent>> get agents {
    late final StreamController<List<MachineAgent>> c;
    StreamSubscription<List<MachineAgent>>? sub;
    c = StreamController<List<MachineAgent>>(
      onListen: () {
        c.add(_last);
        sub = _out.stream.listen(c.add);
      },
      onCancel: () => sub?.cancel(),
    );
    return c.stream;
  }

  Future<void> start() async {
    final saved = await cache.load();
    for (final m in feed.machines) {
      _byMachine[m.id] = {
        for (final a in saved[m.id] ?? const <Agent>[]) a.terminal: a,
      };
    }
    _emit();
    feed.changes.listen((_) => _sync());
    feed.links.listen((_) => _sync());
    WidgetsBinding.instance.addObserver(this);
    await _sync();
  }

  /// True while notifications watch agents: the feed then stays live in the
  /// background.
  bool Function()? keepAlive;

  /// Whether the live feed is stopped (in the background, nothing watching).
  bool get paused => _paused;

  /// Stops the live feed; the list stays, marked stale.
  void pauseFeed() {
    _paused = true;
    for (final s in _subs.values) {
      unawaited(s.cancel());
    }
    _subs.clear();
    _subClients.clear();
    _live.clear();
    _emit();
  }

  /// Starts the stopped feed again (a widget's refresh in the background); the
  /// caller stops it with [pauseFeed] when done.
  void resumeFeed() {
    if (!_paused) return;
    _paused = false;
    unawaited(_sync());
  }

  /// Completes once every machine is live, down or given up on, or after [limit].
  Future<void> settled({Duration limit = const Duration(seconds: 15)}) async {
    bool done() => feed.machines.every((m) {
      final s = feed.linkStates[m.id];
      return s == LinkState.attention ||
          s == LinkState.closed ||
          (s == LinkState.ready &&
              (_live.contains(m.id) || _failed.contains(m.id)));
    });
    // Reconnects begin a turn later: before that a machine still reads closed.
    await Future<void>.delayed(Duration.zero);
    if (done()) return;
    final c = Completer<void>();
    void check(Object? _) {
      if (done() && !c.isCompleted) c.complete();
    }

    final subs = [feed.links.listen(check), _out.stream.listen(check)];
    await c.future.timeout(limit, onTimeout: () {});
    for (final s in subs) {
      await s.cancel();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (!(keepAlive?.call() ?? false)) pauseFeed();
    } else if (state == AppLifecycleState.resumed && _paused) {
      _paused = false;
      unawaited(_sync());
    }
  }

  Future<void> _sync() async {
    final ids = {for (final m in feed.machines) m.id};
    for (final gone
        in _byMachine.keys.where((k) => !ids.contains(k)).toList()) {
      _byMachine.remove(gone);
      _live.remove(gone);
      _subClients.remove(gone);
      await _subs.remove(gone)?.cancel();
    }
    for (final id in ids) {
      _byMachine.putIfAbsent(id, () => {});
      if (_paused) continue;
      final state = feed.linkStates[id];
      final client = state == LinkState.ready ? feed.clientFor(id) : null;
      if (_subs.containsKey(id) && !identical(_subClients[id], client)) {
        // Not ready, or ready on another connection: the old feed is over.
        await _subs.remove(id)?.cancel();
        _subClients.remove(id);
        _live.remove(id);
      }
      if (client != null && !_subs.containsKey(id) && !_starting.contains(id)) {
        unawaited(_subscribe(id, client));
      }
    }
    _emit();
  }

  Future<void> _subscribe(String id, PocketdClient client) async {
    _starting.add(id);
    // Changes that arrive before the snapshot are older than it (pocketd's output is ordered):
    // applying them after would roll the snapshot back, so they are dropped.
    var snapshotApplied = false;
    final sub = client.agentChanges.listen((c) {
      if (!snapshotApplied) return;
      _apply(id, c);
      _emit();
    });
    try {
      final snapshot = await client.subscribeAgents();
      if (_paused ||
          !feed.machines.any((m) => m.id == id) ||
          !identical(feed.clientFor(id), client)) {
        await sub.cancel();
        return;
      }
      _byMachine[id] = {for (final a in snapshot) a.terminal: a};
      snapshotApplied = true;
      _subs[id] = sub;
      _subClients[id] = client;
      _live.add(id);
      _failed.remove(id);
    } on Object {
      await sub.cancel();
      _failed.add(id);
    } finally {
      _starting.remove(id);
      // The link changed while this subscribe was in flight: follow the new one.
      if (!_paused && !identical(feed.clientFor(id), client)) {
        unawaited(_sync());
      }
    }
    _emit();
    _scheduleSave();
  }

  void _apply(String id, AgentsChanged c) {
    final map = _byMachine.putIfAbsent(id, () => {});
    for (final a in c.upsert) {
      map[a.terminal] = a;
    }
    c.removed.forEach(map.remove);
    _scheduleSave();
  }

  void _emit() {
    final out = <MachineAgent>[];
    for (final m in feed.machines) {
      final live = _live.contains(m.id);
      if (live) {
        _seenAt.remove(m.id);
        _wasLive.add(m.id);
      } else if (_wasLive.remove(m.id) && !_paused) {
        // Only the machine dropping counts: the app's own hang-up in the
        // background says nothing about it.
        _seenAt[m.id] = clock();
      }
      final state = feed.linkStates[m.id];
      final reason = live
          ? null
          : switch (state) {
              LinkState.closed => 'Offline',
              LinkState.attention => 'Needs your attention',
              _ when _failed.contains(m.id) => "Couldn't load agents",
              _ => null,
            };
      for (final a in (_byMachine[m.id] ?? const <String, Agent>{}).values) {
        out.add(
          MachineAgent(
            machineId: m.id,
            machineName: m.name,
            agent: a,
            stale: !live,
            offlineReason: reason,
            seenAt: live ? null : _seenAt[m.id],
          ),
        );
      }
    }
    _last = out;
    _out.add(out);
  }

  /// Saves the live lists. Coalesced: bursts of changes write once.
  void _scheduleSave() {
    _dirty = true;
    if (_saving) return;
    _saving = true;
    unawaited(() async {
      try {
        while (_dirty) {
          _dirty = false;
          await cache.save({
            for (final e in _byMachine.entries) e.key: e.value.values.toList(),
          });
        }
      } finally {
        _saving = false;
      }
    }());
  }

  /// The client to answer [agent] with: only a live copy over a ready link. A link
  /// that just dropped gets "not live" (nothing sent), never an unsure answer.
  PocketdClient? _liveClient(MachineAgent agent) {
    if (agent.stale || feed.linkStates[agent.machineId] != LinkState.ready) {
      return null;
    }
    return feed.clientFor(agent.machineId);
  }

  @override
  Future<void> answer(MachineAgent agent, String choiceId) async {
    final ask = agent.agent.ask;
    final client = _liveClient(agent);
    if (ask == null || client == null) {
      throw StateError('This copy is not live, so it cannot answer.');
    }
    await client.answer(
      agent.agent.terminal,
      ask.id,
      choiceId,
      runId: agent.agent.runId,
    );
  }

  @override
  Future<void> answerMany(MachineAgent agent, List<String> choiceIds) async {
    final ask = agent.agent.ask;
    final client = _liveClient(agent);
    if (ask == null || client == null) {
      throw StateError('This copy is not live, so it cannot answer.');
    }
    await client.answerMany(
      agent.agent.terminal,
      ask.id,
      choiceIds,
      runId: agent.agent.runId,
    );
  }
}
