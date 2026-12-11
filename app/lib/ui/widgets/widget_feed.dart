import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/wire/agent.dart';
import '../mods/blocks.dart';
import '../mods/mods_controller.dart';
import '../notify/notify_policy.dart';
import '../theme/tokens.dart';

/// Rows each widget has room for (its layout holds this many, hidden when unused).
const widgetRows = 6;

/// The home-screen widgets' colours, from the app's theme, as Android ARGB ints.
Map<String, int> widgetColors() => {
  'bg': Tk.sheet.toARGB32(),
  'text': Tk.text.toARGB32(),
  'muted': Tk.muted.toARGB32(),
  'attention': Tk.attention.toARGB32(),
};

String _clock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String _ago(Duration d) => d.inMinutes < 1
    ? 'now'
    : d.inHours < 1
    ? '${d.inMinutes}m'
    : d.inDays < 1
    ? '${d.inHours}h'
    : '${d.inDays}d';

/// As on the home list: only states worth a glance get a dot.
Color? _dot(Phase p) => switch (p) {
  Phase.needsYou => Tk.attention,
  Phase.working => Tk.accent,
  Phase.error => Tk.danger,
  _ => null,
};

int _rank(Phase p) => switch (p) {
  Phase.needsYou => 0,
  Phase.working => 1,
  Phase.error => 2,
  _ => 3,
};

/// The agents widget: a summary, then the agents that need the person first (longest
/// waiting first), then working ones, then the rest (latest first). [live] is false
/// while the app's feed is not live: then it says "Not watching" and the rows are the
/// last known, muted, with no ages.
Map<String, Object?> agentsData(
  List<MachineAgent> agents, {
  required bool live,
  required DateTime now,
}) {
  final list = [
    for (final a in agents)
      if (a.agent.kind != AgentKind.shell && (!live || !a.stale)) a,
  ];
  list.sort((a, b) {
    final r = _rank(a.agent.phase).compareTo(_rank(b.agent.phase));
    if (r != 0) return r;
    final t = a.agent.phaseSinceMs.compareTo(b.agent.phaseSinceMs);
    return a.agent.phase == Phase.needsYou ? t : -t;
  });
  final offline = live
      ? ({
          for (final a in agents)
            if (a.stale) a.machineName,
        }.toList()..sort())
      : const <String>[];
  final machines = {for (final a in agents) a.machineId}.length;
  final waiting = list.where((a) => a.agent.phase == Phase.needsYou).length;
  final working = list.where((a) => a.agent.phase == Phase.working).length;
  final muted = Tk.muted.toARGB32();

  Map<String, Object?> row(MachineAgent m) {
    final a = m.agent;
    final where = [a.projectName, if (machines > 1) m.machineName].join(' · ');
    final detail = switch (a.phase) {
      Phase.needsYou => a.ask?.subject ?? 'Needs you',
      Phase.working => a.activity ?? 'Working',
      Phase.error => 'Stopped with an error',
      _ => where,
    };
    final since = now.difference(
      DateTime.fromMillisecondsSinceEpoch(a.phaseSinceMs),
    );
    return {
      'title': a.title,
      'detail': a.phase == Phase.needsYou || a.phase == Phase.working
          ? '$detail · $where'
          : detail,
      'dot': live ? (_dot(a.phase)?.toARGB32() ?? 0) : 0,
      'titleColor': live ? Tk.text.toARGB32() : muted,
      'detailColor': live && a.phase == Phase.needsYou
          ? Tk.attention.toARGB32()
          : muted,
      'age': live ? _ago(since.isNegative ? Duration.zero : since) : '',
      'link': agentLink(m),
    };
  }

  final String head;
  if (!live) {
    head = 'Not watching';
  } else if (waiting > 0) {
    head = [
      '$waiting need${waiting == 1 ? 's' : ''} you',
      if (working > 0) '$working working',
    ].join(' · ');
  } else if (list.isEmpty && offline.isEmpty) {
    head = 'No agents';
  } else {
    head = working == 0 ? 'All clear' : 'All clear · $working working';
  }
  return {
    'head': head,
    'headColor': live && waiting > 0
        ? Tk.attention.toARGB32()
        : live
        ? Tk.text.toARGB32()
        : muted,
    'asOf': live ? _clock(now) : 'as of ${_clock(now)}',
    'rows': [
      for (final m in list.take(widgetRows - (offline.isEmpty ? 0 : 1))) row(m),
      if (offline.isNotEmpty)
        {
          'title': '${offline.join(', ')} offline',
          'detail': '',
          'dot': 0,
          'titleColor': muted,
          'detailColor': muted,
          'age': '',
          'link': null,
        },
    ],
    ...widgetColors(),
  };
}

/// The mod widget: each strip under its mod's name, opening its mod.
Map<String, Object?> stripsData(
  List<HomeStrip> strips, {
  required DateTime now,
}) {
  final machines = {for (final s in strips) s.machineId}.length;
  return {
    'head': 'Mods',
    'headColor': Tk.text.toARGB32(),
    'asOf': _clock(now),
    'rows': [
      for (final s in strips.take(widgetRows))
        {
          'title': [s.mod.title, if (machines > 1) s.machineName].join(' · '),
          'detail': s.strip.text,
          'dot': 0,
          'titleColor': Tk.muted.toARGB32(),
          'detailColor': toneColor(s.strip.tone).toARGB32(),
          'age': '',
          'link':
              'pocketherdr://mod/${Uri.encodeComponent(s.machineId)}/${Uri.encodeComponent(s.mod.name)}',
        },
    ],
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
