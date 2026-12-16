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
  DateTime? _stripsAt;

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
    _stripsAt = null;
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
    _stripsAt = null;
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
    _stripsAt = null;
    notifyListeners();
    await prefs.write(
      _key,
      jsonEncode({for (final e in _enabled.entries) e.key: e.value.toList()}),
    );
  }

  Future<List<ModInfo>> list(String machineId) => backend.list(machineId);

  /// Runs every enabled home-strip mod on every reachable machine, at most every
  /// [stripEvery] unless [force]d. A failing mod just has no strip.
  Future<void> refreshStrips({bool force = false}) async {
    final now = clock();
    if (!force &&
        _stripsAt != null &&
        now.difference(_stripsAt!) < stripEvery) {
      return;
    }
    _stripsAt = now;
    final out = <HomeStrip>[];
    final drawn = <HomeModWidget>[];
    for (final (id, name) in machines()) {
      final on = _enabled[id];
      if (on == null || on.isEmpty) continue;
      try {
        for (final m in await backend.list(id)) {
          if (!on.contains(_entry(m.name, m.digest)) || m.error != null) {
            continue;
          }
          final strip = m.onHome && showsStrip(id, m.name);
          if (!strip && !m.hasWidget) continue;
          try {
            final o = await backend.run(
              id,
              m.name,
              options: options(id, m.name),
            );
            if (o.strip case final s? when strip) {
              out.add(
                HomeStrip(machineId: id, machineName: name, mod: m, strip: s),
              );
            }
            if (o.widget case final w? when m.hasWidget) {
              drawn.add(
                HomeModWidget(
                  machineId: id,
                  machineName: name,
                  mod: m,
                  widget: w,
                ),
              );
            }
          } on ModException {
            // Its own page says what went wrong; the home stays quiet.
          }
        }
      } on ModException {
        continue;
      }
    }
    strips = out;
    widgets = drawn;
    stripsRead = true;
    stripsAt = clock();
    notifyListeners();
  }
}
