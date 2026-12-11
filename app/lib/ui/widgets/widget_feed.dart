import '../../data/repositories/agents_repository.dart';
import '../../data/wire/agent.dart';
import '../mods/blocks.dart';
import '../mods/mods_controller.dart';
import '../notify/notify_policy.dart';
import '../theme/tokens.dart';

/// The home-screen widgets' colours, from the app's theme, as Android ARGB ints.
Map<String, int> widgetColors() => {
  'bg': Tk.sheet.toARGB32(),
  'text': Tk.text.toARGB32(),
  'muted': Tk.muted.toARGB32(),
  'attention': Tk.attention.toARGB32(),
};

String _asOf(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// The Needs-you widget: how many agents wait on the person and the longest waiting.
/// [live] is false when no machine is connected: then it says so, never "All clear".
Map<String, Object?> needsYouData(
  List<MachineAgent> agents, {
  required bool live,
  required DateTime now,
}) {
  final fresh = [
    for (final a in agents)
      if (a.agent.kind != AgentKind.shell && !a.stale) a,
  ];
  final waiting = fresh.where((a) => a.agent.phase == Phase.needsYou).toList()
    ..sort((a, b) => a.agent.phaseSinceMs.compareTo(b.agent.phaseSinceMs));
  final offline = {
    for (final a in agents)
      if (a.stale) a.machineName,
  }.toList()..sort();
  final working = fresh.where((a) => a.agent.phase == Phase.working).length;
  final first = waiting.firstOrNull;
  final String rest;
  if (!live) {
    rest = 'Not watching';
  } else if (waiting.length > 1) {
    rest = '+${waiting.length - 1} more';
  } else if (first == null && offline.isNotEmpty) {
    rest = '${offline.join(', ')} offline';
  } else if (first == null) {
    rest = working == 0 ? 'All clear' : 'All clear · $working working';
  } else {
    rest = '';
  }
  return {
    // What it shows while no machine is connected is the last it knew: no count.
    'count': live ? waiting.length : 0,
    'title': live ? first?.agent.title : null,
    'question': !live || first == null
        ? null
        : (first.agent.ask?.subject ?? 'Needs you'),
    'link': live && first != null ? agentLink(first) : null,
    'rest': rest,
    'asOf': 'as of ${_asOf(now)}',
    ...widgetColors(),
  };
}

/// The mod widget: up to three strips, each opening its mod.
Map<String, Object?> stripsData(
  List<HomeStrip> strips, {
  required DateTime now,
}) {
  return {
    'rows': [
      for (final s in strips.take(3))
        {
          'text': s.strip.text,
          'color': toneColor(s.strip.tone).toARGB32(),
          'link':
              'pocketherdr://mod/${Uri.encodeComponent(s.machineId)}/${Uri.encodeComponent(s.mod.name)}',
        },
    ],
    'asOf': 'as of ${_asOf(now)}',
    ...widgetColors(),
  };
}

/// `pocketherdr://mod/<machine>/<name>`, from a widget tap.
(String, String)? parseModLink(String link) {
  final u = Uri.tryParse(link);
  if (u == null || u.scheme != 'pocketherdr' || u.host != 'mod') return null;
  final parts = u.pathSegments;
  if (parts.length != 2 || parts.any((p) => p.isEmpty)) return null;
  return (parts[0], parts[1]);
}
