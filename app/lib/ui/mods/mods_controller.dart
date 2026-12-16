import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../data/repositories/mods_repository.dart';
import '../../data/services/cache_store.dart';
import '../../data/wire/mods.dart';

/// A mod's line on the home screen.
class HomeStrip {
  const HomeStrip({
    required this.machineId,
    required this.machineName,
    required this.mod,
    required this.strip,
  });

  final String machineId;
  final String machineName;
  final ModInfo mod;
  final ModStrip strip;
}

/// A mod's home-screen widget, as its last run drew it.
class HomeModWidget {
  const HomeModWidget({
    required this.machineId,
    required this.machineName,
    required this.mod,
    required this.widget,
  });

  final String machineId;
  final String machineName;
  final ModInfo mod;
  final ModWidget widget;
}

/// The mod whose button sits in the bottom bar: enough to draw it before any machine
/// answers.
class ModTab {
  const ModTab({
    required this.machineId,
    required this.name,
    required this.title,
    this.icon,
  });

  final String machineId;
  final String name;
  final String title;
  final String? icon;

  Map<String, Object?> toJson() => {
    'machine': machineId,
    'name': name,
    'title': title,
    'icon': ?icon,
  };

  static ModTab? fromJson(Object? v) =>
      v is Map &&
          v['machine'] is String &&
          v['name'] is String &&
          v['title'] is String
      ? ModTab(
          machineId: v['machine'] as String,
          name: v['name'] as String,
          title: v['title'] as String,
          icon: v['icon'] as String?,
        )
      : null;
}

/// Which mods the person turned on, per machine (kept on the phone), and their home
/// strips. Nothing runs for a mod that is off.
class ModsController extends ChangeNotifier {
  ModsController({
    required this.backend,
    required this.prefs,
    required this.machines,
    this.clock = DateTime.now,
    this.installer,
  });

  final ModsBackend backend;

  /// Installs gallery and git mods; null where the app offers no installing.
  final ModsInstaller? installer;
  final PrefStore prefs;

  /// Reachable machines, id and name.
  final List<(String, String)> Function() machines;
  final DateTime Function() clock;

  static const _key = 'mods.enabled';

  /// Per machine and mod: whether its home line shows, and its options.
  static const _settingsKey = 'mods.settings';
  static const _tabKey = 'mods.tab';

  /// Strips cost a run of every enabled mod: at most this often.
  static const stripEvery = Duration(minutes: 5);

  final Map<String, Set<String>> _enabled = {};
  Map<String, Object?> _settings = {};

  /// The mod with a button in the bottom bar; at most one.
  ModTab? tab;
  List<HomeStrip> strips = const [];

  /// The enabled mods' home-screen widgets, read with the strips.
  List<HomeModWidget> widgets = const [];

  /// Whether [strips] has been read since the app started (not just still empty).
  bool stripsRead = false;

  /// When [strips] and [widgets] were last read.
  DateTime? stripsAt;

  /// When each machine's mods were last run, and what they gave then.
  final Map<String, DateTime> _readAt = {};
  final Map<String, ({List<HomeStrip> strips, List<HomeModWidget> widgets})>
  _read = {};

  Future<void> load() async {
    final raw = await prefs.read(_key);
    _enabled.clear();
    if (raw != null) {
      final m = jsonDecode(raw) as Map<String, Object?>;
      for (final e in m.entries) {
        _enabled[e.key] = {for (final n in e.value! as List) n as String};
      }
    }
    final settings = await prefs.read(_settingsKey);
    _settings = settings == null
        ? {}
        : jsonDecode(settings) as Map<String, Object?>;
    final t = await prefs.read(_tabKey);
    tab = t == null ? null : ModTab.fromJson(jsonDecode(t));
    notifyListeners();
  }

  Map<String, Object?> _of(String machineId, String name) =>
      ((_settings[machineId] as Map?)?[name] as Map?)
          ?.cast<String, Object?>() ??
      const {};

  Future<void> _put(String machineId, String name, String key, Object? v) {
    final machine =
        (_settings[machineId] as Map?)?.cast<String, Object?>() ??
        <String, Object?>{};
    final mod = Map<String, Object?>.of(_of(machineId, name))..[key] = v;
    _settings = {
      ..._settings,
      machineId: {...machine, name: mod},
    };
    notifyListeners();
    return prefs.write(_settingsKey, jsonEncode(_settings));
  }

  /// Whether a mod that offers a home line shows it; on until the person turns it off.
  bool showsStrip(String machineId, String name) =>
      _of(machineId, name)['strip'] != false;

  Future<void> setShowsStrip(String machineId, String name, bool on) async {
    if (!on) {
      strips = [
        for (final s in strips)
          if (!(s.machineId == machineId && s.mod.name == name)) s,
      ];
    }
    _readAt.clear();
    await _put(machineId, name, 'strip', on);
  }

  /// The values the person set; a mod's own defaults fill the rest on the machine.
  Map<String, String> options(String machineId, String name) => {
    for (final e
        in ((_of(machineId, name)['options'] as Map?) ?? const {}).entries)
      if (e.key is String && e.value is String)
        e.key as String: e.value as String,
  };

  Future<void> setOption(
    String machineId,
    String name,
    String key,
    String value,
  ) {
    _readAt.clear();
    return _put(machineId, name, 'options', {
      ...options(machineId, name),
      key: value,
    });
  }

  bool hasTab(String machineId, String name) =>
      tab?.machineId == machineId && tab?.name == name;

  /// Gives [mod] the bottom-bar button, taking it from any other; or takes it away.
  Future<void> setTab(String machineId, ModInfo mod, bool on) async {
    if (!on && !hasTab(machineId, mod.name)) return;
    tab = on
        ? ModTab(
            machineId: machineId,
            name: mod.name,
            title: mod.title,
            icon: mod.icon,
          )
        : null;
    notifyListeners();
    await prefs.write(_tabKey, jsonEncode(tab?.toJson()));
  }

  /// What is kept for a mod that is on: its name, or `name#digest` when it has a digest,
  /// so a mod replaced by another version (another digest) is off until turned on again.
  static String _entry(String name, String? digest) =>
      digest == null ? name : '$name#$digest';

  bool isEnabled(String machineId, String name, {String? digest}) =>
      _enabled[machineId]?.contains(_entry(name, digest)) ?? false;

  Future<void> setEnabled(
    String machineId,
    String name,
    bool on, {
    String? digest,
  }) async {
    final set = _enabled.putIfAbsent(machineId, () => {});
    // Any version that was on before is forgotten: at most this one stays on.
    set.removeWhere((e) => e == name || e.startsWith('$name#'));
    if (on) set.add(_entry(name, digest));
    if (!on && hasTab(machineId, name)) {
      tab = null;
      await prefs.write(_tabKey, jsonEncode(null));
    }
    if (!on) {
      strips = [
        for (final s in strips)
          if (!(s.machineId == machineId && s.mod.name == name)) s,
      ];
      widgets = [
        for (final w in widgets)
          if (!(w.machineId == machineId && w.mod.name == name)) w,
      ];
    }
    // The next home visit picks up a newly enabled mod.
    _readAt.clear();
    notifyListeners();
    await prefs.write(
      _key,
      jsonEncode({for (final e in _enabled.entries) e.key: e.value.toList()}),
    );
  }

  Future<List<ModInfo>> list(String machineId) => backend.list(machineId);

  /// Runs every enabled home-strip mod on every reachable machine, each machine at most
  /// every [stripEvery] unless [force]d. Mods run side by side: a slow one does not hold
  /// the rest. A failing mod just has no strip.
  Future<void> refreshStrips({bool force = false}) async {
    final now = clock();
    final all = machines();
    final due = [
      for (final m in all)
        if (_enabled[m.$1]?.isNotEmpty ?? false)
          if (force ||
              _readAt[m.$1] == null ||
              now.difference(_readAt[m.$1]!) >= stripEvery)
            m,
    ];
    if (!force && stripsRead && due.isEmpty) return;
    for (final (id, _) in due) {
      _readAt[id] = now;
    }
    final read = await Future.wait([
      for (final (id, name) in due) _readMachine(id, name),
    ]);
    for (var i = 0; i < due.length; i++) {
      _read[due[i].$1] = read[i];
    }
    final ids = {for (final (id, _) in all) id};
    _read.removeWhere((id, _) => !ids.contains(id));
    strips = [for (final (id, _) in all) ...?_read[id]?.strips];
    widgets = [for (final (id, _) in all) ...?_read[id]?.widgets];
    stripsRead = true;
    stripsAt = clock();
    notifyListeners();
  }

  Future<({List<HomeStrip> strips, List<HomeModWidget> widgets})> _readMachine(
    String id,
    String name,
  ) async {
    final on = _enabled[id] ?? const <String>{};
    final List<ModInfo> infos;
    try {
      infos = await backend.list(id);
    } on ModException {
      return (strips: const <HomeStrip>[], widgets: const <HomeModWidget>[]);
    }
    final runs = [
      for (final m in infos)
        if (on.contains(_entry(m.name, m.digest)) && m.error == null)
          _runOne(id, name, m),
    ];
    final done = await Future.wait(runs);
    return (
      strips: [for (final r in done) ?r.strip],
      widgets: [for (final r in done) ?r.widget],
    );
  }

  Future<({HomeStrip? strip, HomeModWidget? widget})> _runOne(
    String id,
    String name,
    ModInfo m,
  ) async {
    final strip = m.onHome && showsStrip(id, m.name);
    if (!strip && !m.hasWidget) return (strip: null, widget: null);
    try {
      final o = await backend.run(id, m.name, options: options(id, m.name));
      final shown = o.strip;
      final drawn = o.widget;
      return (
        strip: strip && shown != null
            ? HomeStrip(machineId: id, machineName: name, mod: m, strip: shown)
            : null,
        widget: m.hasWidget && drawn != null
            ? HomeModWidget(
                machineId: id,
                machineName: name,
                mod: m,
                widget: drawn,
              )
            : null,
      );
    } on ModException {
      // Its own page says what went wrong; the home stays quiet.
      return (strip: null, widget: null);
    }
  }
}
