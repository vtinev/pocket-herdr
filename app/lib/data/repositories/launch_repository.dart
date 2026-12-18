import '../services/link.dart';
import '../services/pocketd_client.dart';
import '../wire/launch.dart';
import 'agents_repository.dart';

/// Starting new agents on a machine.
abstract interface class LaunchBackend {
  Future<Kinds> kinds(String machineId);

  /// Where [machineId] starts new agents.
  LaunchVia via(String machineId);

  /// Who new agents on [machineId] run as, when its pocketd said.
  String? owner(String machineId);

  /// Starts Ovchar's supervisor on [machineId].
  Future<void> startOvchar(String machineId);

  /// Returns the new agent's terminal.
  Future<String> start(String machineId, StartRequest request);
}

class LaunchRepository implements LaunchBackend {
  LaunchRepository({required this.feed});

  final MachineFeed feed;

  PocketdClient _client(String machineId) {
    final c = feed.clientFor(machineId);
    if (c == null || feed.linkStates[machineId] != LinkState.ready) {
      throw StateError('This machine is not reachable.');
    }
    return c;
  }

  @override
  Future<Kinds> kinds(String machineId) => _client(machineId).kinds();

  @override
  LaunchVia via(String machineId) =>
      feed.clientFor(machineId)?.launchVia ?? LaunchVia.hc;

  @override
  String? owner(String machineId) => feed.clientFor(machineId)?.user;

  @override
  Future<void> startOvchar(String machineId) =>
      _client(machineId).startOvchar();

  @override
  Future<String> start(String machineId, StartRequest request) =>
      _client(machineId).start(request);
}
