import 'dart:async';

import '../models/machine_profile.dart';
import '../services/link.dart';
import '../services/machine_store.dart';
import '../services/pocketd_client.dart';
import 'agents_repository.dart';

enum TestStep { connect, install, hello }

enum TestStatus { running, ok, failed }

/// One line of the machine form's Test.
class TestProgress {
  const TestProgress(
    this.step,
    this.status, {
    this.failure,
    this.detail,
    this.nextStep,
    this.hostKey,
  });

  final TestStep step;
  final TestStatus status;
  final LinkFailure? failure;
  final String? detail;

  /// What the person can do about a failure, in one sentence.
  final String? nextStep;

  /// On success of the last step: the host key the machine presented, to trust on first use.
  final String? hostKey;
}

/// The saved machines, one live link to each, and the form's Test.
class MachinesRepository implements MachineFeed {
  MachinesRepository({required this.store, required this.linkFactory});

  final MachineStore store;
  final Link Function() linkFactory;

  final _machines = <String, MachineProfile>{};
  final _changes = StreamController<void>.broadcast();
  final _links = <String, Link>{};
  final _clients = <String, PocketdClient>{};
  final _states = <String, LinkState>{};
  final _linkStates = StreamController<Map<String, LinkState>>.broadcast();

  @override
  /// Saved machines by name.
  List<MachineProfile> get machines =>
      _machines.values.toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  @override
  /// Fires when machines are added, changed or removed.
  Stream<void> get changes => _changes.stream;

  @override
  Map<String, LinkState> get linkStates => Map.unmodifiable(_states);

  @override
  Stream<Map<String, LinkState>> get links => _linkStates.stream;

  @override
  PocketdClient? clientFor(String id) => _clients[id];

  Future<void> load() async {
    for (final p in await store.load()) {
      _machines[p.id] = p;
    }
    _changes.add(null);
  }

  Future<void> save(MachineProfile profile) async {
    await store.save(profile);
    _machines[profile.id] = profile;
    _changes.add(null);
  }

  Future<void> remove(String id) async {
    await store.remove(id);
    _machines.remove(id);
    await _links.remove(id)?.close();
    _clients.remove(id);
    _states.remove(id);
    _linkStates.add(linkStates);
    _changes.add(null);
  }

  /// Connect to a saved machine and keep its link. Failures set the machine's state; they
  /// never throw, so one machine's trouble stays its own.
  Future<void> connect(String id) async {
    final profile = _machines[id];
    if (profile == null) {
      return;
    }
    await _links.remove(id)?.close();
    final link = linkFactory();
    _links[id] = link;
    _setState(id, LinkState.connecting);
    link.states.listen((s) => _setState(id, s));
    try {
      await link.connect(profile);
      _clients[id] = PocketdClient(link);
      _setState(id, LinkState.ready);
      final seen = link.observedHostKey;
      if (profile.hostKey == null && seen != null) {
        await save(profile.copyWith(hostKey: seen));
      }
    } on LinkError catch (e) {
      _setState(
        id,
        _needsAttention(e.kind) ? LinkState.attention : LinkState.closed,
      );
    }
  }

  void _setState(String id, LinkState state) {
    _states[id] = state;
    _linkStates.add(linkStates);
  }

  static bool _needsAttention(LinkFailure f) => const {
    LinkFailure.authFailed,
    LinkFailure.hostKeyChanged,
    LinkFailure.unsupportedArch,
    LinkFailure.hcMissing,
    LinkFailure.versionMismatch,
    LinkFailure.installFailed,
  }.contains(f);

  /// Try a machine on a throwaway link, reporting each step. The link is always closed.
  Stream<TestProgress> test(MachineProfile profile) async* {
    final link = linkFactory();
    yield const TestProgress(TestStep.connect, TestStatus.running);
    try {
      await link.connect(profile);
      for (final step in TestStep.values) {
        yield TestProgress(
          step,
          TestStatus.ok,
          hostKey: step == TestStep.hello ? link.observedHostKey : null,
        );
      }
    } on LinkError catch (e) {
      yield* _failed(e.kind, e.detail);
    } on Object catch (e) {
      yield* _failed(LinkFailure.unreachable, '$e');
    } finally {
      await link.close();
    }
  }

  Stream<TestProgress> _failed(LinkFailure kind, String detail) async* {
    final at = stepOf(kind);
    for (final done in TestStep.values.takeWhile((s) => s != at)) {
      yield TestProgress(done, TestStatus.ok);
    }
    yield TestProgress(
      at,
      TestStatus.failed,
      failure: kind,
      detail: detail,
      nextStep: nextStepText(kind),
    );
  }

  /// Which step of the Test a failure belongs to.
  static TestStep stepOf(LinkFailure kind) => switch (kind) {
    LinkFailure.unreachable ||
    LinkFailure.authFailed ||
    LinkFailure.hostKeyChanged => TestStep.connect,
    LinkFailure.unsupportedArch ||
    LinkFailure.hcMissing ||
    LinkFailure.installFailed => TestStep.install,
    LinkFailure.hcNotRunning ||
    LinkFailure.versionMismatch ||
    LinkFailure.closed => TestStep.hello,
  };

  /// What to do next, in words a person can act on.
  static String nextStepText(LinkFailure kind) => switch (kind) {
    LinkFailure.unreachable =>
      'Check the address and port, and that the machine is on and reachable.',
    LinkFailure.authFailed => 'The machine refused this sign-in. Check the user name and the key or password.',
    LinkFailure.hostKeyChanged =>
      "This machine's key changed. Check it before trusting the new one.",
    LinkFailure.unsupportedArch =>
      "This machine's processor is not supported yet.",
    LinkFailure.hcMissing =>
      'Install herdr-core on this machine, then test again.',
    LinkFailure.hcNotRunning =>
      'Start herdr-core on this machine, then test again.',
    LinkFailure.installFailed => 'The helper could not be installed. Check free space and write access to your home folder.',
    LinkFailure.versionMismatch => 'The helper on this machine is a different version. Update the app, then test again.',
    LinkFailure.closed => 'The connection dropped. Test again.',
  };
}
