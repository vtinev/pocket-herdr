import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/wire/agent.dart';
import '../../data/wire/mods.dart';
import '../notify/notify_policy.dart';
import '../theme/tokens.dart';

/// The most agents the widget lists (it scrolls).
const widgetRows = 30;

/// The home-screen widgets' colours, from the app's theme, as Android ARGB ints.
Map<String, int> widgetColors() => {
  'bg': Tk.sheet.toARGB32(),
  'card': Tk.raised.toARGB32(),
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
  Phase.done => Tk.ok,
  Phase.error => Tk.danger,
  _ => null,
};

int _rank(Phase p) => switch (p) {
  Phase.needsYou => 0,
  Phase.working => 1,
  Phase.error => 2,
  _ => 3,
};

/// The agents the widget shows, in its order: pinned first, then the ones that need
/// the person (longest waiting first), then working ones, then the rest (latest first).
List<MachineAgent> widgetAgents(
  List<MachineAgent> agents, {
  required bool live,
  Set<String> pins = const {},
}) {
  final list = [
    for (final a in agents)
      if (a.agent.kind != AgentKind.shell && (!live || !a.stale)) a,
  ];
  list.sort((a, b) {
    final pa = pins.contains('${a.machineId}/${a.agent.terminal}');
    final pb = pins.contains('${b.machineId}/${b.agent.terminal}');
    if (pa != pb) return pa ? -1 : 1;
    final r = _rank(a.agent.phase).compareTo(_rank(b.agent.phase));
    if (r != 0) return r;
    final t = a.agent.phaseSinceMs.compareTo(b.agent.phaseSinceMs);
    return a.agent.phase == Phase.needsYou ? t : -t;
  });
  return list;
}

/// The agents widget: a summary, then [widgetAgents] as row cards with [icon]'s
/// picture. [live] is false while the app's feed is not live: the rows are then the
/// last known, without ages (they would go stale), and the time reads "as of".
Map<String, Object?> agentsData(
  List<MachineAgent> agents, {
  required bool live,
  required DateTime now,
  String? Function(MachineAgent)? icon,
  Set<String> pins = const {},
  Map<String, String> summaries = const {},
  bool hasAi = false,
}) {
  final list = widgetAgents(agents, live: live, pins: pins);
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
    final key = '${m.machineId}/${a.terminal}';
    final where = [a.projectName, if (machines > 1) m.machineName].join(' · ');
    final summary = summaries[key];
    final detail = switch (a.phase) {
      Phase.needsYou => a.ask?.subject ?? 'Needs you',
      Phase.working => a.activity ?? 'Working',
      Phase.error => 'Stopped with an error',
      _ => summary ?? where,
    };
    final since = now.difference(
      DateTime.fromMillisecondsSinceEpoch(a.phaseSinceMs),
    );
    return {
      'title': a.title,
      'detail': a.phase == Phase.needsYou || a.phase == Phase.working
          ? '$detail · $where'
          : detail,
      'icon': icon?.call(m),
      'dot': _dot(a.phase)?.toARGB32() ?? 0,
      'titleColor': Tk.text.toARGB32(),
      'detailColor': a.phase == Phase.needsYou
          ? Tk.attention.toARGB32()
          : muted,
      'age': live ? _ago(since.isNegative ? Duration.zero : since) : '',
      'link': agentLink(m),
    };
  }

  final String head;
  if (waiting > 0) {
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
    'headColor': waiting > 0 ? Tk.attention.toARGB32() : Tk.text.toARGB32(),
    'asOf': live ? _clock(now) : 'as of ${_clock(now)}',
    // Android drops the ages and says "as of" itself once this is old.
    'writtenAt': now.millisecondsSinceEpoch,
    'askLink': hasAi ? 'pocketdevdesk://ask' : null,
    'rows': [
      for (final m in list.take(widgetRows - (offline.isEmpty ? 0 : 1))) row(m),
      if (offline.isNotEmpty)
        {
          'title': '${offline.join(', ')} offline',
          'detail': '',
          'icon': null,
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

/// `pocketdevdesk://mod/<machine>/<name>`: a mod widget's target.
String modLink(String machineId, String name) =>
    'pocketdevdesk://mod/${Uri.encodeComponent(machineId)}/${Uri.encodeComponent(name)}';

/// A mod widget for Android, by [kind]: `rings` sends one picture per ring (Android
/// shows as many as its width holds, on a pill of the theme's colour); `stat`, `list`
/// and `meters` send [items] as text (see [statItems], [listItems], [meterItems]). With
/// them the time they were read and the mod it opens.
Map<String, Object?> modWidgetData({
  String kind = 'rings',
  List<String> rings = const [],
  List<Map<String, Object?>> items = const [],
  required String link,
  required String title,
  required DateTime at,
}) => {
  'kind': kind,
  if (kind == 'rings') 'rings': rings else 'items': items,
  'link': link,
  'title': title,
  'asOf': 'as of ${_clock(at)}',
  'writtenAt': at.millisecondsSinceEpoch,
  ...widgetColors(),
};

/// A mod widget's text colour: as on the rings, white unless `bad`; `muted` stays muted.
int widgetToneColor(ModTone? tone) => switch (tone) {
  ModTone.bad => Tk.attention,
  ModTone.muted => Tk.muted,
  _ => Tk.text,
}.toARGB32();

/// A `stat` widget's figures: text, so Android scales them with the font size.
List<Map<String, Object?>> statItems(StatWidget w) => [
  for (final i in w.items)
    {'label': i.label, 'value': i.value, 'color': widgetToneColor(i.tone)},
];

/// A `list` widget's lines.
List<Map<String, Object?>> listItems(ListWidget w) => [
  for (final i in w.items) {'text': i.text, 'color': widgetToneColor(i.tone)},
];

/// A `meters` widget's rows: the label, the percentage (and unit) as text, and [bars],
/// the bar pictures in the same order.
List<Map<String, Object?>> meterItems(MetersWidget w, List<String> bars) => [
  for (final (n, m) in w.items.indexed)
    {
      'label': m.label,
      'value': [
        '${(m.fraction * 100).round()}%',
        if (w.unit.isNotEmpty) w.unit,
      ].join(' '),
      'color': widgetToneColor(m.shownTone == ModTone.bad ? ModTone.bad : null),
      'bar': bars[n],
    },
];

/// `pocketdevdesk://mod/<machine>/<name>`, from a widget tap.
(String, String)? parseModLink(String link) {
  final u = Uri.tryParse(link);
  if (u == null || u.scheme != 'pocketdevdesk' || u.host != 'mod') return null;
  final parts = u.pathSegments;
  if (parts.length != 2 || parts.any((p) => p.isEmpty)) return null;
  return (parts[0], parts[1]);
}
