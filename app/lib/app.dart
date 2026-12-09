import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'data/repositories/agents_repository.dart';
import 'data/repositories/machines_repository.dart';
import 'data/services/cache_store.dart';
import 'ui/home/home_screen.dart';
import 'ui/home/home_view_model.dart';
import 'ui/machines/machines_screen.dart';
import 'ui/settings/settings_screen.dart';
import 'ui/shell/tabs.dart';
import 'ui/shell/toast.dart';
import 'ui/theme/tokens.dart';

/// Everything the screens share, built once at start.
class AppServices {
  AppServices({
    required this.machines,
    required this.cache,
    required this.prefs,
  }) {
    agents = AgentsRepository(feed: machines, cache: cache);
    toasts = Toasts();
    home = HomeViewModel(source: agents, prefs: prefs, toasts: toasts);
  }

  final MachinesRepository machines;
  final CacheStore cache;
  final PrefStore prefs;
  late final AgentsRepository agents;
  late final Toasts toasts;
  late final HomeViewModel home;

  final _connected = <String, String>{};

  /// Load what was saved, connect every machine, and keep connecting new or edited ones.
  Future<void> start() async {
    await machines.load();
    await home.load();
    machines.changes.listen((_) => _connectChanged());
    _connectChanged();
    await agents.start();
  }

  void _connectChanged() {
    final current = {
      for (final m in machines.machines) m.id: jsonEncode(m.toJson()),
    };
    _connected.removeWhere((id, _) => !current.containsKey(id));
    for (final e in current.entries) {
      if (_connected[e.key] != e.value) {
        _connected[e.key] = e.value;
        unawaited(machines.connect(e.key));
      }
    }
  }
}

class PocketHerdrApp extends StatelessWidget {
  const PocketHerdrApp({super.key, required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'pocket-herdr',
      theme: PocketTheme.dark(),
      home: ToastHost(
        toasts: services.toasts,
        child: Tabs(
          agents: HomeScreen(
            viewModel: services.home,
            // The chat opens from here; until it exists the tap says so.
            onOpen: (_) => services.toasts.show('Chat comes next'),
          ),
          machines: MachinesScreen(repository: services.machines),
          settings: const SettingsScreen(),
        ),
      ),
    );
  }
}
