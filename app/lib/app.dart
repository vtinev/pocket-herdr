import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'data/repositories/agents_repository.dart';
import 'data/repositories/chat_repository.dart';
import 'data/repositories/files_repository.dart';
import 'data/repositories/machines_repository.dart';
import 'data/services/cache_store.dart';
import 'ui/chat/chat_screen.dart';
import 'ui/chat/chat_view_model.dart';
import 'ui/home/answerer.dart';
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
    required this.chatCache,
    required this.prefs,
  }) {
    chats = ChatRepository(feed: machines, cache: chatCache);
    files = FilesRepository(feed: machines);
    agents = AgentsRepository(feed: machines, cache: cache);
    toasts = Toasts();
    answerer = Answerer(source: agents, toasts: toasts);
    home = HomeViewModel(
      source: agents,
      prefs: prefs,
      toasts: toasts,
      answerer: answerer,
    );
  }

  final MachinesRepository machines;
  final CacheStore cache;
  final ChatCache chatCache;
  final PrefStore prefs;
  late final ChatRepository chats;
  late final FilesRepository files;
  late final AgentsRepository agents;
  late final Toasts toasts;
  late final HomeViewModel home;
  late final Answerer answerer;

  final _connected = <String, String>{};

  /// Load what was saved, connect every machine, and keep connecting new or edited ones.
  Future<void> start() async {
    await machines.load();
    await home.load();
    machines.changes.listen((_) => _connectChanged());
    _connectChanged();
    WidgetsBinding.instance.addObserver(machines);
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

  void _openChat(BuildContext context, MachineAgent item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ChatRoute(services: services, item: item),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'pocket-herdr',
      theme: PocketTheme.dark(),
      // Honour the phone's text size, up to a point: past 1.15x a phone-sized layout
      // turns into a few words per line (seen on a phone set to large text).
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            textScaler: mq.textScaler.clamp(maxScaleFactor: 1.15),
          ),
          child: child!,
        );
      },
      home: ToastHost(
        toasts: services.toasts,
        child: Tabs(
          // Builder: `context` above is outside the MaterialApp's Navigator.
          agents: Builder(
            builder: (context) => HomeScreen(
              viewModel: services.home,
              onOpen: (item) => _openChat(context, item),
            ),
          ),
          machines: MachinesScreen(repository: services.machines),
          settings: const SettingsScreen(),
        ),
      ),
    );
  }
}

/// Owns the chat view model for as long as the chat is open.
class _ChatRoute extends StatefulWidget {
  const _ChatRoute({required this.services, required this.item});

  final AppServices services;
  final MachineAgent item;

  @override
  State<_ChatRoute> createState() => _ChatRouteState();
}

class _ChatRouteState extends State<_ChatRoute> {
  late final ChatViewModel _vm = ChatViewModel(
    backend: widget.services.chats,
    files: widget.services.files,
    source: widget.services.agents,
    initial: widget.item,
    toasts: widget.services.toasts,
    answerer: widget.services.answerer,
  )..start();

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ChatScreen(viewModel: _vm);
}
