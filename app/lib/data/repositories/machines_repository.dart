import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../models/machine_profile.dart';
import '../services/backends_found.dart';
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
    this.presentedKey,
    this.jump = false,
    this.found,
  });

  final TestStep step;
  final TestStatus status;
  final LinkFailure? failure;
  final String? detail;

  /// What the person can do about a failure, in one sentence.
  final String? nextStep;

  /// On success of the last step: the host key the machine presented, to trust on first use.
  final String? hostKey;

  /// On a failed [LinkFailure.hostKeyChanged]: the key presented instead of the pinned one.
  final String? presentedKey;

  /// On a failed [LinkFailure.hostKeyChanged]: true when it was the jump host's key.
  final bool jump;

  /// On the last line (success or failure): what the machine has, herdr-core and tmux,
  /// once the Test got that far. `null` when it stopped before.
  final BackendsFound? found;
}

/// What [MachinesRepository.repin] did.
enum RepinResult {
  /// The new key is saved.
  done,

  /// The stored machine is not the one that was tested any more: nothing written.
  changed,

  /// Reading or writing the stored machine failed: nothing written.
  failed,
}

/// The saved machines, one live link to each, and the form's Test.
class MachinesRepository with WidgetsBindingObserver implements MachineFeed {
  MachinesRepository({
    required this.store,
    required this.linkFactory,
    this.reconnectDelay = defaultReconnectDelay,
    this.backgroundGrace = const Duration(seconds: 30),
    this.steadyAfter = const Duration(seconds: 60),
  });

  /// How long a link must stay ready before its reconnect backoff starts over: a link
  /// that drops right after each connect keeps backing off.
  final Duration steadyAfter;
  final _steady = <String, Timer>{};

  /// How long links stay up in the background (a glance at another app) before they
  /// close; pocketd then stops everything it does for this phone.
  final Duration backgroundGrace;
  Timer? _idle;

  /// In the background (paused or hidden) since the last lifecycle change.
  bool _background = false;

  /// 2 s, 4 s, 8 s ... up to a minute, with jitter so machines do not retry in step.
  static Duration defaultReconnectDelay(int attempt) {
    final seconds = min(60, 2 << min(attempt, 5));
    return Duration(
      milliseconds: (seconds * 1000 * (0.75 + Random().nextDouble() * 0.5))
          .round(),
    );
  }

  /// How long to wait before reconnect attempt number `attempt` (0 for the first).
  final Duration Function(int attempt) reconnectDelay;

  final MachineStore store;
  final Link Function() linkFactory;

  final _machines = <String, MachineProfile>{};
  final _changes = StreamController<void>.broadcast();
  final _links = <String, Link>{};
  final _clients = <String, PocketdClient>{};
  final _states = <String, LinkState>{};
  final _linkStates = StreamController<Map<String, LinkState>>.broadcast();
  final _stateSubs = <String, StreamSubscription<LinkState>>{};
  final _timers = <String, Timer>{};
  final _attempts = <String, int>{};
  bool _paused = false;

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

  /// The preview side of a machine's link, while that link is ready.
  PreviewTransport? previewFor(String id) {
    // `Object?`: a Link is not a PreviewTransport by type, so `is` must start wider.
    final Object? link = _links[id];
    return _states[id] == LinkState.ready && link is PreviewTransport
        ? link
        : null;
  }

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

  /// Trust a host key that changed. Writes only the one pin ([jump]: the jump host's,
  /// else the machine's) of the stored machine [tested] was made from, and only while
  /// that stored machine still has the same address, port, user, jump host and pin.
  Future<RepinResult> repin(
    MachineProfile tested, {
    required bool jump,
    required String presentedKey,
  }) async {
    final MachineProfile? stored;
    try {
      stored = (await store.load()).where((p) => p.id == tested.id).firstOrNull;
    } on Object {
      return RepinResult.failed;
    }
    if (stored == null ||
        stored.host != tested.host ||
        stored.port != tested.port ||
        stored.user != tested.user ||
        stored.jumpHost != tested.jumpHost ||
        (jump ? stored.jumpHostKey : stored.hostKey) !=
            (jump ? tested.jumpHostKey : tested.hostKey)) {
      return RepinResult.changed;
    }
    try {
      await save(
        jump
            ? stored.copyWith(jumpHostKey: presentedKey)
            : stored.copyWith(hostKey: presentedKey),
      );
    } on Object {
      return RepinResult.failed;
    }
    return RepinResult.done;
  }

  Future<void> remove(String id) async {
    await store.remove(id);
    _machines.remove(id);
    _timers.remove(id)?.cancel();
    _steady.remove(id)?.cancel();
    await _stateSubs.remove(id)?.cancel();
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
    _timers.remove(id)?.cancel();
    // The new link is the machine's before the first await, so a second connect() that
    // arrives meanwhile replaces this one instead of running beside it.
    final oldSub = _stateSubs.remove(id);
    final old = _links.remove(id);
    // The old link's client dies with it: nothing may be sent over it meanwhile.
    _clients.remove(id);
    _steady.remove(id)?.cancel();
    final link = linkFactory();
    _links[id] = link;
    _setState(id, LinkState.connecting);
    await oldSub?.cancel();
    await old?.close();
    if (!identical(_links[id], link)) {
      await link.close();
      return;
    }
    // Only the current link speaks for the machine: a replaced one closing is not a drop.
    _stateSubs[id] = link.states.listen((s) {
      if (!identical(_links[id], link)) return;
      _setState(id, s);
      if (s != LinkState.ready) _steady.remove(id)?.cancel();
      if (s == LinkState.closed) {
        // A dropped link answers nothing: callers see "not connected", never an
        // answer sent into a dead link.
        _clients.remove(id);
        _scheduleReconnect(id);
      }
    });
    try {
      await link.connect(profile);
      if (!identical(_links[id], link)) {
        // Replaced or removed while it was starting: it must not speak for the machine.
        await link.close();
        return;
      }
      _clients[id] = PocketdClient(link);
      _steady[id] = Timer(steadyAfter, () {
        _steady.remove(id);
        _attempts[id] = 0;
      });
      _setState(id, LinkState.ready);
      final seen = link.observedHostKey;
      final seenJump = profile.jumpHost == null
          ? null
          : link.observedJumpHostKey;
      if ((profile.hostKey == null && seen != null) ||
          (profile.jumpHostKey == null && seenJump != null)) {
        await save(
          profile.copyWith(
            hostKey: profile.hostKey ?? seen,
            jumpHostKey: profile.jumpHostKey ?? seenJump,
          ),
        );
      }
    } on LinkError catch (e) {
      if (!identical(_links[id], link)) return;
      final attention = _needsAttention(e.kind);
      _setState(id, attention ? LinkState.attention : LinkState.closed);
      // A refused sign-in or a changed key needs the person; retrying would only repeat it.
      if (!attention) {
        _scheduleReconnect(id);
      }
    }
  }

  void _scheduleReconnect(String id) {
    if (_paused || _timers.containsKey(id) || !_machines.containsKey(id)) {
      return;
    }
    final attempt = _attempts[id] ?? 0;
    _attempts[id] = attempt + 1;
    _timers[id] = Timer(reconnectDelay(attempt), () {
      _timers.remove(id);
      unawaited(connect(id));
    });
  }

  /// In the background nothing retries: it costs the person's battery and radio.
  void pause() {
    _paused = true;
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    _idle?.cancel();
    _idle = Timer(backgroundGrace, _closeLinks);
  }

  void _closeLinks() {
    for (final id in _links.keys.toList()) {
      unawaited(_stateSubs.remove(id)?.cancel());
      unawaited(_links.remove(id)!.close());
      _clients.remove(id);
      _steady.remove(id)?.cancel();
      _setState(id, LinkState.closed);
    }
  }

  /// Back in front: machines that are down reconnect at once.
  void resume() {
    _paused = false;
    _idle?.cancel();
    _idle = null;
    for (final id in _machines.keys) {
      if (_states[id] == LinkState.closed) {
        _attempts[id] = 0;
        unawaited(connect(id));
      }
    }
  }

  /// True while notifications watch agents or a preview is open: then links keep
  /// reconnecting in the background (behind the keep-alive service) instead of pausing.
  bool Function()? keepAlive;

  /// Call when [keepAlive] may have turned false (a preview closed). In the background
  /// the links then close after [backgroundGrace], as when the app has just left.
  void keepAliveEnded() {
    if (_background && !(keepAlive?.call() ?? false)) pause();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _background = false;
      resume();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _background = true;
      if (!(keepAlive?.call() ?? false)) pause();
    }
  }

  Future<void> dispose() async {
    pause();
    _idle?.cancel();
    for (final t in _steady.values) {
      t.cancel();
    }
    _steady.clear();
    for (final s in _stateSubs.values) {
      await s.cancel();
    }
    _stateSubs.clear();
    for (final l in _links.values) {
      await l.close();
    }
    _links.clear();
  }

  void _setState(String id, LinkState state) {
    _states[id] = state;
    _linkStates.add(linkStates);
  }

  static bool _needsAttention(LinkFailure f) => linkNeedsAttention.contains(f);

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
          found: step == TestStep.hello ? link.found : null,
        );
      }
    } on LinkError catch (e) {
      yield* _failed(e, link.found);
    } on Object catch (e) {
      yield* _failed(LinkError(LinkFailure.unreachable, '$e'), link.found);
    } finally {
      await link.close();
    }
  }

  Stream<TestProgress> _failed(LinkError e, [BackendsFound? found]) async* {
    final kind = e.kind;
    final at = stepOf(kind);
    for (final done in TestStep.values.takeWhile((s) => s != at)) {
      yield TestProgress(done, TestStatus.ok);
    }
    yield TestProgress(
      at,
      TestStatus.failed,
      failure: kind,
      detail: e.detail,
      nextStep: nextStepText(kind),
      presentedKey: e.presentedKey,
      jump: e.jump,
      found: found,
    );
  }

  /// Which step of the Test a failure belongs to.
  static TestStep stepOf(LinkFailure kind) => switch (kind) {
    LinkFailure.unreachable ||
    LinkFailure.authFailed ||
    LinkFailure.hostKeyChanged => TestStep.connect,
    LinkFailure.unsupportedArch ||
    LinkFailure.hcMissing ||
    LinkFailure.tmuxMissing ||
    LinkFailure.installFailed => TestStep.install,
    LinkFailure.hcNotRunning ||
    LinkFailure.versionMismatch ||
    LinkFailure.closed => TestStep.hello,
  };

  /// What to do next, in words a person can act on.
  static String nextStepText(LinkFailure kind) => switch (kind) {
    LinkFailure.unreachable =>
      'Check the address and port, and that the machine is on and reachable. '
      'WSL on Windows needs a one-time setup, shown below.',
    LinkFailure.authFailed => 'The machine refused this sign-in. Check the user name and the key or password.',
    LinkFailure.hostKeyChanged => 'A key changed since the first connection. Compare the fingerprints before trusting the new one.',
    LinkFailure.unsupportedArch =>
      "This machine's processor is not supported yet.",
    LinkFailure.hcMissing =>
      'Install herdr-core on this machine, then test again.',
    LinkFailure.tmuxMissing =>
      'Install tmux on this machine, or choose herdr-core, then test again.',
    LinkFailure.hcNotRunning =>
      'Start herdr-core on this machine, then test again.',
    LinkFailure.installFailed => 'The helper could not be installed. Check free space and write access to your home folder.',
    LinkFailure.versionMismatch => 'The helper on this machine is a different version. Update the app, then test again.',
    LinkFailure.closed => 'The connection dropped. Test again.',
  };
}
