import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/repositories/project_info_repository.dart';
import '../../data/services/home_widgets.dart';
import '../../data/wire/agent.dart';
import '../../data/wire/mods.dart';
import '../mods/mods_controller.dart';
import '../theme/tokens.dart';
import 'widget_feed.dart';
import 'widget_painter.dart';

/// A stable short name for [s] (FNV-1a), so pictures keep their file across app runs.
String _hash(String s) {
  var h = 0xcbf29ce484222325;
  for (final c in utf8.encode(s)) {
    h ^= c;
    h = (h * 0x100000001b3) & 0xffffffffffffffff;
  }
  return h.toUnsigned(64).toRadixString(36);
}

/// The theme's part in every picture: a new theme draws them all again.
String _themeKey() => [
  Tk.sheet,
  Tk.raised,
  Tk.text,
  Tk.muted,
  Tk.ok,
  Tk.danger,
].map((c) => c.toARGB32()).join(',');

/// Keeps the home-screen widgets on what the app knows. It never polls: it writes when
/// the agents, the links, the mods' widgets or the theme change, and only what differs
/// from its last write (the minute included, so at most once a minute).
class HomeWidgetsController {
  HomeWidgetsController({
    required this.out,
    required this.source,
    required this.links,
    required this.live,
    required this.mods,
    required this.theme,
    this.info,
    this.pins,
    this.summaries,
    this.hasAi,
    this.extraListenables = const [],
    this.clock = DateTime.now,
    this.paintIcon = _paintIcon,
    this.paintPill = paintRing,
    this.paintBar = paintMeterBar,
  });

  final HomeWidgets out;
  final AgentsSource source;

  /// Emits when any machine's link changes; [live] then says whether the feed is live.
  final Stream<Object?> links;
  final bool Function() live;
  final ModsController mods;
  final Listenable theme;

  /// Project logos; initials without it.
  final ProjectInfoBackend? info;
  final Set<String> Function()? pins;
  final Map<String, String> Function()? summaries;
  final bool Function()? hasAi;
  final List<Listenable> extraListenables;
  final DateTime Function() clock;
  final Future<Uint8List> Function(ProjectLook, AgentKind) paintIcon;
  final Future<Uint8List> Function(ModRing, {String unit}) paintPill;
  final Future<Uint8List> Function(ModRing) paintBar;

  static Future<Uint8List> _paintIcon(ProjectLook p, AgentKind k) =>
      paintRowIcon(p, k, card: Tk.raised);

  List<MachineAgent>? _agents;
  final _last = <String, String>{};
  final _subs = <StreamSubscription<Object?>>[];

  /// Picture name → saved path, and the ones being drawn.
  final _images = <String, String>{};
  final _drawing = <String>{};
  final _asked = <String>{};

  /// What the last writes showed, so nothing still shown is deleted.
  var _agentImages = <String>{};
  var _modImages = <String>{};

  /// Per mod widget, the pictures its last write shows: kept until a write replaces
  /// them, since a mod is written only once all its new rings are drawn.
  final _modShown = <String, Set<String>>{};
  bool _agentsWritten = false;
  Set<String>? _kept;

  void start() {
    _subs
      ..add(
        source.agents.listen((a) {
          _agents = a;
          _pushAgents();
        }),
      )
      ..add(links.listen((_) => _pushAgents()));
    mods.addListener(_pushMods);
    theme.addListener(_all);
    for (final l in extraListenables) {
      l.addListener(_pushAgents);
    }
  }

  /// Writes both widgets again even when nothing changed, so their time is now.
  void rewrite() {
    _last.clear();
    _all();
  }

  void _all() {
    _pushAgents();
    _pushMods();
  }

  static String _path(MachineAgent m) =>
      (m.agent.projectRoot ?? m.agent.cwd).replaceAll(RegExp(r'/+$'), '');

  ProjectLook _look(MachineAgent m) {
    final i = info?.cached(m.machineId, _path(m));
    if (i == null && info != null && _asked.add('${m.machineId}|${_path(m)}')) {
      // Not known yet: ask once, and draw again with the logo when it comes.
      unawaited(
        info!.load(m.machineId, _path(m)).then((got) {
          if (got?.logo != null) _pushAgents();
        }, onError: (Object _) {}),
      );
    }
    return ProjectLook(
      name: m.agent.projectName,
      logo: i?.logo,
      logoIsSvg: i?.logoIsSvg ?? false,
    );
  }

  String _iconName(ProjectLook p, AgentKind kind) {
    final logo = p.logo;
    return 'i${_hash('${kind.wire}|${p.name}|${_themeKey()}|${logo?.length}|${logo == null ? '' : base64Encode(logo.length > 512 ? logo.sublist(0, 512) : logo)}')}';
  }

  /// The picture's path once drawn; null until then (it is drawn and pushed again).
  String? _image(
    String name,
    Future<Uint8List> Function() paint,
    VoidCallback again,
  ) {
    if (_images[name] case final p?) return p;
    if (_drawing.add(name)) {
      unawaited(() async {
        try {
          _images[name] = await out.saveImage(name, await paint());
          again();
        } on Object {
          // A widget without its picture still has its words.
        } finally {
          _drawing.remove(name);
        }
      }());
    }
    return null;
  }

  void _pushAgents() {
    final agents = _agents;
    if (agents == null) return;
    final isLive = live();
    final used = <String>{};
    final pinSet = pins?.call() ?? const <String>{};
    final shown = widgetAgents(
      agents,
      live: isLive,
      pins: pinSet,
    ).take(widgetRows).toList();
    final icons = <MachineAgent, String?>{};
    for (final m in shown) {
      final look = _look(m);
      final name = _iconName(look, m.agent.kind);
      used.add(name);
      icons[m] = _image(name, () => paintIcon(look, m.agent.kind), _pushAgents);
    }
    _agentImages = used;
    _agentsWritten = true;
    _write(
      'needs_you',
      agentsData(
        agents,
        live: isLive,
        now: clock(),
        icon: (m) => icons[m],
        pins: pinSet,
        summaries: summaries?.call() ?? const {},
        hasAi: hasAi?.call() ?? false,
      ),
    );
    _prune();
  }

  void _pushMods() {
    // Never "no widgets" before they were looked for.
    if (!mods.stripsRead) return;
    final at = mods.stripsAt ?? clock();
    final used = <String>{};
    final list = <Map<String, Object?>>[];
    for (final w in mods.widgets) {
      final key = 'mod:${w.machineId}/${w.mod.name}';
      list.add({'key': key, 'title': w.mod.title, 'machine': w.machineName});
      final link = modLink(w.machineId, w.mod.name);
      final widget = w.widget;
      switch (widget) {
        case StatWidget():
          _modShown[key] = {};
          _write(
            key,
            modWidgetData(
              kind: 'stat',
              items: statItems(widget),
              link: link,
              title: w.mod.title,
              at: at,
            ),
          );
        case ListWidget():
          _modShown[key] = {};
          _write(
            key,
            modWidgetData(
              kind: 'list',
              items: listItems(widget),
              link: link,
              title: w.mod.title,
              at: at,
            ),
          );
        case RingsWidget():
          final paths = <String>[];
          final names = <String>{};
          for (final r in widget.rings) {
            final name =
                'r${_hash('${jsonEncode([r.label, r.logo, r.fraction, r.shownTone.name, widget.unit])}|${_themeKey()}')}';
            used.add(name);
            names.add(name);
            final p = _image(
              name,
              () => paintPill(r, unit: widget.unit),
              _pushMods,
            );
            if (p != null) paths.add(p);
          }
          if (paths.length < widget.rings.length) continue;
          _modShown[key] = names;
          _write(
            key,
            modWidgetData(rings: paths, link: link, title: w.mod.title, at: at),
          );
        case MetersWidget():
          final paths = <String>[];
          final names = <String>{};
          for (final m in widget.items) {
            final name =
                'b${_hash('${jsonEncode([m.fraction, m.shownTone.name])}|${_themeKey()}')}';
            used.add(name);
            names.add(name);
            final p = _image(name, () => paintBar(m), _pushMods);
            if (p != null) paths.add(p);
          }
          // Written once every bar is drawn, as for rings.
          if (paths.length < widget.items.length) continue;
          _modShown[key] = names;
          _write(
            key,
            modWidgetData(
              kind: 'meters',
              items: meterItems(widget, paths),
              link: link,
              title: w.mod.title,
              at: at,
            ),
          );
      }
    }
    _modImages = used;
    final keys = {for (final m in list) m['key']};
    _modShown.removeWhere((k, _) => !keys.contains(k));
    // What the widget's settings screen offers when one is placed.
    _write('mod_list', {'mods': list});
    _prune();
  }

  void _prune() {
    // Only once both have been written in this run: before that, a picture the other
    // widget still shows would look unused.
    if (!_agentsWritten || !mods.stripsRead) return;
    final keep = {
      ..._agentImages,
      ..._modImages,
      ..._drawing,
      for (final names in _modShown.values) ...names,
    };
    if (setEquals(keep, _kept)) return;
    _kept = keep;
    _images.removeWhere((name, _) => !keep.contains(name));
    unawaited(out.keepImages(keep).catchError((Object _) {}));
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
    mods.removeListener(_pushMods);
    theme.removeListener(_all);
    for (final l in extraListenables) {
      l.removeListener(_pushAgents);
    }
  }
}
