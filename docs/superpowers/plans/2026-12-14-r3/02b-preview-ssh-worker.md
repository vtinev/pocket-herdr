# 02b. Preview tunnel: run it in the SSH worker

**Scope:** `app/lib/data/services/ssh_link.dart`, `app/test/ssh_link_close_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §A, second checkbox ("Tunnel"),
second half: `SshLink` becomes a `PreviewTransport`; the tunnel (`PreviewTunnel` from 02a) runs
inside the existing SSH worker isolate, on the final machine's `SSHClient`.

**Prerequisites:** plan 02a is done. Proof (must print `ok`):

```sh
grep -q 'abstract interface class PreviewTransport' app/lib/data/services/link.dart && grep -q 'class PreviewTunnel' app/lib/data/services/preview_tunnel.dart && grep -q 'enum PreviewAddress' app/lib/data/wire/preview.dart && echo ok
```

## How the worker talks to the main side today

`SshLink.connect` spawns `_worker` in its own isolate. Messages are `List<Object?>` whose
first item is a tag. Main → worker: `['call', id, method, params]`, `['asset', ...]`,
`['close']`. Worker → main: `['port', SendPort]`, `['ready']`, `['failed', kind, detail]`,
`['result', id, map]`, `['error', ...]`, `['notify', ...]`, `['closed']`. Ids come from
`_nextCall`. This plan adds five tags, all carrying the same id:

| Direction | Message | Meaning |
|---|---|---|
| main → worker | `['preview.open', id, port, 'v4' or 'v6']` | open a tunnel |
| main → worker | `['preview.close', id]` | close it |
| worker → main | `['preview.opened', id, localPort]` | the phone listens on `localPort` |
| worker → main | `['preview.failed', id, message]` | it could not open; `message` is for the person |
| worker → main | `['preview.activity', id]` | a browser connection was accepted |
| worker → main | `['preview.closed', id]` | the tunnel has ended (any reason) |

## Behaviour (rules)

1. `openPreview` refuses a port outside 1–65535 with `PreviewException` without sending
   anything to the worker; with no worker it fails with `LinkError(LinkFailure.closed, ...)`.
2. The worker opens `PreviewTunnel.open(... dial: (host, port) => target.forwardLocal(host, port))`
   where `target` is the `client` variable of `_worker`: the FINAL machine's client. Why: with
   a jump host, `client` already runs over the jump; a forward on the jump client would reach
   the jump host's ports instead of the machine's.
3. The lease's `activity` gets one event per `preview.activity` and is done on
   `preview.closed`, on `lease.close()`, on the link's `closed` message and on `link.close()`.
   `lease.close()` sends `preview.close` once; calling it again does nothing.
4. The worker closes every tunnel on `close` and when the SSH client ends (`client.done`).
   It never reopens a tunnel.
5. A `preview.opened` that nobody waits for any more (the open was failed by a link close)
   is answered with `preview.close`.

Tests use a stand-in worker (as the existing `closing_lets_the_worker_shut_its_connection_down`
does), so they test the messages, not SSH. Rule 2 cannot be unit-tested without a real SSH
server; the final check greps for it and docs/phone-test.md covers it on a real phone. All 8
tests (the existing one and 7 new) were run against exactly this code on 2026-12-14 and pass.

## Steps

- [x] 1. **Add the failing tests.** In `app/test/ssh_link_close_test.dart`:
  - change the imports at the top to:

```dart
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/models/machine_profile.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/services/ssh_link.dart';
import 'package:pocket_herdr/data/wire/preview.dart';
```

  - insert this block just before the line `void main() {`:

```dart

/// Stands in for the SSH worker's preview side. Port 5173 opens on the phone's 15173 and
/// reports one connection; port 4000 fails as an unanswered port does; port 5999 opens and
/// then the link drops. Every `preview.close` is reported to the test.
Future<void> _previewWorker(List<Object?> init) async {
  final toMain = init[0]! as SendPort;
  final report = init[4]! as SendPort;
  final inbox = ReceivePort();
  toMain.send(['port', inbox.sendPort]);
  toMain.send(['ready']);
  inbox.listen((Object? m) {
    final msg = m! as List<Object?>;
    switch (msg[0]) {
      case 'preview.open':
        final id = msg[1]! as int;
        final port = msg[2]! as int;
        report.send('open $port ${msg[3]}');
        if (port == 4000) {
          toMain.send([
            'preview.failed',
            id,
            'Nothing answers on port 4000: Connection refused',
          ]);
          return;
        }
        toMain.send(['preview.opened', id, port + 10000]);
        toMain.send(['preview.activity', id]);
        if (port == 5999) toMain.send(['closed']);
      case 'preview.close':
        report.send('close');
        toMain.send(['preview.closed', msg[1]]);
      case 'close':
        inbox.close();
        Isolate.exit();
    }
  });
}

Future<(SshLink, ReceivePort)> _previewLink() async {
  final report = ReceivePort();
  final link = SshLink(
    version: '0.1.1',
    sumsText: '',
    loadAsset: (_) async => Uint8List(0),
    worker: _previewWorker,
    workerExtra: report.sendPort,
  );
  await link.connect(
    const MachineProfile(
      id: 'm1',
      name: 'm',
      host: 'h',
      user: 'u',
      auth: PasswordAuth('p'),
    ),
  );
  return (link, report);
}
```

  - inside `main()`, after the existing test (after its line
    `}, timeout: const Timeout(Duration(seconds: 10)));`) and before the final `}`, add:

```dart

  group('preview', () {
    test('opens_in_the_worker_and_reports_connections', () async {
      final (link, report) = await _previewLink();
      final reports = StreamIterator(report);
      addTearDown(link.close);
      final lease = await link.openPreview(5173, PreviewAddress.v6);
      expect(await reports.moveNext(), isTrue);
      expect(reports.current, 'open 5173 v6');
      expect(lease.localPort, 15173);
      await lease.activity.first;
    });

    test('close_reaches_the_worker_and_ends_the_activity', () async {
      final (link, report) = await _previewLink();
      final reports = StreamIterator(report);
      addTearDown(link.close);
      final lease = await link.openPreview(5173, PreviewAddress.v4);
      final ended = lease.activity.toList();
      await lease.close();
      await ended;
      await reports.moveNext(); // open 5173 v4
      expect(await reports.moveNext(), isTrue);
      expect(reports.current, 'close');
      await lease.close(); // twice is fine
    });

    test('a_failed_open_says_what_happened', () async {
      final (link, _) = await _previewLink();
      addTearDown(link.close);
      await expectLater(
        link.openPreview(4000, PreviewAddress.v4),
        throwsA(
          isA<PreviewException>().having(
            (e) => e.message,
            'message',
            'Nothing answers on port 4000: Connection refused',
          ),
        ),
      );
    });

    test('a_bad_port_is_refused_without_asking_the_worker', () async {
      final (link, report) = await _previewLink();
      final reports = StreamIterator(report);
      addTearDown(link.close);
      for (final port in [0, 65536]) {
        await expectLater(
          link.openPreview(port, PreviewAddress.v4),
          throwsA(isA<PreviewException>()),
        );
      }
      // A good open after them is the first thing the worker hears about.
      await link.openPreview(5173, PreviewAddress.v4);
      expect(await reports.moveNext(), isTrue);
      expect(reports.current, 'open 5173 v4');
    });

    test('losing_the_link_ends_the_preview', () async {
      final (link, _) = await _previewLink();
      addTearDown(link.close);
      final lease = await link.openPreview(5999, PreviewAddress.v4);
      await lease.activity.toList(); // done: the link went away
    });

    test('closing_the_link_ends_the_preview', () async {
      final (link, _) = await _previewLink();
      final lease = await link.openPreview(5173, PreviewAddress.v4);
      final ended = lease.activity.toList();
      await link.close();
      await ended;
    });

    test('not_connected_is_a_link_error', () async {
      final link = SshLink(
        version: '0.1.1',
        sumsText: '',
        loadAsset: (_) async => Uint8List(0),
      );
      await expectLater(
        link.openPreview(5173, PreviewAddress.v4),
        throwsA(isA<LinkError>()),
      );
    });
  });
```

  Check: it fails to compile (`openPreview` is not defined for `SshLink`):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/ssh_link_close_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [x] 2. **Main side: imports, class line, fields.** In `app/lib/data/services/ssh_link.dart`:
  - after `import '../models/machine_profile.dart';` add `import '../wire/preview.dart';`
  - after `import 'link_session.dart';` add `import 'preview_tunnel.dart';`
  - change `class SshLink implements Link {` to `class SshLink implements Link, PreviewTransport {`
  - after the field line `  int _nextCall = 1;` add:

```dart
  final _previewOpens = <int, Completer<PreviewLease>>{};
  final _previews = <int, StreamController<void>>{};
```

  Check: `grep -q 'implements Link, PreviewTransport' app/lib/data/services/ssh_link.dart`.

- [x] 3. **Main side: the messages from the worker.** In `connect`, inside
  `inbox.listen((Object? m) { ... switch (msg[0]) {`, find the last case:

```dart
        case 'closed':
          _failPending();
          _states.add(LinkState.closed);
```

  and add after it (still inside the switch):

```dart
        case 'preview.opened':
          final id = msg[1]! as int;
          final opening = _previewOpens.remove(id);
          if (opening == null) {
            // Nobody waits for it any more: close it on the machine side too.
            _toWorker?.send(['preview.close', id]);
            return;
          }
          final activity = StreamController<void>.broadcast();
          _previews[id] = activity;
          opening.complete(
            PreviewLease(
              localPort: msg[2]! as int,
              activity: activity.stream,
              closer: () => _closePreview(id),
            ),
          );
        case 'preview.failed':
          _previewOpens
              .remove(msg[1])
              ?.completeError(PreviewException(msg[2]! as String));
        case 'preview.activity':
          _previews[msg[1]]?.add(null);
        case 'preview.closed':
          _previews.remove(msg[1])?.close();
```

- [x] 4. **Main side: open, close, and the link going away.** Find:

```dart
  void _failPending() {
    for (final c in _calls.values) {
```

  Insert BEFORE `void _failPending() {`:

```dart
  @override
  Future<PreviewLease> openPreview(int port, PreviewAddress address) {
    if (port < 1 || port > 65535) {
      return Future.error(
        PreviewException('Port $port is not between 1 and 65535.'),
      );
    }
    final to = _toWorker;
    if (to == null) {
      return Future.error(const LinkError(LinkFailure.closed, 'not connected'));
    }
    final id = _nextCall++;
    final opening = Completer<PreviewLease>();
    _previewOpens[id] = opening;
    to.send(['preview.open', id, port, address.name]);
    return opening.future;
  }

  Future<void> _closePreview(int id) async {
    final activity = _previews.remove(id);
    if (activity == null) return;
    _toWorker?.send(['preview.close', id]);
    await activity.close();
  }

```

  and make the start of `_failPending` read (the new lines go first, the `_calls` loop stays):

```dart
  void _failPending() {
    for (final opening in _previewOpens.values) {
      opening.completeError(
        const LinkError(LinkFailure.closed, 'the connection closed'),
      );
    }
    _previewOpens.clear();
    for (final activity in _previews.values) {
      activity.close();
    }
    _previews.clear();
    for (final c in _calls.values) {
```

  Check: `(cd app && flutter analyze lib/data/services/ssh_link.dart)` reports no errors.

- [x] 5. **Worker side.** In `Future<void> _worker(List<Object?> init) async {`, find:

```dart
  final assets = <String, Completer<Uint8List>>{};
  LinkSession? session;
  SSHClient? client;
```

  and add right after these three lines:

```dart
  final tunnels = <int, PreviewTunnel>{};
  void closeTunnels() {
    for (final t in tunnels.values.toList()) {
      t.close();
    }
    tunnels.clear();
  }

```

  In the worker's `inbox.listen` switch, find:

```dart
      case 'close':
        inbox.close();
```

  and replace those two lines with:

```dart
      case 'preview.open':
        final id = msg[1]! as int;
        final target = client;
        if (target == null || session == null) {
          toMain.send(['preview.failed', id, 'Not connected to the machine.']);
          return;
        }
        PreviewTunnel.open(
          port: msg[2]! as int,
          address: PreviewAddress.values.byName(msg[3]! as String),
          // The final machine's client: through a jump host too, the port is the machine's.
          dial: (host, port) => target.forwardLocal(host, port),
        ).then(
          (t) {
            tunnels[id] = t;
            t.activity.listen(
              (_) => toMain.send(['preview.activity', id]),
              onDone: () {
                tunnels.remove(id);
                toMain.send(['preview.closed', id]);
              },
            );
            toMain.send(['preview.opened', id, t.localPort]);
          },
          onError: (Object e) => toMain.send([
            'preview.failed',
            id,
            e is PreviewException ? e.message : '$e',
          ]),
        );
      case 'preview.close':
        tunnels.remove(msg[1])?.close();
      case 'close':
        closeTunnels();
        inbox.close();
```

  Then find the `client.done.then(` block and add `closeTunnels();` after each
  `stopKeepAlive();` so it reads:

```dart
    client.done.then(
      (_) {
        stopKeepAlive();
        closeTunnels();
        toMain.send(['closed']);
      },
      onError: (Object _) {
        stopKeepAlive();
        closeTunnels();
        toMain.send(['closed']);
      },
    );
```

  Do NOT use `jumpClient` anywhere in the preview code (rule 2).

  Check: the 8 tests pass.

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/ssh_link_close_test.dart)
```

  If a test fails, fix `ssh_link.dart`, never the test; no sleeps.

- [x] 6. **Format and analyze.** Run
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/data/services/ssh_link.dart test/ssh_link_close_test.dart)`
  then `(cd app && flutter analyze)`: it must say `No issues found!`. Fix any issue in the
  code; never add `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/ssh_link_close_test.dart test/preview_tunnel_test.dart test/link_session_test.dart)
(cd app && dart format --output=none --set-exit-if-changed lib/data/services/ssh_link.dart test/ssh_link_close_test.dart)
(cd app && flutter analyze)
grep -q 'class SshLink implements Link, PreviewTransport' app/lib/data/services/ssh_link.dart
grep -q "dial: (host, port) => target.forwardLocal(host, port)" app/lib/data/services/ssh_link.dart
grep -q "case 'preview.close':" app/lib/data/services/ssh_link.dart
test "$(grep -c 'closeTunnels();' app/lib/data/services/ssh_link.dart)" -ge 3
! grep -n 'jumpClient.forwardLocal(host' app/lib/data/services/ssh_link.dart
! grep -rn 'ignore:' app/lib/data/services/ssh_link.dart
echo "plan 02b ok"
```
