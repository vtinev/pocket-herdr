import '../../data/repositories/agents_repository.dart';
import '../../data/wire/agent.dart';

sealed class NotifyAction {
  const NotifyAction(this.key);

  /// `machine/terminal`, or [NotifyPolicy.summaryKey].
  final String key;
}

class Show extends NotifyAction {
  const Show(super.key, {required this.title, required this.body, this.link});

  final String title;
  final String body;

  /// Opens that agent's chat (`pocketdevdesk://agent/<machine>/<terminal>[?run=<run>]`).
  final String? link;
}

class Cancel extends NotifyAction {
  const Cancel(super.key);
}

/// What to announce as agents change. Pure: fed the agent list and the time.
///
/// - an agent that starts needing the person is announced; one that already did when
///   watching began is not;
/// - at most [burstMax] in a [burstWindow], then one summary;
/// - one agent at most once per [flapGap];
/// - withdrawn when it stops needing the person or goes away;
/// - nothing is announced while the app is open, and opening it clears them all.
class NotifyPolicy {
  NotifyPolicy({
    this.finished = false,
    this.burstMax = 3,
    this.burstWindow = const Duration(seconds: 30),
    this.flapGap = const Duration(minutes: 1),
  });

  /// Also announce an agent that finished (working, then done or idle).
  final bool finished;
  final int burstMax;
  final Duration burstWindow;
  final Duration flapGap;

  static const summaryKey = 'summary';

  Map<String, Phase>? _phases;
  final _announced = <String, DateTime>{};
  final _shown = <String>{};
  DateTime? _burstStart;
  int _burstCount = 0;
  int _summarised = 0;

  List<NotifyAction> update(
    List<MachineAgent> agents,
    DateTime now, {
    required bool foreground,
  }) {
    // A plain terminal never needs the person: it is not watched at all.
    final next = {
      for (final a in agents)
        if (a.agent.kind != AgentKind.shell)
          '${a.machineId}/${a.agent.terminal}': a,
    };
    final before = _phases;
    _phases = {for (final e in next.entries) e.key: e.value.agent.phase};
    if (before == null) return const [];

    final out = <NotifyAction>[];
    if (foreground) {
      out.addAll([for (final k in _shown) Cancel(k)]);
      _shown.clear();
      _summarised = 0;
      return out;
    }

    for (final k in before.keys.where((k) => !next.containsKey(k)).toList()) {
      if (_shown.remove(k)) out.add(Cancel(k));
    }

    final candidates = <Show>[];
    for (final MapEntry(key: k, value: a) in next.entries) {
      final was = before[k];
      final phase = a.agent.phase;
      if (phase == Phase.needsYou && was != Phase.needsYou) {
        final last = _announced[k];
        if (last != null && now.difference(last) < flapGap) continue;
        candidates.add(_ask(k, a));
      } else if (was == Phase.needsYou && phase != Phase.needsYou) {
        if (_shown.remove(k)) out.add(Cancel(k));
      } else if (finished &&
          was == Phase.working &&
          // herdr-core reports a finished turn nobody has looked at as done.
          (phase == Phase.idle || phase == Phase.done)) {
        candidates.add(
          Show(
            k,
            title: '${a.agent.title} finished',
            body: a.machineName,
            link: agentLink(a),
          ),
        );
      }
    }

    if (_burstStart == null || now.difference(_burstStart!) > burstWindow) {
      _burstStart = now;
      _burstCount = 0;
    }
    var extra = 0;
    for (final s in candidates) {
      _announced[s.key] = now;
      if (_burstCount < burstMax) {
        _burstCount++;
        _shown.add(s.key);
        out.add(s);
      } else {
        extra++;
      }
    }
    if (extra > 0) {
      _summarised += extra;
      _shown.add(summaryKey);
      out.add(
        Show(
          summaryKey,
          title:
              '$_summarised more agent${_summarised == 1 ? '' : 's'} need${_summarised == 1 ? 's' : ''} you',
          body: 'Open PocketDevDesk to see them.',
        ),
      );
    }
    return out;
  }

  Show _ask(String key, MachineAgent a) {
    final ask = a.agent.ask;
    return Show(
      key,
      title: '${a.agent.title} needs you',
      body: [
        a.machineName,
        if (ask != null)
          ask.command?.isNotEmpty == true ? ask.command! : ask.subject,
      ].join(' · '),
      link: agentLink(a),
    );
  }
}

/// Opens that agent's chat: a notification's or a home-screen widget's target. Names the
/// agent's run when it has one, so opening it later can tell a replaced agent.
String agentLink(MachineAgent a) {
  final base =
      'pocketdevdesk://agent/${Uri.encodeComponent(a.machineId)}/${Uri.encodeComponent(a.agent.terminal)}';
  final run = a.agent.runId;
  return run == null ? base : '$base?run=${Uri.encodeQueryComponent(run)}';
}

/// The machine, terminal and run a notification's link opens; null for anything else. A
/// link from before runs has no `run`.
({String machineId, String terminal, String? runId})? parseAgentLink(
  String link,
) {
  final u = Uri.tryParse(link);
  if (u == null || u.scheme != 'pocketdevdesk' || u.host != 'agent') return null;
  final parts = u.pathSegments;
  if (parts.length != 2 || parts.any((p) => p.isEmpty)) return null;
  final run = u.queryParameters['run'];
  return (
    machineId: parts[0],
    terminal: parts[1],
    runId: run == null || run.isEmpty ? null : run,
  );
}
