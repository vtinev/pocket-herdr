import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'data/services/drafts.dart';
import 'data/repositories/agents_repository.dart';
import 'data/repositories/chat_repository.dart';
import 'data/app_info.dart';
import 'data/repositories/files_repository.dart';
import 'data/repositories/launch_repository.dart';
import 'data/repositories/mods_repository.dart';
import 'data/repositories/preview_repository.dart';
import 'data/services/home_widgets.dart';
import 'data/services/link.dart';
import 'data/services/notifier.dart';
import 'data/services/update_check.dart';
import 'data/wire/mods.dart';
import 'ui/update/whats_new.dart';
import 'data/repositories/machines_repository.dart';
import 'data/services/cache_store.dart';
import 'ui/chat/agent_screen_page.dart';
import 'ui/chat/chat_screen.dart';
import 'ui/chat/chat_view_model.dart';
import 'ui/chat/chat_view_models.dart';
import 'ui/chat/preview_controller.dart';
import 'ui/chat/widgets/preview_sheet.dart';
import 'ui/home/answerer.dart';
import 'ui/home/home_screen.dart';
import 'ui/home/home_view_model.dart';
import 'ui/machines/machines_screen.dart';
import 'ui/mods/home_strips.dart';
import 'ui/mods/mod_page.dart';
import 'ui/mods/mods_controller.dart';
import 'ui/notify/notify_controller.dart';
import 'ui/notify/notify_policy.dart';
import 'ui/widgets/widget_controller.dart';
import 'ui/widgets/widget_feed.dart';
import 'ui/files/files_screen.dart';
import 'ui/new_agent/new_agent_screen.dart';
import 'ui/projects/projects_screen.dart';
import 'data/repositories/project_info_repository.dart';
import 'ui/projects/projects_view_model.dart';
import 'ui/theme/theme_controller.dart';
import 'ui/new_agent/new_agent_view_model.dart';
import 'ui/settings/settings_screen.dart';
import 'ui/shell/tabs.dart';
import 'ui/shell/toast.dart';

/// Everything the screens share, built once at start.
class AppServices {
  AppServices({
    required this.machines,
    required this.cache,
    required this.chatCache,
    required this.prefs,
    this.releases,
    this.notifier,
    this.notifyTaps,
    this.launchLink,
    this.homeWidgets,
  }) {
    chats = ChatRepository(feed: machines, cache: chatCache);
    files = FilesRepository(feed: machines);
    launch = LaunchRepository(feed: machines);
    projectInfo = ProjectInfoRepository(feed: machines);
    agents = AgentsRepository(feed: machines, cache: cache);
    projects = ProjectsViewModel(
      source: agents,
      prefs: prefs,
      machines: () => [for (final m in machines.machines) (m.id, m.name)],
      liveMachines: () => {
        for (final m in machines.machines)
          if (machines.linkStates[m.id] == LinkState.ready) m.id,
      },
    )..start();
    if (notifier case final n?) {
      notify = NotifyController(
        notifier: n,
        source: agents,
        prefs: prefs,
        // Nothing busy in the background: the links can close until the next open.
        onIdleInBackground: () {
          machines.pause();
          agents.pauseFeed();
        },
      );
      agents.keepAlive = () => notify!.shouldWatch;
    }
    // A preview holds the links open in the background like watching does, and shows
    // in the same keep-alive service, with a Close button.
    machines.keepAlive = () =>
        (notify?.shouldWatch ?? false) || preview.current != null;
    preview.addListener(() {
      unawaited(notify?.setPreview(preview.current?.serviceLine));
      if (preview.current == null) machines.keepAliveEnded();
    });
    notifier?.closePressed.listen((_) => unawaited(preview.close()));
    final modsRepository = ModsRepository(feed: machines);
    mods = ModsController(
      backend: modsRepository,
      installer: modsRepository,
      prefs: prefs,
      machines: () => [
        for (final m in machines.machines)
          if (machines.linkStates[m.id] == LinkState.ready) (m.id, m.name),
      ],
    );
    toasts = Toasts();
    drafts.onSaveFailed = (_) => toasts.show(
      "Couldn't save your drafts. Trying again when you leave a chat.",
    );
    answerer = Answerer(source: agents, toasts: toasts);
    chatViewModels = ChatViewModels(
      (item, sendWhenReady) => ChatViewModel(
        backend: chats,
        files: files,
        source: agents,
        initial: item,
        toasts: toasts,
        answerer: answerer,
        sendWhenReady: sendWhenReady,
        drafts: drafts,
      ),
    );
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

  /// Each agent's chat, kept when it is left: draft, photos, outbox, first message.
  late final ChatViewModels chatViewModels;
  late final FilesRepository files;
  late final LaunchRepository launch;
  late final ProjectInfoRepository projectInfo;
  late final ProjectsViewModel projects;
  late final ThemeController theme = ThemeController(prefs: prefs);

  /// What was typed to each agent and not sent, across app runs.
  late final Drafts drafts = Drafts(prefs);
  late final ModsController mods;

  /// The one web preview the app can have open.
  late final PreviewController preview = PreviewController(
    transportFor: machines.previewFor,
  );

  /// What a chat's Preview needs: the machine's ports, the recent ones, the one preview.
  late final ChatPreview chatPreview = ChatPreview(
    backend: PreviewRepository(feed: machines, prefs: prefs),
    controller: preview,
  );

  /// Notifications; none in tests.
  final Notifier? notifier;
  NotifyController? notify;

  /// The home-screen widgets; none in tests.
  final HomeWidgets? homeWidgets;
  HomeWidgetsController? widgets;

  /// Links of tapped notifications and widgets, and the one that launched the app.
  final Stream<String>? notifyTaps;
  final String? launchLink;
  final navigatorKey = GlobalKey<NavigatorState>();

  /// Where newer releases are looked up; none in tests, so they never touch the network.
  final ReleaseSource? releases;
  late final UpdateChecker? updates = releases == null
      ? null
      : UpdateChecker(source: releases!, prefs: prefs, current: appVersion);

  /// On while a newer release is out.
  final updateDot = ValueNotifier(false);
  late final AgentsRepository agents;
  late final Toasts toasts;
  late final HomeViewModel home;
  late final Answerer answerer;

  final _connected = <String, String>{};

  /// Load what was saved, connect every machine, and keep connecting new or edited ones.
  Future<void> start() async {
    await machines.load();
    await home.load();
    await mods.load();
    await projects.load();
    if (notify case final n?) {
      await n.load();
      n.start();
      WidgetsBinding.instance.addObserver(n);
    }
    if (updates case final u?) {
      u.addListener(() => updateDot.value = u.available != null);
      // At most once a day; a failure stays quiet until the person looks in Settings.
      unawaited(u.check());
    }
    // Strips when a machine comes up, throttled inside; never for a mod that is off.
    machines.links.listen((states) {
      if (states.values.contains(LinkState.ready)) mods.refreshStrips();
    });
    if (homeWidgets case final w?) {
      widgets = HomeWidgetsController(
        out: w,
        source: agents,
        links: machines.links,
        // The feed, not the links: in the background the feed stops at once and
        // marks everything stale while the links linger for a grace period.
        live: () =>
            !agents.paused &&
            machines.linkStates.values.contains(LinkState.ready),
        mods: mods,
        theme: theme,
        info: projectInfo,
      )..start();
    }
    machines.changes.listen((_) => _connectChanged());
    _connectChanged();
    WidgetsBinding.instance.addObserver(machines);
    WidgetsBinding.instance.addObserver(chatViewModels);
    await agents.start();
  }

  /// A widget's refresh button: with the app in the background, look once at
  /// every machine and its mods, write the widgets, and rest again.
  Future<void> refreshWidgets() async {
    final resting = agents.paused;
    if (resting) {
      machines.resume();
      agents.resumeFeed();
    }
    await agents.settled();
    await mods.refreshStrips(force: true);
    widgets?.rewrite();
    final front =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (resting && !front && !(machines.keepAlive?.call() ?? false)) {
      machines.pause();
      agents.pauseFeed();
    }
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

class PocketDevDeskApp extends StatefulWidget {
  const PocketDevDeskApp({super.key, required this.services});

  final AppServices services;

  @override
  State<PocketDevDeskApp> createState() => _PocketDevDeskAppState();
}

class _PocketDevDeskAppState extends State<PocketDevDeskApp> {
  AppServices get services => widget.services;
  StreamSubscription<String>? _taps;

  @override
  void initState() {
    super.initState();
    _taps = services.notifyTaps?.listen(_openLink);
    if (services.launchLink case final l?) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openLink(l));
    }
    unawaited(_whatsNew());
  }

  /// After an update, once: what this version added.
  Future<void> _whatsNew() async {
    // The navigator exists only after the first frame.
    await WidgetsBinding.instance.endOfFrame;
    final r = await services.updates?.whatsNew();
    final context = services.navigatorKey.currentContext;
    if (r == null || context == null || !context.mounted) return;
    await showWhatsNew(context, r);
  }

  @override
  void dispose() {
    unawaited(_taps?.cancel());
    super.dispose();
  }

  /// A tapped notification opens that agent's chat, once hc has reported it.
  Future<void> _openLink(String link) async {
    if (parseModLink(link) case final mod?) return _openMod(mod);
    final target = parseAgentLink(link);
    if (target == null) return;
    final (:machineId, :terminal, :runId) = target;
    final item = await services.agents.agents
        .map(
          (all) => all.where(
            (a) => a.machineId == machineId && a.agent.terminal == terminal,
          ),
        )
        .firstWhere((m) => m.isNotEmpty)
        .timeout(const Duration(seconds: 15), onTimeout: () => const [])
        .then((m) => m.firstOrNull);
    final nav = services.navigatorKey.currentState;
    if (item == null || nav == null) {
      services.toasts.show("That agent isn't there any more.");
      return;
    }
    nav.popUntil((r) => r.isFirst);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => _ChatRoute(services: services, item: item),
        ),
      ),
    );
    // The alert was about an agent that is no longer the one at this address.
    final now = item.agent.runId;
    if (runId != null && now != null && now != runId) {
      services.toasts.show('A new agent started here since this alert');
    }
  }

  /// A tapped mod widget opens that mod's page, once its strips are read.
  Future<void> _openMod((String, String) target) async {
    final (machine, name) = target;
    // A mod may have a widget and no home strip.
    (String, String, ModInfo)? find() => [
      for (final s in services.mods.strips) (s.machineId, s.machineName, s.mod),
      for (final w in services.mods.widgets)
        (w.machineId, w.machineName, w.mod),
    ].where((m) => m.$1 == machine && m.$3.name == name).firstOrNull;
    var strip = find();
    if (strip == null) {
      final found = Completer<void>();
      void check() {
        if (find() != null && !found.isCompleted) found.complete();
      }

      services.mods.addListener(check);
      await found.future.timeout(const Duration(seconds: 15), onTimeout: () {});
      services.mods.removeListener(check);
      strip = find();
    }
    final nav = services.navigatorKey.currentState;
    if (strip == null || nav == null) {
      services.toasts.show("That mod isn't on this machine any more.");
      return;
    }
    nav.popUntil((r) => r.isFirst);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => ModPage(
            mods: services.mods.backend,
            machineId: strip!.$1,
            machineName: strip.$2,
            mod: strip.$3,
          ),
        ),
      ),
    );
  }

  /// The terminal screen of an agent: where a prompt the phone could not read shows.
  void _openScreen(BuildContext context, MachineAgent item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AgentScreenPage(
          backend: services.chats,
          source: services.agents,
          item: item,
          toasts: services.toasts,
        ),
      ),
    );
  }

  void _openChat(BuildContext context, MachineAgent item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ChatRoute(services: services, item: item),
      ),
    );
  }

  Future<void> _newAgent(
    BuildContext context, {
    String? machineId,
    String? folder,
  }) async {
    final ready = [
      for (final m in services.machines.machines)
        if (services.machines.linkStates[m.id] == LinkState.ready)
          (m.id, m.name),
    ];
    if (ready.isEmpty) {
      services.toasts.show('No machine is reachable right now.');
      return;
    }
    final agents = await services.agents.agents.first;
    if (!context.mounted) return;
    final nav = Navigator.of(context);
    final vm = NewAgentViewModel(
      launch: services.launch,
      machines: ready,
      agents: agents,
      machineId: ready.any((m) => m.$1 == machineId) ? machineId : null,
      folder: folder,
      remembered: services.projects.remembered,
    );
    await nav.push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: newAgentRoute),
        builder: (_) => NewAgentScreen(
          viewModel: vm,
          files: services.files,
          onStarted: (s) async {
            if (vm.folder case final f? when f.startsWith('/')) {
              unawaited(services.projects.remember(s.machineId, f));
            }
            // The agent shows up once hc reports it; open its chat then.
            final item = await services.agents.agents
                .map(
                  (all) => all.where(
                    (a) =>
                        a.machineId == s.machineId &&
                        a.agent.terminal == s.terminal,
                  ),
                )
                .firstWhere((m) => m.isNotEmpty)
                .timeout(const Duration(seconds: 20), onTimeout: () => const [])
                .then((m) => m.firstOrNull);
            if (item == null) {
              services.toasts.show(
                "Started, but it hasn't shown up yet. It will appear in the list.",
              );
              nav.pop();
              return;
            }
            nav.pushReplacement(
              MaterialPageRoute<void>(
                builder: (_) => _ChatRoute(
                  services: services,
                  item: item,
                  sendWhenReady: s.sendWhenReady,
                ),
              ),
            );
          },
        ),
      ),
    );
    vm.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ThemedApp(
      controller: services.theme,
      navigatorKey: services.navigatorKey,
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
              onOpenScreen: (item) => _openScreen(context, item),
              onNew: () => _newAgent(context),
              top: HomeStrips(controller: services.mods),
              info: services.projectInfo,
            ),
          ),
          projects: Builder(
            builder: (context) => ProjectsScreen(
              viewModel: services.projects,
              info: services.projectInfo,
              onOpenAgent: (item) => _openChat(context, item),
              onFiles: (p) => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => FilesScreen(
                    files: services.files,
                    machineId: p.machineId,
                    machineName: p.machineName,
                    path: p.path,
                  ),
                ),
              ),
              files: services.files,
              toasts: services.toasts,
              machines: () => [
                for (final m in services.machines.machines) (m.id, m.name),
              ],
              onNewAgent: (p) =>
                  _newAgent(context, machineId: p.machineId, folder: p.path),
            ),
          ),
          machines: MachinesScreen(
            repository: services.machines,
            toasts: services.toasts,
          ),
          settings: SettingsScreen(
            theme: services.theme,
            mods: services.mods,
            updates: services.updates,
            notify: services.notify,
          ),
          settingsDot: services.updateDot,
        ),
      ),
    );
  }
}

/// Holds an agent's kept chat view model while the chat is open.
class _ChatRoute extends StatefulWidget {
  const _ChatRoute({
    required this.services,
    required this.item,
    this.sendWhenReady,
  });

  final AppServices services;
  final MachineAgent item;
  final String? sendWhenReady;

  @override
  State<_ChatRoute> createState() => _ChatRouteState();
}

class _ChatRouteState extends State<_ChatRoute> {
  late final ChatViewModel _vm = widget.services.chatViewModels.open(
    widget.item,
    sendWhenReady: widget.sendWhenReady,
  );

  @override
  void dispose() {
    widget.services.chatViewModels.close(_vm);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ChatScreen(viewModel: _vm, preview: widget.services.chatPreview);
}
