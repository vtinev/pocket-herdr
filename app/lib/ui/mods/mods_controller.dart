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

/// Which mods the person turned on, per machine (kept on the phone), and their home
/// strips. Nothing runs for a mod that is off.
class ModsController extends ChangeNotifier {
  ModsController({
    required this.backend,
    required this.prefs,
    required this.machines,
    this.clock = DateTime.now,
  });

  final ModsBackend backend;
  final PrefStore prefs;

  /// Reachable machines, id and name.
  final List<(String, String)> Function() machines;
  final DateTime Function() clock;

  static const _key = 'mods.enabled';

  /// Strips cost a run of every enabled mod: at most this often.
  static const stripEvery = Duration(minutes: 5);

  final Map<String, Set<String>> _enabled = {};
  List<HomeStrip> strips = const [];

  /// Whether [strips] has been read since the app started (not just still empty).
  bool stripsRead = false;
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
    notifyListeners();
  }

  bool isEnabled(String machineId, String name) =>
      _enabled[machineId]?.contains(name) ?? false;

  Future<void> setEnabled(String machineId, String name, bool on) async {
    final set = _enabled.putIfAbsent(machineId, () => {});
    on ? set.add(name) : set.remove(name);
    if (!on) {
      strips = [
        for (final s in strips)
          if (!(s.machineId == machineId && s.mod.name == name)) s,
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
    for (final (id, name) in machines()) {
      final on = _enabled[id];
      if (on == null || on.isEmpty) continue;
      try {
        for (final m in await backend.list(id)) {
          if (!on.contains(m.name) || !m.onHome || m.error != null) continue;
          try {
            final s = (await backend.run(id, m.name)).strip;
            if (s != null) {
              out.add(
                HomeStrip(machineId: id, machineName: name, mod: m, strip: s),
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
    stripsRead = true;
    notifyListeners();
  }
}
