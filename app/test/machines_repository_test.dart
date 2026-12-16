import 'package:flutter/widgets.dart';

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/models/machine_profile.dart';
import 'package:pocketdevdesk/data/repositories/machines_repository.dart';
import 'package:pocketdevdesk/data/services/backends_found.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/services/machine_store.dart';
import 'package:pocketdevdesk/data/wire/preview.dart';

import 'support/fakes.dart';
import 'support/memory_store.dart';

const profile = MachineProfile(
  id: 'm',
  name: 'm',
  host: 'h',
  user: 'u',
  auth: PasswordAuth('p'),
);

/// A link whose connect fails with [failure], or succeeds when it is null.
class DroppingLink extends FakeLink {
  final stateCtl = StreamController<LinkState>.broadcast();
  int connects = 0;
  LinkFailure? failWith;

  @override
  Stream<LinkState> get states => stateCtl.stream;

  @override
  Future<void> connect(MachineProfile profile) async {
    connects++;
    if (failWith != null) throw LinkError(failWith!, 'x');
  }
}

class ScriptedLink extends FakeLink {
  ScriptedLink(this.failure, {this.key});
  final LinkFailure? failure;
  final String? key;
  bool closed = false;

  @override
  String? get observedHostKey => key;

  String? jump;

  @override
  String? get observedJumpHostKey => jump;

  @override
  Future<void> connect(MachineProfile profile) async {
    if (failure != null) throw LinkError(failure!, 'because');
  }

  @override
  Future<void> close() async => closed = true;
}

/// A link whose connect waits until the test lets it finish.
class HeldLink extends FakeLink {
  final gate = Completer<void>();
  bool closed = false;
  bool started = false;

  @override
  Future<void> connect(MachineProfile profile) async {
    started = true;
    await gate.future;
  }

  @override
  Future<void> close() async => closed = true;
}

MachinesRepository repo(Link Function() link) => MachinesRepository(
  store: MachineStore(MemorySecretStore()),
  linkFactory: link,
);

void main() {
  test('test_reports_each_failure_cause', () async {
    const expectedStep = {
      LinkFailure.unreachable: TestStep.connect,
      LinkFailure.authFailed: TestStep.connect,
      LinkFailure.hostKeyChanged: TestStep.connect,
      LinkFailure.unsupportedArch: TestStep.install,
      LinkFailure.hcMissing: TestStep.install,
      LinkFailure.tmuxMissing: TestStep.install,
      LinkFailure.installFailed: TestStep.install,
      LinkFailure.hcNotRunning: TestStep.hello,
      LinkFailure.versionMismatch: TestStep.hello,
      LinkFailure.closed: TestStep.hello,
    };
    final seen = <String>{};
    for (final kind in LinkFailure.values) {
      final links = <ScriptedLink>[];
      final r = repo(() {
        final link = ScriptedLink(kind);
        links.add(link);
        return link;
      });
      final events = await r.test(profile).toList();
      final last = events.last;
      expect(last.status, TestStatus.failed, reason: '$kind');
      expect(last.failure, kind);
      expect(last.step, expectedStep[kind], reason: '$kind');
      expect(last.nextStep, isNotEmpty);
      expect(
        seen.add(last.nextStep!),
        isTrue,
        reason: 'each cause has its own next step: $kind',
      );
      // Steps before the failing one are reported as done.
      expect(
        events.where((e) => e.status == TestStatus.ok).map((e) => e.step),
        TestStep.values.takeWhile((s) => s != last.step),
      );
      expect(
        links.single.closed,
        isTrue,
        reason: 'the throwaway link is always closed',
      );
    }
  });

  test('the two next steps the person most needs are worded exactly', () async {
    Future<String?> next(LinkFailure k) async => (await repo(
      () => ScriptedLink(k),
    ).test(profile).toList()).last.nextStep;
    expect(
      await next(LinkFailure.hcMissing),
      'Install herdr-core on this machine, then test again.',
    );
    expect(
      await next(LinkFailure.tmuxMissing),
      'Install tmux on this machine, or choose herdr-core, then test again.',
    );
    expect(
      await next(LinkFailure.hostKeyChanged),
      'A key changed since the first connection. Compare the fingerprints before trusting the new one.',
    );
  });

  test('the_test_reports_what_the_machine_has', () async {
    const found = BackendsFound(tmuxInstalled: true, tmuxVersion: '3.5a');
    final ok = await repo(() => ScriptedLink(null)..found = found)
        .test(profile)
        .toList();
    expect(ok.last.status, TestStatus.ok);
    expect(ok.last.found, found);
    expect(ok.where((e) => e.found != null), hasLength(1));

    final missing = await repo(
      () => ScriptedLink(LinkFailure.hcMissing)..found = found,
    ).test(profile).toList();
    expect(missing.last.status, TestStatus.failed);
    expect(missing.last.found, found);

    final early = await repo(() => ScriptedLink(LinkFailure.unreachable))
        .test(profile)
        .toList();
    expect(early.last.found, isNull);
  });

  test('a good test reports every step and the host key to trust', () async {
    final events = await repo(() => ScriptedLink(null, key: 'ssh-ed25519:ff'))
        .test(profile)
        .toList();
    expect(events.last.status, TestStatus.ok);
    expect(events.last.step, TestStep.hello);
    expect(events.last.hostKey, 'ssh-ed25519:ff');
    expect(
      events.where((e) => e.status == TestStatus.ok).map((e) => e.step),
      TestStep.values,
    );
  });

  test('a_changed_key_test_carries_the_presented_key', () async {
    for (final jump in [false, true]) {
      final events = await repo(
        () => KeyChangedLink(
          LinkError.keyChanged(
            'x presented a different host key',
            presentedKey: 'ssh-ed25519:bb',
            jump: jump,
          ),
        ),
      ).test(profile).toList();
      final last = events.last;
      expect(last.status, TestStatus.failed);
      expect(last.failure, LinkFailure.hostKeyChanged);
      expect(last.presentedKey, 'ssh-ed25519:bb', reason: 'jump: $jump');
      expect(last.jump, jump);
      expect(last.detail, 'x presented a different host key');
    }
  });

  test('other_failures_carry_no_presented_key', () async {
    final last = (await repo(
      () => ScriptedLink(LinkFailure.authFailed),
    ).test(profile).toList()).last;
    expect(last.presentedKey, isNull);
    expect(last.jump, isFalse);
  });

  group('repin', () {
    const pinned = MachineProfile(
      id: 'm',
      name: 'm',
      host: 'h',
      user: 'u',
      auth: PasswordAuth('p'),
      hostKey: 'ssh-ed25519:aa',
      jumpHost: 'me@bastion',
      jumpHostKey: 'ssh-ed25519:j1',
    );

    test('writes_only_the_machines_pin', () async {
      final r = repo(() => ScriptedLink(null));
      await r.save(pinned);
      final result = await r.repin(
        pinned,
        jump: false,
        presentedKey: 'ssh-ed25519:bb',
      );
      expect(result, RepinResult.done);
      final stored = (await r.store.load()).single;
      expect(stored.hostKey, 'ssh-ed25519:bb');
      expect(stored.jumpHostKey, 'ssh-ed25519:j1');
      expect(r.machines.single.hostKey, 'ssh-ed25519:bb');
    });

    test('writes_only_the_jump_hosts_pin', () async {
      final r = repo(() => ScriptedLink(null));
      await r.save(pinned);
      final result = await r.repin(
        pinned,
        jump: true,
        presentedKey: 'ssh-ed25519:j2',
      );
      expect(result, RepinResult.done);
      final stored = (await r.store.load()).single;
      expect(stored.jumpHostKey, 'ssh-ed25519:j2');
      expect(stored.hostKey, 'ssh-ed25519:aa');
    });

    test('writes_nothing_but_the_pin_even_from_an_edited_form', () async {
      final r = repo(() => ScriptedLink(null));
      await r.save(pinned);
      // The form's profile has a new name and password typed, not saved.
      final tested = pinned.copyWith(
        name: 'typed',
        auth: const PasswordAuth('new'),
      );
      await r.repin(tested, jump: false, presentedKey: 'ssh-ed25519:bb');
      final stored = (await r.store.load()).single;
      expect(stored.name, 'm');
      expect((stored.auth as PasswordAuth).password, 'p');
    });

    test('refuses_when_the_stored_pin_is_not_the_one_shown', () async {
      final r = repo(() => ScriptedLink(null));
      await r.save(pinned.copyWith(hostKey: 'ssh-ed25519:zz'));
      final result = await r.repin(
        pinned,
        jump: false,
        presentedKey: 'ssh-ed25519:bb',
      );
      expect(result, RepinResult.changed);
      expect((await r.store.load()).single.hostKey, 'ssh-ed25519:zz');
    });

    test('refuses_when_the_stored_address_changed', () async {
      final r = repo(() => ScriptedLink(null));
      await r.save(pinned.copyWith(host: 'other'));
      expect(
        await r.repin(pinned, jump: false, presentedKey: 'ssh-ed25519:bb'),
        RepinResult.changed,
      );
      expect((await r.store.load()).single.hostKey, 'ssh-ed25519:aa');
    });

    test('refuses_a_machine_that_is_not_saved', () async {
      final r = repo(() => ScriptedLink(null));
      expect(
        await r.repin(pinned, jump: false, presentedKey: 'ssh-ed25519:bb'),
        RepinResult.changed,
      );
      expect(await r.store.load(), isEmpty);
    });

    test('a_failed_write_keeps_the_old_pin', () async {
      final secrets = FlakySecretStore();
      final r = MachinesRepository(
        store: MachineStore(secrets),
        linkFactory: () => ScriptedLink(null),
      );
      await r.save(pinned);
      secrets.failWrites = true;
      expect(
        await r.repin(pinned, jump: false, presentedKey: 'ssh-ed25519:bb'),
        RepinResult.failed,
      );
      expect((await r.store.load()).single.hostKey, 'ssh-ed25519:aa');
      expect(r.machines.single.hostKey, 'ssh-ed25519:aa');
    });
  });

  test('saving keeps machines sorted by name and lists them', () async {
    final r = repo(() => ScriptedLink(null));
    await r.save(profile.copyWith(name: 'zeta'));
    await r.save(
      MachineProfile(
        id: 'n',
        name: 'alpha',
        host: 'h',
        user: 'u',
        auth: const PasswordAuth('p'),
      ),
    );
    expect(r.machines.map((m) => m.name), ['alpha', 'zeta']);
    await r.remove('m');
    expect(r.machines.map((m) => m.name), ['alpha']);
  });

  test('a dropped link is reconnected, with backoff, and a refused sign-in is not retried', () async {
    final links = <DroppingLink>[];
    var failing = false;
    final delays = <int>[];
    final r = MachinesRepository(
      store: MachineStore(MemorySecretStore()),
      linkFactory: () => DroppingLink()
        ..failWith = failing ? LinkFailure.unreachable : null
        ..also(links),
      reconnectDelay: (attempt) {
        delays.add(attempt);
        return Duration.zero;
      },
    );
    await r.save(profile);
    await r.connect('m');
    expect(r.linkStates['m'], LinkState.ready);
    // The link drops (radio lost, herdr-core restarted): it comes back by itself.
    links.last.stateCtl.add(LinkState.closed);
    await until(
      () => links.length == 2 && r.linkStates['m'] == LinkState.ready,
    );
    expect(links, hasLength(2));
    expect(r.linkStates['m'], LinkState.ready);
    // A failing reconnect backs off and keeps trying.
    failing = true;
    final next = links.length;
    links.last.stateCtl.add(LinkState.closed);
    await until(() => links.length > next + 1 && delays.last > 1);
    expect(links.length, greaterThan(next + 1));
    expect(delays.last, greaterThan(1), reason: 'attempt count grows');
    // A refused sign-in needs the person: no retry.
    final stop = links.length;
    r.pause();
    await pumpEventQueue(times: 200);
    expect(
      links.length,
      stop,
      reason: 'nothing retries while the app is in the background',
    );
    await r.dispose();
  });

  group('the reconnect backoff', () {
    Future<(MachinesRepository, List<DroppingLink>, List<int>)> up(
      Duration steadyAfter,
    ) async {
      final links = <DroppingLink>[];
      final attempts = <int>[];
      final r = MachinesRepository(
        store: MachineStore(MemorySecretStore()),
        linkFactory: () => DroppingLink()..also(links),
        reconnectDelay: (attempt) {
          attempts.add(attempt);
          return Duration.zero;
        },
        steadyAfter: steadyAfter,
      );
      await r.save(profile);
      await r.connect('m');
      return (r, links, attempts);
    }

    Future<void> dropAndWait(
      MachinesRepository r,
      List<DroppingLink> links,
    ) async {
      final n = links.length;
      links.last.stateCtl.add(LinkState.closed);
      for (var i = 0; i < 100; i++) {
        if (links.length > n && r.linkStates['m'] == LinkState.ready) return;
        await pumpEventQueue();
      }
      fail('it did not come back');
    }

    test('grows_while_each_link_drops_right_after_it_connects', () async {
      final (r, links, attempts) = await up(const Duration(hours: 1));
      for (var i = 0; i < 3; i++) {
        await dropAndWait(r, links);
      }
      expect(attempts, [0, 1, 2]);
      await r.dispose();
    });

    test('starts_over_once_a_link_stayed_up', () async {
      final (r, links, attempts) = await up(Duration.zero);
      for (var i = 0; i < 3; i++) {
        await pumpEventQueue();
        await dropAndWait(r, links);
      }
      expect(attempts, [0, 0, 0]);
      await r.dispose();
    });
  });

  test('a_dropped_link_has_no_client', () async {
    final links = <DroppingLink>[];
    final r = MachinesRepository(
      store: MachineStore(MemorySecretStore()),
      linkFactory: () => DroppingLink()..also(links),
      reconnectDelay: (_) => const Duration(hours: 1),
    );
    await r.save(profile);
    await r.connect('m');
    expect(r.clientFor('m'), isNotNull);
    links.last.stateCtl.add(LinkState.closed);
    await pumpEventQueue();
    expect(r.clientFor('m'), isNull, reason: 'nothing goes into a dead link');
    await r.dispose();
  });

  test('a_watched_app_keeps_reconnecting_in_the_background', () async {
    final links = <DroppingLink>[];
    final r = MachinesRepository(
      store: MachineStore(MemorySecretStore()),
      linkFactory: () => DroppingLink()..also(links),
      reconnectDelay: (_) => Duration.zero,
    )..keepAlive = () => true;
    await r.save(profile);
    await r.connect('m');
    r.didChangeAppLifecycleState(AppLifecycleState.paused);
    links.last.stateCtl.add(LinkState.closed);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(links, hasLength(2), reason: 'watching for asks needs the link');
    await r.dispose();
  });

  test('a_second_connect_replaces_a_link_that_is_still_starting', () async {
    final links = <HeldLink>[];
    final r = repo(() {
      final l = HeldLink();
      links.add(l);
      return l;
    });
    await r.save(profile);
    final first = r.connect('m');
    final second = r.connect('m');
    await pumpEventQueue();
    expect(links, hasLength(2));
    for (final l in links) {
      l.gate.complete();
    }
    await Future.wait([first, second]);
    expect(links[0].closed, isTrue, reason: 'the replaced link is closed');
    expect(links[1].closed, isFalse);
    expect(r.linkStates['m'], LinkState.ready);
    await r.dispose();
  });

  test('an auth failure is not retried', () async {
    var made = 0;
    final r = MachinesRepository(
      store: MachineStore(MemorySecretStore()),
      linkFactory: () {
        made++;
        return DroppingLink()..failWith = LinkFailure.authFailed;
      },
      reconnectDelay: (_) => Duration.zero,
    );
    await r.save(profile);
    await r.connect('m');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(made, 1);
    expect(r.linkStates['m'], LinkState.attention);
    await r.dispose();
  });

  test('coming back to the app reconnects machines that are down', () async {
    final links = <DroppingLink>[];
    final r = MachinesRepository(
      store: MachineStore(MemorySecretStore()),
      linkFactory: () => DroppingLink()..also(links),
      reconnectDelay: (_) => const Duration(hours: 1),
    );
    await r.save(profile);
    await r.connect('m');
    r.pause();
    links.last.stateCtl.add(LinkState.closed);
    await Future<void>.delayed(Duration.zero);
    expect(links, hasLength(1));
    r.resume();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(
      links,
      hasLength(2),
      reason: 'resume reconnects at once, no waiting for the backoff',
    );
    await r.dispose();
  });

  test('the_first_connect_pins_the_jump_hosts_key_and_keeps_it', () async {
    final r = repo(
      () => ScriptedLink(null, key: 'ssh-ed25519:aa')..jump = 'ssh-ed25519:jj',
    );
    await r.save(profile.copyWith(jumpHost: 'me@bastion'));
    await r.connect('m');
    expect(r.machines.single.jumpHostKey, 'ssh-ed25519:jj');
    expect(r.machines.single.hostKey, 'ssh-ed25519:aa');
  });

  test('a_jump_host_key_survives_the_profile_json', () {
    final p = profile.copyWith(jumpHost: 'bastion', jumpHostKey: 'ssh-rsa:01');
    expect(MachineProfile.fromJson(p.toJson()).jumpHostKey, 'ssh-rsa:01');
  });

  test(
    'in_the_background_links_close_after_a_grace_and_come_back_on_return',
    () {
      fakeAsync((async) {
        final links = <ClosingLink>[];
        final r = MachinesRepository(
          store: MachineStore(MemorySecretStore()),
          linkFactory: () => ClosingLink()..also(links),
          backgroundGrace: const Duration(seconds: 30),
        );
        r.save(profile);
        async.flushMicrotasks();
        r.connect('m');
        async.flushMicrotasks();
        r.didChangeAppLifecycleState(AppLifecycleState.paused);
        async.elapse(const Duration(seconds: 29));
        expect(links.single.closed, isFalse, reason: 'a glance away keeps it');
        async.elapse(const Duration(seconds: 2));
        expect(links.single.closed, isTrue);
        expect(r.linkStates['m'], LinkState.closed);
        r.didChangeAppLifecycleState(AppLifecycleState.resumed);
        async.flushMicrotasks();
        expect(links, hasLength(2));
        expect(r.linkStates['m'], LinkState.ready);
      });
    },
  );

  test('a_short_trip_away_keeps_the_link', () {
    fakeAsync((async) {
      final links = <ClosingLink>[];
      final r = MachinesRepository(
        store: MachineStore(MemorySecretStore()),
        linkFactory: () => ClosingLink()..also(links),
        backgroundGrace: const Duration(seconds: 30),
      );
      r.save(profile);
      async.flushMicrotasks();
      r.connect('m');
      async.flushMicrotasks();
      r.didChangeAppLifecycleState(AppLifecycleState.paused);
      async.elapse(const Duration(seconds: 10));
      r.didChangeAppLifecycleState(AppLifecycleState.resumed);
      async.elapse(const Duration(minutes: 1));
      expect(links.single.closed, isFalse);
    });
  });

  test('a_second_trip_away_gets_the_full_grace_again', () {
    fakeAsync((async) {
      final links = <ClosingLink>[];
      final r = MachinesRepository(
        store: MachineStore(MemorySecretStore()),
        linkFactory: () => ClosingLink()..also(links),
        backgroundGrace: const Duration(seconds: 30),
      );
      r.save(profile);
      async.flushMicrotasks();
      r.connect('m');
      async.flushMicrotasks();
      r.didChangeAppLifecycleState(AppLifecycleState.paused);
      async.elapse(const Duration(seconds: 20));
      r.didChangeAppLifecycleState(AppLifecycleState.resumed);
      async.elapse(const Duration(seconds: 5));
      r.didChangeAppLifecycleState(AppLifecycleState.paused);
      async.elapse(const Duration(seconds: 29));
      expect(links.single.closed, isFalse, reason: 'the grace starts again');
      async.elapse(const Duration(seconds: 2));
      expect(links.single.closed, isTrue);
    });
  });

  test(
    'a_preview_keeps_the_link_in_the_background_until_30s_after_it_closes',
    () {
      fakeAsync((async) {
        final links = <ClosingLink>[];
        var previewOpen = true;
        final r = MachinesRepository(
          store: MachineStore(MemorySecretStore()),
          linkFactory: () => ClosingLink()..also(links),
          backgroundGrace: const Duration(seconds: 30),
        )..keepAlive = () => previewOpen;
        r.save(profile);
        async.flushMicrotasks();
        r.connect('m');
        async.flushMicrotasks();
        r.didChangeAppLifecycleState(AppLifecycleState.paused);
        async.elapse(const Duration(minutes: 20));
        expect(links.single.closed, isFalse, reason: 'the preview holds it');
        previewOpen = false;
        r.keepAliveEnded();
        async.elapse(const Duration(seconds: 29));
        expect(links.single.closed, isFalse, reason: 'the usual grace');
        async.elapse(const Duration(seconds: 2));
        expect(links.single.closed, isTrue);
      });
    },
  );

  test('keep_alive_ended_in_front_closes_nothing', () {
    fakeAsync((async) {
      final links = <ClosingLink>[];
      final r = MachinesRepository(
        store: MachineStore(MemorySecretStore()),
        linkFactory: () => ClosingLink()..also(links),
        backgroundGrace: const Duration(seconds: 30),
      )..keepAlive = () => false;
      r.save(profile);
      async.flushMicrotasks();
      r.connect('m');
      async.flushMicrotasks();
      r.keepAliveEnded();
      async.elapse(const Duration(minutes: 5));
      expect(links.single.closed, isFalse);
    });
  });

  test('preview_for_is_the_ready_link_that_can_preview', () async {
    final r = repo(PreviewLink.new);
    await r.save(profile);
    expect(r.previewFor('m'), isNull, reason: 'not connected yet');
    await r.connect('m');
    expect(r.previewFor('m'), isA<PreviewLink>());
    final plain = repo(() => ScriptedLink(null));
    await plain.save(profile);
    await plain.connect('m');
    expect(plain.previewFor('m'), isNull, reason: 'this link cannot preview');
  });
}

/// A link whose connect fails with the given [LinkError] as is.
class KeyChangedLink extends FakeLink {
  KeyChangedLink(this.error);
  final LinkError error;

  @override
  Future<void> connect(MachineProfile profile) async => throw error;
}

class ClosingLink extends FakeLink {
  bool closed = false;

  @override
  Future<void> connect(MachineProfile profile) async {}

  @override
  Future<void> close() async => closed = true;

  void also(List<ClosingLink> into) => into.add(this);
}

extension on DroppingLink {
  void also(List<DroppingLink> into) => into.add(this);
}

class PreviewLink extends ClosingLink implements PreviewTransport {
  @override
  Future<PreviewLease> openPreview(int port, PreviewAddress address) =>
      throw UnimplementedError();
}

/// The secret store in memory, whose writes can be made to fail.
class FlakySecretStore extends MemorySecretStore {
  bool failWrites = false;

  @override
  Future<void> write(String key, String value) async {
    if (failWrites) throw StateError('keystore write failed');
    await super.write(key, value);
  }
}

/// Polls [done] between event-loop turns (zero-length timers included), never by time.
Future<void> until(bool Function() done) async {
  for (var i = 0; i < 2000 && !done(); i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
