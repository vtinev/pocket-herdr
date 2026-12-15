# 04a. The phone reads a machine's ports: wire model, client, recent ports

**Scope:** `app/lib/data/wire/preview.dart`, `app/lib/data/services/pocketd_client.dart`,
`app/lib/data/repositories/preview_repository.dart` (new), `app/test/pocketd_client_test.dart`,
`app/test/preview_repository_test.dart` (new).
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §A, fourth checkbox ("Screen"),
data half: `preview.ports` on the phone, a typed port checked, and "the last ports used on
that machine". Names from `00-contracts.md`: `class PreviewPort { port, address, program?,
cwd? }` in `app/lib/data/wire/preview.dart`; `Future<List<PreviewPort>>
PocketdClient.previewPorts()`; a pocketd without the method (METHOD_NOT_FOUND, -32601) gives
`[]`. This plan adds `parsePreviewPort`, `PreviewAddress.fromWire`, and `PreviewBackend` /
`PreviewRepository` (not in the contracts file).

**Prerequisites:** plan 02a is done (`wire/preview.dart` and `PreviewException` exist); plan
01 is NOT needed (the client is tested against a fake link). Proof (must print `ok`):

```sh
grep -q 'enum PreviewAddress' app/lib/data/wire/preview.dart && grep -q 'class PreviewException' app/lib/data/services/link.dart && echo ok
```

## Behaviour (rules)

1. `PreviewAddress.fromWire`: `'127.0.0.1'` → `v4`, `'::1'` → `v6`, anything else → null.
2. `PreviewPort.tryFromJson` returns null (the entry is skipped) when `port` is not an int in
   1–65535 or the address is not one of the two. `program` and `cwd` may be null.
3. `previewPorts()` calls `preview.ports` with `{}`; an `RpcException` with code -32601 gives
   `[]`; any other error is rethrown unchanged.
4. `parsePreviewPort(text)`: trimmed text of 1–5 ASCII digits whose value is 1–65535; null
   otherwise (signs, hex, decimals, inner spaces, other scripts' digits all null).
5. `PreviewRepository.ports(machineId)`: the machine's `PocketdClient.previewPorts()`; with no
   client, `PreviewException('The machine is not connected.')`.
6. `recent(machineId)` / `remember(machineId, port)`: stored in `PrefStore` under
   `preview.recent.<machineId>` as comma-separated ports, newest first, no repeats, at most 5.
   Reading skips anything `parsePreviewPort` rejects.

Every expected value below was computed by running this code on 2026-12-14.

## Steps

- [ ] 1. **Add the failing tests.** In `app/test/pocketd_client_test.dart` add the import
  `import 'package:pocket_herdr/data/wire/preview.dart';` after
  `import 'package:pocket_herdr/data/wire/chat_event.dart';`, and inside `main()`, after the
  last test (the file ends with `    },` / `  );` / `}`: insert before that final `}`), add:

```dart

  test('preview_ports_are_read_and_unusable_entries_skipped', () async {
    link.handlers['preview.ports'] = (_) => {
      'ports': [
        {'port': 5173, 'address': '::1', 'program': 'node', 'cwd': '/w/app'},
        {'port': 8080, 'address': '127.0.0.1', 'program': null, 'cwd': null},
        {'port': 22, 'address': '10.0.0.5', 'program': 'sshd', 'cwd': '/'},
        {'port': 0, 'address': '127.0.0.1', 'program': 'x', 'cwd': '/'},
      ],
    };
    final ports = await client.previewPorts();
    expect([for (final p in ports) p.port], [5173, 8080]);
    expect(ports[0].address, PreviewAddress.v6);
    expect(ports[0].program, 'node');
    expect(ports[0].cwd, '/w/app');
    expect(ports[1].address, PreviewAddress.v4);
    expect(ports[1].program, isNull);
  });

  test('an_older_pocketd_without_preview_ports_gives_none', () async {
    link.handlers['preview.ports'] = (_) =>
        throw const RpcException(-32601, 'unknown method preview.ports');
    expect(await client.previewPorts(), isEmpty);
    link.handlers['preview.ports'] = (_) =>
        throw const RpcException(-32050, 'something else');
    await expectLater(
      client.previewPorts(),
      throwsA(isA<RpcException>().having((e) => e.code, 'code', -32050)),
    );
  });

  test('a_typed_port_is_decimal_and_in_range', () {
    const cases = {
      '5173': 5173,
      ' 3000 ': 3000,
      '1': 1,
      '65535': 65535,
      '00080': 80,
      '0': null,
      '65536': null,
      '-1': null,
      '+80': null,
      '0x50': null,
      '80.5': null,
      '8 0': null,
      '': null,
      '١٢٣': null,
    };
    for (final e in cases.entries) {
      expect(parsePreviewPort(e.key), e.value, reason: '"${e.key}"');
    }
  });
```

  Create `app/test/preview_repository_test.dart` with exactly:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/repositories/preview_repository.dart';
import 'package:pocket_herdr/data/services/link.dart';

import 'support/home_fakes.dart';

void main() {
  late FakeFeed feed;
  late MemoryPrefs prefs;
  late PreviewRepository r;

  setUp(() {
    feed = FakeFeed();
    prefs = MemoryPrefs();
    r = PreviewRepository(feed: feed, prefs: prefs);
  });

  test('ports_come_from_the_machines_pocketd', () async {
    feed.add('m1').handlers['preview.ports'] = (_) => {
      'ports': [
        {'port': 5173, 'address': '127.0.0.1', 'program': 'node', 'cwd': '/w'},
      ],
    };
    final ports = await r.ports('m1');
    expect(ports.single.port, 5173);
  });

  test('a_machine_without_a_link_says_so', () async {
    await expectLater(r.ports('nope'), throwsA(isA<PreviewException>()));
  });

  test('recent_ports_are_per_machine_newest_first_without_repeats', () async {
    for (final p in [3000, 5173, 8080, 3000, 4000, 4001, 4002]) {
      await r.remember('m1', p);
    }
    await r.remember('m2', 9000);
    expect(await r.recent('m1'), [4002, 4001, 4000, 3000, 8080]);
    expect(await r.recent('m2'), [9000]);
    expect(await r.recent('m3'), isEmpty);
  });

  test('a_damaged_saved_list_keeps_what_is_valid', () async {
    prefs.values['preview.recent.m1'] = '5173,x,,70000,3000';
    expect(await r.recent('m1'), [5173, 3000]);
  });
}
```

  Check: both fail to compile (`previewPorts`, `parsePreviewPort`, `preview_repository.dart`
  do not exist):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/pocketd_client_test.dart test/preview_repository_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **The wire model.** In `app/lib/data/wire/preview.dart`, inside `enum PreviewAddress`,
  after the field `  final String host;` add:

```dart

  /// The address as pocketd writes it; null for anything else.
  static PreviewAddress? fromWire(Object? text) => switch (text) {
    '127.0.0.1' => v4,
    '::1' => v6,
    _ => null,
  };
```

  and at the end of the file (after the enum's closing `}`) add:

```dart

/// One listening port on the machine, from `preview.ports`.
class PreviewPort {
  const PreviewPort({
    required this.port,
    required this.address,
    this.program,
    this.cwd,
  });

  /// Null for an entry the phone cannot use: a port outside 1–65535 or an address
  /// other than the two loopback ones.
  static PreviewPort? tryFromJson(Map<String, Object?> j) {
    final port = j['port'];
    final address = PreviewAddress.fromWire(j['address']);
    if (port is! int || port < 1 || port > 65535 || address == null) {
      return null;
    }
    return PreviewPort(
      port: port,
      address: address,
      program: j['program'] as String?,
      cwd: j['cwd'] as String?,
    );
  }

  final int port;
  final PreviewAddress address;

  /// The program listening (`node`), when pocketd could read it.
  final String? program;

  /// Its working folder, when pocketd could read it.
  final String? cwd;
}

/// A port typed by the person: decimal digits only, 1–65535; null otherwise.
int? parsePreviewPort(String text) {
  final t = text.trim();
  if (!RegExp(r'^[0-9]{1,5}$').hasMatch(t)) return null;
  final port = int.parse(t);
  return port >= 1 && port <= 65535 ? port : null;
}
```

- [ ] 3. **The client.** In `app/lib/data/services/pocketd_client.dart` add
  `import '../wire/preview.dart';` after `import '../wire/fs.dart';`, and insert just before
  the doc comment `  /// The mods in the machine's mods folder.` (inside `class PocketdClient`):

```dart
  /// The loopback ports the machine's own programs listen on, sorted by port. Empty from
  /// a pocketd older than `preview.ports`: then the person types a port.
  Future<List<PreviewPort>> previewPorts() async {
    final Map<String, Object?> r;
    try {
      r = await _call('preview.ports', {});
    } on RpcException catch (e) {
      if (e.code == -32601) return const [];
      rethrow;
    }
    return [
      for (final p in r['ports'] as List? ?? const [])
        ?PreviewPort.tryFromJson((p as Map).cast<String, Object?>()),
    ];
  }

```

  Check: `(cd app && flutter test test/pocketd_client_test.dart)` passes (12 tests), with the
  PATH export first.

- [ ] 4. **The repository.** Create `app/lib/data/repositories/preview_repository.dart` with
  exactly:

```dart
import '../services/cache_store.dart';
import '../services/link.dart';
import '../wire/preview.dart';
import 'agents_repository.dart';

/// What the preview sheet needs from a machine.
abstract interface class PreviewBackend {
  /// The machine's listening loopback ports. Throws [PreviewException] when it is not
  /// connected.
  Future<List<PreviewPort>> ports(String machineId);

  /// The last ports opened on that machine, newest first, at most [PreviewRepository.keep].
  Future<List<int>> recent(String machineId);

  /// Puts [port] first in that machine's recent ports.
  Future<void> remember(String machineId, int port);
}

class PreviewRepository implements PreviewBackend {
  PreviewRepository({required this.feed, required this.prefs});

  final MachineFeed feed;
  final PrefStore prefs;

  /// How many recent ports are kept per machine.
  static const keep = 5;

  static String _key(String machineId) => 'preview.recent.$machineId';

  @override
  Future<List<PreviewPort>> ports(String machineId) async {
    final client = feed.clientFor(machineId);
    if (client == null) {
      throw const PreviewException('The machine is not connected.');
    }
    return client.previewPorts();
  }

  @override
  Future<List<int>> recent(String machineId) async {
    final text = await prefs.read(_key(machineId)) ?? '';
    return [for (final p in text.split(',')) ?parsePreviewPort(p)];
  }

  @override
  Future<void> remember(String machineId, int port) async {
    final ports = [port, ...(await recent(machineId)).where((p) => p != port)];
    await prefs.write(_key(machineId), ports.take(keep).join(','));
  }
}
```

  (`?parsePreviewPort(p)` is the null-aware list element: it adds the value only when it is
  not null. The analyzer's `use_null_aware_elements` asks for exactly this form.)

  Check: all 16 tests pass.

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/pocketd_client_test.dart test/preview_repository_test.dart)
```

- [ ] 5. **Format and analyze.** Run
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/data/wire/preview.dart lib/data/services/pocketd_client.dart lib/data/repositories/preview_repository.dart test/pocketd_client_test.dart test/preview_repository_test.dart)`
  then `(cd app && flutter analyze)`: `No issues found!`. Fix issues in the code; never add
  `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/pocketd_client_test.dart test/preview_repository_test.dart test/preview_tunnel_test.dart)
(cd app && dart format --output=none --set-exit-if-changed lib/data/wire/preview.dart lib/data/services/pocketd_client.dart lib/data/repositories/preview_repository.dart test/pocketd_client_test.dart test/preview_repository_test.dart)
(cd app && flutter analyze)
grep -q 'class PreviewPort' app/lib/data/wire/preview.dart
grep -q 'int? parsePreviewPort(String text)' app/lib/data/wire/preview.dart
grep -q 'Future<List<PreviewPort>> previewPorts()' app/lib/data/services/pocketd_client.dart
grep -q "e.code == -32601" app/lib/data/services/pocketd_client.dart
grep -q 'abstract interface class PreviewBackend' app/lib/data/repositories/preview_repository.dart
! grep -rn 'ignore:' app/lib/data/repositories/preview_repository.dart app/lib/data/wire/preview.dart
echo "plan 04a ok"
```
