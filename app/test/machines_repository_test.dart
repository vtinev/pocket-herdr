import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/models/machine_profile.dart';
import 'package:pocket_herdr/data/repositories/machines_repository.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/services/machine_store.dart';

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
class ScriptedLink extends FakeLink {
  ScriptedLink(this.failure, {this.key});
  final LinkFailure? failure;
  final String? key;
  bool closed = false;

  @override
  String? get observedHostKey => key;

  @override
  Future<void> connect(MachineProfile profile) async {
    if (failure != null) throw LinkError(failure!, 'because');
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
      await next(LinkFailure.hostKeyChanged),
      "This machine's key changed. Check it before trusting the new one.",
    );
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
}
