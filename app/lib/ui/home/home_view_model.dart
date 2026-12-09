import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/services/cache_store.dart';
import '../../data/services/pocketd_client.dart';
import '../../data/wire/agent.dart';
import '../../data/wire/ask.dart';
import '../shell/toast.dart';

enum SortMode {
  needsYou('Needs you'),
  projects('Projects'),
  machines('Machines');

  const SortMode(this.label);
  final String label;
}

class HomeSection {
  const HomeSection(this.title, this.items);
  final String title;
  final List<MachineAgent> items;
  int get count => items.length;
}

/// The home list: the agents of every machine, grouped by the chosen sort.
class HomeViewModel extends ChangeNotifier {
  HomeViewModel({
    required this.source,
    required this.prefs,
    required this.toasts,
  });

  static const _prefKey = 'home.sort';

  final AgentsSource source;
  final PrefStore prefs;
  final Toasts toasts;

  StreamSubscription<List<MachineAgent>>? _sub;
  List<MachineAgent> _agents = const [];
  List<HomeSection> _sections = const [];
  SortMode _mode = SortMode.needsYou;
  final _answering = <String>{};
  final _resolved = <String>{};

  SortMode get sortMode => _mode;
  set sortMode(SortMode m) {
    if (m == _mode) return;
    _mode = m;
    _rebuild();
    unawaited(prefs.write(_prefKey, m.name));
  }

  List<HomeSection> get sections => _sections;

  /// Read the saved sort and start following the agents.
  Future<void> load() async {
    final saved = await prefs.read(_prefKey);
    _mode = SortMode.values.firstWhere(
      (m) => m.name == saved,
      orElse: () => SortMode.needsYou,
    );
    _sub = source.agents.listen((a) {
      _agents = a;
      _rebuild();
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  static String _key(MachineAgent a) =>
      '${a.machineId}/${a.agent.terminal}/${a.agent.ask?.id}';

  /// The ask to show on a card: none once it has been answered or found gone.
  Ask? askFor(MachineAgent a) =>
      _resolved.contains(_key(a)) ? null : a.agent.ask;

  bool isAnswering(MachineAgent a) => _answering.contains(_key(a));

  Future<void> answer(MachineAgent a, String choiceId) async {
    final key = _key(a);
    if (a.stale) {
      toasts.show(
        '${a.machineName} is not reachable, so it cannot be answered.',
      );
      return;
    }
    if (!_answering.add(key)) return; // one answer at a time
    notifyListeners();
    try {
      await source.answer(a, choiceId);
      _resolved.add(key);
    } on PromptChanged {
      _resolved.add(key);
      toasts.show('Already answered at the desk');
    } on NoPrompt {
      _resolved.add(key);
      toasts.show('That prompt is gone');
    } on Object {
      toasts.show("Couldn't send the answer. Try again.");
    } finally {
      _answering.remove(key);
      notifyListeners();
    }
  }

  void _rebuild() {
    _sections = switch (_mode) {
      SortMode.needsYou => _byPhase(),
      SortMode.projects => _grouped((a) => _project(a.agent)),
      SortMode.machines => _grouped((a) => a.machineName),
    };
    notifyListeners();
  }

  static bool _needs(MachineAgent a) => a.agent.phase == Phase.needsYou;

  /// Needs-you oldest first (waiting longest), everything else newest first.
  static int _compare(MachineAgent a, MachineAgent b) {
    if (_needs(a) != _needs(b)) return _needs(a) ? -1 : 1;
    final byTime = _needs(a)
        ? a.agent.phaseSinceMs.compareTo(b.agent.phaseSinceMs)
        : b.agent.phaseSinceMs.compareTo(a.agent.phaseSinceMs);
    return byTime != 0 ? byTime : a.agent.terminal.compareTo(b.agent.terminal);
  }

  List<HomeSection> _byPhase() {
    List<MachineAgent> pick(bool Function(Phase) test) => [
      for (final a in _agents)
        if (test(a.agent.phase)) a,
    ]..sort(_compare);
    final idle =
        pick(
          (p) =>
              p == Phase.idle ||
              p == Phase.done ||
              p == Phase.error ||
              p == Phase.unknown,
        )..sort((a, b) {
          final r = _idleRank(a.agent.phase)
              .compareTo(_idleRank(b.agent.phase));
          return r != 0 ? r : _compare(a, b);
        });
    return [
      HomeSection('Needs you', pick((p) => p == Phase.needsYou)),
      HomeSection('Working', pick((p) => p == Phase.working)),
      HomeSection('Idle', idle),
    ].where((s) => s.items.isNotEmpty).toList();
  }

  /// Idle first, then done and error; unknown is last because the phone cannot vouch for it.
  static int _idleRank(Phase p) => p == Phase.unknown ? 1 : 0;

  List<HomeSection> _grouped(String Function(MachineAgent) keyOf) {
    final groups = <String, List<MachineAgent>>{};
    for (final a in _agents) {
      (groups[keyOf(a)] ??= []).add(a);
    }
    final sections = [
      for (final e in groups.entries)
        HomeSection(e.key, e.value..sort(_compare)),
    ];
    sections.sort((a, b) {
      final an = a.items.any(_needs), bn = b.items.any(_needs);
      if (an != bn) return an ? -1 : 1;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return sections;
  }

  static String _project(Agent a) {
    final path = (a.projectRoot ?? a.cwd).replaceAll(RegExp(r'/+$'), '');
    final name = path.split('/').last;
    return name.isEmpty ? '/' : name;
  }
}
