import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/services/cache_store.dart';
import '../../data/wire/agent.dart';
import '../../data/wire/ask.dart';
import '../shell/toast.dart';
import 'answerer.dart';
import 'ask_card.dart' show AskCard;

enum SortMode {
  needsYou('Needs you'),
  projects('Projects'),
  machines('Machines');

  const SortMode(this.label);
  final String label;
}

/// What a bulk answer did: how many went through, how many had changed at the desk, how many failed.
class BulkResult {
  const BulkResult({this.allowed = 0, this.changed = 0, this.failed = 0});
  final int allowed;
  final int changed;
  final int failed;

  String get summary => [
    'Allowed $allowed',
    if (changed > 0) '$changed had changed',
    if (failed > 0)
      "$failed couldn't be sent. Check the machine and try again.",
  ].join(' · ');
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
    Answerer? answerer,
  }) {
    _answerer = answerer ?? Answerer(source: source, toasts: toasts);
    _answerer.addListener(notifyListeners);
  }

  static const _prefKey = 'home.sort';

  final AgentsSource source;
  final PrefStore prefs;
  final Toasts toasts;

  StreamSubscription<List<MachineAgent>>? _sub;
  List<MachineAgent> _agents = const [];
  List<HomeSection> _sections = const [];
  SortMode _mode = SortMode.needsYou;

  SortMode get sortMode => _mode;
  set sortMode(SortMode m) {
    if (m == _mode) return;
    _mode = m;
    _rebuild();
    unawaited(prefs.write(_prefKey, m.name));
  }

  List<HomeSection> get sections => _sections;

  /// Plain terminals, quiet and last: never in a section, never counted as attention.
  List<MachineAgent> get terminals => _terminals;
  List<MachineAgent> _terminals = const [];

  bool _terminalsOpen = false;
  bool _idleOpen = false;

  /// Idle agents under Needs you: folded while something else is listed; not remembered.
  bool get idleOpen => _idleOpen;
  set idleOpen(bool v) {
    if (v == _idleOpen) return;
    _idleOpen = v;
    notifyListeners();
  }

  /// Collapsed until asked; not remembered.
  bool get terminalsOpen => _terminalsOpen;
  set terminalsOpen(bool v) {
    if (v == _terminalsOpen) return;
    _terminalsOpen = v;
    notifyListeners();
  }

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
    _answerer.removeListener(notifyListeners);
    _answerer.removeListener(notifyListeners);
    unawaited(_sub?.cancel());
    super.dispose();
  }

  late final Answerer _answerer;

  /// The ask to show on a card: none once it has been answered or found gone.
  Ask? askFor(MachineAgent a) => _answerer.askFor(a);

  bool isAnswering(MachineAgent a) => _answerer.isAnswering(a);

  /// Why the last answer to this prompt was refused, until the prompt changes.
  String? refusalFor(MachineAgent a) => _answerer.refusalFor(a);

  Future<void> answer(MachineAgent a, String choiceId) =>
      _answerer.answer(a, choiceId);

  Future<void> answerMany(MachineAgent a, List<String> choiceIds) =>
      _answerer.answerMany(a, choiceIds);

  bool _permission(MachineAgent a) {
    final ask = askFor(a);
    return a.agent.phase == Phase.needsYou &&
        ask != null &&
        ask.kind == AskKind.permission;
  }

  /// What the person would approve, shown in full: the command, else the subject.
  static String? shown(Ask ask) {
    final c = ask.command?.trim();
    if (c != null && c.isNotEmpty) return ask.command;
    final t = ask.subject.trim();
    return t.isEmpty ? null : ask.subject;
  }

  /// Normal-risk permission asks that one tap may allow: live, not being answered, showing
  /// what they approve, with a plain primary choice (never a standing permission).
  List<MachineAgent> get bulkAllowable => [
    for (final a in _agents)
      if (_permission(a) && _allowable(a)) a,
  ]..sort(_compare);

  bool _allowable(MachineAgent a) {
    final ask = askFor(a)!;
    return ask.risk == Risk.normal &&
        !a.stale &&
        a.agent.can('answer') &&
        !isAnswering(a) &&
        shown(ask) != null &&
        _primary(ask) != null;
  }

  /// Permission asks the sheet lists dimmed and never allows in bulk: risky, standing-only
  /// or with nothing to show. Stale and in-flight ones are left out, as on the card.
  List<MachineAgent> get bulkHeld => [
    for (final a in _agents)
      if (_permission(a) &&
          !_allowable(a) &&
          (askFor(a)!.risk == Risk.high || (!a.stale && !isAnswering(a))))
        a,
  ]..sort(_compare);

  /// Why a held row is not allowed here.
  String bulkNote(MachineAgent a) =>
      a.agent.whyNot('answer') ??
      (shown(askFor(a)!) == null
          ? 'Open it to see what it asks'
          : 'Needs a hold, answer it on its own');

  static Choice? _primary(Ask ask) {
    for (final c in ask.choices) {
      if (c.primary && !AskCard.needsHold(c, false)) return c;
    }
    return null;
  }

  /// Answers [items] one by one with their primary choice. A prompt that changed meanwhile
  /// is refused by pocketd, skipped and counted.
  Future<BulkResult> allowAll(List<MachineAgent> items) async {
    var allowed = 0, changed = 0, failed = 0;
    for (final a in items) {
      final c = askFor(a) == null ? null : _primary(askFor(a)!);
      if (c == null) {
        changed++;
        continue;
      }
      switch (await _answerer.answer(a, c.id, quiet: true)) {
        case AnswerOutcome.ok:
          allowed++;
        case AnswerOutcome.changed:
          changed++;
        case AnswerOutcome.failed:
          failed++;
      }
    }
    return BulkResult(allowed: allowed, changed: changed, failed: failed);
  }

  Iterable<MachineAgent> get _listed => _agents.where((a) => !_isTerminal(a));

  static bool _isTerminal(MachineAgent a) => a.agent.kind == AgentKind.shell;

  void _rebuild() {
    // Under Needs you terminals are a list of their own; grouped, they sit in
    // their project or machine, as in herdr-app.
    _terminals = _mode != SortMode.needsYou
        ? []
        : ([
            for (final a in _agents)
              if (_isTerminal(a)) a,
          ]..sort(_compare));
    _sections = switch (_mode) {
      SortMode.needsYou => _byPhase(),
      SortMode.projects => _grouped((a) => a.agent.projectName),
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
      for (final a in _listed)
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
}
