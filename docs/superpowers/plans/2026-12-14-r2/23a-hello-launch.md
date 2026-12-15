# 23a. hello's `launch` reaches the app

**Scope:** `app/lib/data/services/link.dart`, `app/lib/data/services/ssh_link.dart`,
`app/lib/data/wire/launch.dart`, `app/lib/data/services/pocketd_client.dart`,
`app/lib/data/repositories/launch_repository.dart`, `app/test/support/fakes.dart`,
`app/test/new_agent_test.dart`, `app/test/ssh_link_failed_test.dart`,
`app/test/launch_via_test.dart` (new).
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-backends.md` §C, third checkbox, app part, first half.
pocketd's hello now says where `agent.start` goes: `"launch": "hc" | "tmux" | null`
(`00-contracts.md`, "Hello result"). Until now the hello answer stayed inside the SSH worker
isolate. This plan sends it to the main side (`Link.hello`), reads `launch` as
`LaunchVia { hc, tmux, none }`, and gives the new-agent flow `LaunchBackend.via(machineId)`.
Plan 23b uses it in the New agent screen.

**Prerequisites:** plans 08d and 22 are done (08d added `Link.found` and the test worker
`_scriptWorker`). Proof (must print `ok`):

```sh
grep -q 'BackendsFound? get found;' app/lib/data/services/link.dart && grep -q 'Future<void> _scriptWorker' app/test/ssh_link_failed_test.dart && grep -q 'abstract interface class LaunchBackend' app/lib/data/repositories/launch_repository.dart && echo ok
```

## Behaviour (rules)

1. `Link.hello` is pocketd's hello answer from the last successful connect, `null` before.
   `SshLink`'s worker sends `['hello', session.hello]` right before `['hostkey', ...]` and
   `['ready']`, so it is set when `connect` completes; `connect` clears it first.
2. `LaunchVia.fromHello(hello)`:

| hello | result |
|---|---|
| `null` (no hello yet) | `hc` |
| no `launch` key (a pocketd from before tmux, or a test fake) | `hc` |
| `"launch": "hc"` | `hc` |
| `"launch": "tmux"` | `tmux` |
| `"launch": null`, or any other value | `none` |

3. `PocketdClient.launchVia` reads it from its link; `LaunchRepository.via(id)` is the client's,
   or `hc` when the machine has no client (then `kinds` already fails with "not reachable").
4. `FakeLink.hello` and `FakeLaunch.launchVia` are settable fields for tests.

The tests below were run against exactly this code on 2026-12-15 and pass, with the whole suite.

## Steps

- [ ] 1. **Fakes.**
  - In `app/test/support/fakes.dart`, class `FakeLink`, replace

```dart
  @override
  BackendsFound? found;
```

    with

```dart
  @override
  BackendsFound? found;

  @override
  Map<String, Object?>? hello;
```

  - In `app/test/new_agent_test.dart` replace

```dart
class FakeLaunch implements LaunchBackend {
  final starts = <StartRequest>[];
```

    with

```dart
class FakeLaunch implements LaunchBackend {
  final starts = <StartRequest>[];
  LaunchVia launchVia = LaunchVia.hc;

  @override
  LaunchVia via(String machineId) => launchVia;
```

  No check yet (nothing to override until steps 3-4).

- [ ] 2. **Add the failing tests.**
  - Create `app/test/launch_via_test.dart` with exactly:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/repositories/launch_repository.dart';
import 'package:pocket_herdr/data/wire/launch.dart';

import 'support/home_fakes.dart';

void main() {
  test('hello_says_where_new_agents_start', () {
    expect(LaunchVia.fromHello(null), LaunchVia.hc);
    expect(LaunchVia.fromHello({'pocketd_version': '0.1.0'}), LaunchVia.hc);
    expect(LaunchVia.fromHello({'launch': 'hc'}), LaunchVia.hc);
    expect(LaunchVia.fromHello({'launch': 'tmux'}), LaunchVia.tmux);
    expect(LaunchVia.fromHello({'launch': null}), LaunchVia.none);
    expect(LaunchVia.fromHello({'launch': 'zellij'}), LaunchVia.none);
  });

  test('the_launch_repository_reads_it_from_the_machines_link', () {
    final feed = FakeFeed();
    final link = feed.add('m1');
    final launch = LaunchRepository(feed: feed);
    expect(launch.via('m1'), LaunchVia.hc, reason: 'no hello yet');
    link.hello = {'launch': 'tmux'};
    expect(launch.via('m1'), LaunchVia.tmux);
    link.hello = {'launch': null};
    expect(launch.via('m1'), LaunchVia.none);
    expect(launch.via('nowhere'), LaunchVia.hc);
  });
}
```

  - In `app/test/ssh_link_failed_test.dart` the file ends with the test
    `what_the_machine_has_reaches_the_app_also_when_the_link_then_fails`, i.e. with
    `    timeout: const Timeout(Duration(seconds: 10)),\n  );\n}`. Insert this between that `  );`
    and the final `}`:

```dart

  test(
    'the_hello_answer_reaches_the_app',
    () async {
      final link = SshLink(
        version: '0.1.1',
        sumsText: '',
        loadAsset: (_) async => Uint8List(0),
        worker: _scriptWorker,
        workerExtra: [
          [
            'hello',
            {'pocketd_version': '0.1.1', 'backend': 'tmux', 'launch': 'tmux'},
          ],
          ['ready'],
        ],
      );
      expect(link.hello, isNull);
      await link.connect(
        const MachineProfile(
          id: 'm1',
          name: 'm',
          host: 'h',
          user: 'u',
          auth: PasswordAuth('p'),
        ),
      );
      expect(link.hello?['launch'], 'tmux');
      await link.close();
    },
    timeout: const Timeout(Duration(seconds: 10)),
  );
```

  Check: they fail to compile (`LaunchVia` is not defined):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/launch_via_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 3. **`Link.hello` and the SSH link.**
  - In `app/lib/data/services/link.dart` replace `  BackendsFound? get found;` with

```dart
  BackendsFound? get found;

  /// pocketd's answer to `hello` on the last successful connect; `null` before one.
  Map<String, Object?>? get hello;
```

  - In `app/lib/data/services/ssh_link.dart`:
    - replace `  BackendsFound? _found;` with

```dart
  BackendsFound? _found;
  Map<String, Object?>? _hello;
```

    - replace `  BackendsFound? get found => _found;` with

```dart
  BackendsFound? get found => _found;

  @override
  Map<String, Object?>? get hello => _hello;
```

    - replace `    _found = null;` with

```dart
    _found = null;
    _hello = null;
```

    - replace `          _found = msg[1] as BackendsFound?;` with

```dart
          _found = msg[1] as BackendsFound?;
        case 'hello':
          _hello = (msg[1]! as Map).cast<String, Object?>();
```

    - replace `    toMain.send(['hostkey', seenKey, seenJumpKey]);` with

```dart
    toMain.send(['hello', session.hello]);
    toMain.send(['hostkey', seenKey, seenJumpKey]);
```

  Check: `grep -c "_hello" app/lib/data/services/ssh_link.dart` prints `4`.

- [ ] 4. **`LaunchVia`.**
  - In `app/lib/data/wire/launch.dart` insert at the very top of the file (it has no imports),
    before `/// An agent installed on a machine that the phone can start.`:

```dart
/// Where pocketd starts a new agent, from hello's `launch`.
enum LaunchVia {
  /// herdr-core, with its templates.
  hc,

  /// A new tmux window; tmux has no templates.
  tmux,

  /// Nowhere: this machine cannot start agents from the phone.
  none;

  /// A hello without `launch` (or no hello yet) is a pocketd from before tmux: herdr-core.
  static LaunchVia fromHello(Map<String, Object?>? hello) {
    if (hello == null || !hello.containsKey('launch')) return hc;
    return switch (hello['launch']) {
      'hc' => hc,
      'tmux' => tmux,
      _ => none,
    };
  }
}
```

    (keep one empty line between this enum's closing `}` and the next comment.)
  - In `app/lib/data/services/pocketd_client.dart` replace

```dart
  /// The agents installed there and hc's templates.
  Future<Kinds> kinds() async =>
```

    with

```dart
  /// Where this machine starts new agents, as its pocketd said at hello.
  LaunchVia get launchVia => LaunchVia.fromHello(_link.hello);

  /// The agents installed there and hc's templates.
  Future<Kinds> kinds() async =>
```

  - In `app/lib/data/repositories/launch_repository.dart` replace

```dart
abstract interface class LaunchBackend {
  Future<Kinds> kinds(String machineId);
```

    with

```dart
abstract interface class LaunchBackend {
  Future<Kinds> kinds(String machineId);

  /// Where [machineId] starts new agents.
  LaunchVia via(String machineId);
```

    and replace

```dart
  @override
  Future<Kinds> kinds(String machineId) => _client(machineId).kinds();
```

    with

```dart
  @override
  Future<Kinds> kinds(String machineId) => _client(machineId).kinds();

  @override
  LaunchVia via(String machineId) =>
      feed.clientFor(machineId)?.launchVia ?? LaunchVia.hc;
```

  Check:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/launch_via_test.dart test/ssh_link_failed_test.dart test/new_agent_test.dart)
```

- [ ] 5. **Format and analyze.** Run (only these files)
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/data/wire/launch.dart lib/data/services/link.dart lib/data/services/ssh_link.dart lib/data/services/pocketd_client.dart lib/data/repositories/launch_repository.dart test/support/fakes.dart test/launch_via_test.dart)`
  then `(cd app && flutter analyze)`: `No issues found!`. Do not format
  `ssh_link_failed_test.dart` or `new_agent_test.dart`. Never add `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/launch_via_test.dart test/ssh_link_failed_test.dart test/new_agent_test.dart)
(cd app && flutter test)
(cd app && dart format --output=none --set-exit-if-changed lib/data/wire/launch.dart lib/data/services/link.dart lib/data/services/ssh_link.dart lib/data/services/pocketd_client.dart lib/data/repositories/launch_repository.dart test/support/fakes.dart test/launch_via_test.dart)
(cd app && flutter analyze)
grep -q 'Map<String, Object?>? get hello;' app/lib/data/services/link.dart
grep -q "toMain.send(\['hello', session.hello\]);" app/lib/data/services/ssh_link.dart
grep -q 'static LaunchVia fromHello' app/lib/data/wire/launch.dart
grep -q 'LaunchVia get launchVia' app/lib/data/services/pocketd_client.dart
grep -q 'LaunchVia via(String machineId);' app/lib/data/repositories/launch_repository.dart
! grep -rn 'ignore:' app/lib/data/wire/launch.dart app/lib/data/services/ssh_link.dart
echo "plan 23a ok"
```
