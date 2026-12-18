import 'dart:async';

import 'package:pocketdevdesk/data/models/machine_profile.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/services/cache_store.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/services/pocketd_client.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/data/wire/ask.dart';

import 'fakes.dart';

class MemoryCache implements CacheStore {
  MemoryCache([Map<String, List<Agent>>? initial]) : data = initial ?? {};
  Map<String, List<Agent>> data;

  @override
  Future<Map<String, List<Agent>>> load() async => data;

  @override
  Future<void> save(Map<String, List<Agent>> agents) async => data = agents;
}

class MemoryPrefs implements PrefStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

/// Machines and their links, scripted by the test.
class FakeFeed implements MachineFeed {
  final _profiles = <MachineProfile>[];
  final fakeLinks = <String, FakeLink>{};
  final _states = <String, LinkState>{};
  final _stateCtl = StreamController<Map<String, LinkState>>.broadcast();
  final _changeCtl = StreamController<void>.broadcast();

  FakeLink add(
    String id, {
    List<Agent> agents = const [],
    LinkState state = LinkState.ready,
  }) {
    _profiles.add(
      MachineProfile(
        id: id,
        name: 'machine $id',
        host: 'h',
        user: 'u',
        auth: const PasswordAuth('p'),
      ),
    );
    final link = FakeLink();
    link.handlers['agents.subscribe'] = (_) => {
      'agents': [for (final a in agents) a.toJson()],
    };
    fakeLinks[id] = link;
    _states[id] = state;
    _changeCtl.add(null);
    return link;
  }

  void setState(String id, LinkState s) {
    _states[id] = s;
    _stateCtl.add(Map.of(_states));
  }

  @override
  List<MachineProfile> get machines => List.of(_profiles);
  @override
  Stream<void> get changes => _changeCtl.stream;
  @override
  PocketdClient? clientFor(String id) => fakeLinks[id] == null
      ? null
      : _clients[fakeLinks[id]!] ??= PocketdClient(fakeLinks[id]!);

  /// One client per link, as the real feed keeps one per connection.
  final _clients = Expando<PocketdClient>();

  /// The link reconnects: a new connection (and client) for the same machine.
  FakeLink reconnect(String id) {
    final link = FakeLink()..handlers.addAll(fakeLinks[id]!.handlers);
    fakeLinks[id] = link;
    setState(id, LinkState.ready);
    return link;
  }

  @override
  Map<String, LinkState> get linkStates => Map.of(_states);
  @override
  Stream<Map<String, LinkState>> get links => _stateCtl.stream;
}

Agent agent(
  String terminal, {
  Phase phase = Phase.idle,
  int since = 1000,
  String title = 'Fix the thing',
  String cwd = '/home/me/proj',
  String? projectRoot,
  String? workspace,
  Ask? ask,
  AgentKind kind = AgentKind.claude,
  String? activity,
  bool hasChat = true,
  String? runId,
}) => Agent(
  terminal: terminal,
  kind: kind,
  title: title,
  cwd: cwd,
  projectRoot: projectRoot,
  workspace: workspace,
  phase: phase,
  phaseSinceMs: since,
  hasChat: hasChat,
  ask: ask,
  activity: activity,
  runId: runId,
);

Ask ask({
  String id = 'a1',
  Risk risk = Risk.normal,
  String command = 'ls -la',
}) => Ask(
  id: id,
  kind: AskKind.permission,
  subject: 'Run a command',
  command: command,
  risk: risk,
  choices: const [
    Choice(id: '1', label: 'Yes', primary: true),
    Choice(id: '2', label: 'No', primary: false),
  ],
);

MachineAgent onMachine(
  String id,
  Agent a, {
  bool stale = false,
  String? reason,
  DateTime? seenAt,
}) => MachineAgent(
  machineId: id,
  machineName: 'machine $id',
  agent: a,
  stale: stale,
  offlineReason: reason,
  seenAt: seenAt,
);

class FakeSource implements AgentsSource {
  @override
  List<String> ovcharDown = const [];

  FakeSource(this.list);
  List<MachineAgent> list;
  Object? answerError;
  final answers = <(String, String)>[];

  @override
  Stream<List<MachineAgent>> get agents async* {
    yield list;
  }

  @override
  Future<void> answer(MachineAgent a, String choiceId) async {
    answers.add((a.agent.terminal, choiceId));
    if (answerError != null) throw answerError!;
  }

  @override
  Future<void> answerMany(MachineAgent a, List<String> choiceIds) async {
    answers.add((a.agent.terminal, choiceIds.join(',')));
    if (answerError != null) throw answerError!;
  }
}

FakeSource sourceOf(List<MachineAgent> list) => FakeSource(list);
