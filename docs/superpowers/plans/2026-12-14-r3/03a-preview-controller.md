# 03a. One preview for the app, and the link it holds open

**Scope:** `app/lib/ui/chat/preview_controller.dart` (new), `app/test/preview_controller_test.dart` (new),
`app/lib/data/repositories/machines_repository.dart`, `app/test/machines_repository_test.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §A, third checkbox ("One preview,
kept alive while it is used"), first half: the controller, the idle close, and what
`MachinesRepository` needs. Plan 03b adds the keep-alive service line and wires it in `app.dart`.
Names from `00-contracts.md`: `PreviewController` with `open(...)`, `close()`,
`PreviewSession? current`; idle close after 10 minutes, injected clock (here `fake_async`).

**Prerequisites:** plans 02a and 02b are done. Proof (must print `ok`):

```sh
grep -q 'class PreviewLease' app/lib/data/services/link.dart && grep -q 'implements Link, PreviewTransport' app/lib/data/services/ssh_link.dart && echo ok
```

## Behaviour (rules)

1. `PreviewController.open(machineId:, machineName:, port:, address:)` FIRST closes the open
   preview (at most one is open), THEN asks `transportFor(machineId)`; null throws
   `PreviewException('<machineName> is not connected.')`. A failed `openPreview` rethrows its
   error and leaves `current` null.
2. If a newer `open` started while this one waited for its lease, this one closes its lease
   and throws `PreviewException('Another preview was opened.')`: the newer one wins.
3. On success `current` is a `PreviewSession` with `url` = `http://127.0.0.1:<localPort>/`
   and `serviceLine` = `Preview open: <machineName>, port <port>`; listeners are notified once.
4. The preview closes (lease closed once, `current` null, listeners notified once) on
   `close()`, when the lease's `activity` stream is done (the link went away), and after
   `idleAfter` (default 10 minutes) with no `activity` event. Every activity event restarts
   the 10 minutes. `close()` twice is fine.
5. `MachinesRepository.previewFor(id)` returns the machine's link as a `PreviewTransport`
   when its state is `LinkState.ready` and the link implements it; otherwise null.
6. `MachinesRepository` remembers whether the app is in the background (set on `paused` or
   `hidden`, cleared on `resumed`). `keepAliveEnded()`: when in the background and
   `keepAlive` no longer answers true, call `pause()` (which closes the links after
   `backgroundGrace`, 30 s). In front it does nothing.
   Why: a preview holds the links open in the background through `keepAlive`; when it closes
   there, nothing else would ever start the background close.

`app/lib/data/repositories/machines_repository.dart` and `app/test/machines_repository_test.dart`
are NOT `dart format` clean today (long string lines); do NOT run `dart format` on them, so
the diff stays small. Format only the two new files.

All tests below were run against exactly this code on 2026-12-14 and pass.

## Steps

- [x] 1. **Add the failing controller tests.** Create `app/test/preview_controller_test.dart`
  with exactly:

```dart
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/wire/preview.dart';
import 'package:pocket_herdr/ui/chat/preview_controller.dart';

/// One lease the test controls: its activity, and how often it was closed.
class FakeLease {
  FakeLease(int localPort) {
    lease = PreviewLease(
      localPort: localPort,
      activity: activity.stream,
      closer: () async {
        closes++;
        if (!activity.isClosed) await activity.close();
      },
    );
  }

  final activity = StreamController<void>.broadcast();
  late final PreviewLease lease;
  int closes = 0;
}

class FakeTransport implements PreviewTransport {
  final opens = <(int, PreviewAddress)>[];
  final leases = <FakeLease>[];
  PreviewException? failWith;

  /// When set, opens wait for it.
  Completer<void>? gate;

  @override
  Future<PreviewLease> openPreview(int port, PreviewAddress address) async {
    opens.add((port, address));
    if (gate case final g?) await g.future;
    if (failWith case final e?) throw e;
    final l = FakeLease(10000 + port);
    leases.add(l);
    return l.lease;
  }
}

void main() {
  late FakeTransport transport;
  late PreviewController c;
  late int changes;

  setUp(() {
    transport = FakeTransport();
    c = PreviewController(transportFor: (id) => id == 'm' ? transport : null);
    changes = 0;
    c.addListener(() => changes++);
  });

  Future<PreviewSession> open(int port) => c.open(
    machineId: 'm',
    machineName: 'WSL',
    port: port,
    address: PreviewAddress.v4,
  );

  test('open_gives_the_url_and_the_service_line', () async {
    final s = await open(5173);
    expect(transport.opens, [(5173, PreviewAddress.v4)]);
    expect(s.url.toString(), 'http://127.0.0.1:15173/');
    expect(s.serviceLine, 'Preview open: WSL, port 5173');
    expect(c.current, same(s));
    expect(changes, 1);
  });

  test('a_second_preview_closes_the_first', () async {
    await open(5173);
    final second = await open(3000);
    expect(transport.leases.first.closes, 1);
    expect(transport.leases.last.closes, 0);
    expect(c.current, same(second));
  });

  test('close_closes_the_lease_once_and_twice_is_fine', () async {
    await open(5173);
    await c.close();
    await c.close();
    expect(transport.leases.single.closes, 1);
    expect(c.current, isNull);
    expect(changes, 2);
  });

  test('losing_the_link_ends_the_preview', () async {
    await open(5173);
    await transport.leases.single.activity.close(); // what a lost link does
    await pumpEventQueue();
    expect(c.current, isNull);
    expect(changes, 2);
  });

  test('a_failed_open_says_why_and_leaves_nothing_open', () async {
    transport.failWith = const PreviewException('Nothing answers on port 4000');
    await expectLater(
      open(4000),
      throwsA(
        isA<PreviewException>().having(
          (e) => e.message,
          'message',
          'Nothing answers on port 4000',
        ),
      ),
    );
    expect(c.current, isNull);
  });

  test('a_machine_that_is_not_connected_says_so', () async {
    await expectLater(
      c.open(
        machineId: 'other',
        machineName: 'Laptop',
        port: 5173,
        address: PreviewAddress.v4,
      ),
      throwsA(
        isA<PreviewException>().having(
          (e) => e.message,
          'message',
          'Laptop is not connected.',
        ),
      ),
    );
  });

  test('of_two_opens_in_flight_the_newer_wins', () async {
    transport.gate = Completer<void>();
    final first = open(5173);
    final second = open(3000);
    transport.gate!.complete();
    await expectLater(first, throwsA(isA<PreviewException>()));
    final s = await second;
    expect(c.current, same(s));
    expect(
      transport.leases.first.closes,
      1,
      reason: 'the older lease is closed',
    );
  });

  test('ten_minutes_without_a_connection_closes_it', () {
    fakeAsync((async) {
      unawaited(open(5173));
      async.flushMicrotasks();
      final lease = transport.leases.single;
      async.elapse(const Duration(minutes: 9, seconds: 59));
      expect(c.current, isNotNull);
      lease.activity.add(
        null,
      ); // a browser connection: the ten minutes start again
      async.elapse(const Duration(minutes: 9, seconds: 59));
      expect(c.current, isNotNull);
      async.elapse(const Duration(seconds: 2));
      expect(c.current, isNull);
      expect(lease.closes, 1);
    });
  });
}
```

  Check: it fails to compile (`preview_controller.dart` does not exist):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/preview_controller_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [x] 2. **The controller.** Create `app/lib/ui/chat/preview_controller.dart` with exactly:

```dart
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/services/link.dart';
import '../../data/wire/preview.dart';

/// An open web preview: which machine and port, and the lease that holds its tunnel.
class PreviewSession {
  PreviewSession({
    required this.machineId,
    required this.machineName,
    required this.port,
    required this.lease,
  });

  final String machineId;
  final String machineName;
  final int port;
  final PreviewLease lease;

  /// What the browser opens: the phone's end of the tunnel.
  Uri get url => Uri.parse('http://127.0.0.1:${lease.localPort}/');

  /// The keep-alive service's line while it is open.
  String get serviceLine => 'Preview open: $machineName, port $port';
}

/// The app's one web preview. At most one is open: opening another closes the first. It
/// closes on [close], when its link goes, and after [idleAfter] without a browser
/// connection.
class PreviewController extends ChangeNotifier {
  PreviewController({
    required this.transportFor,
    this.idleAfter = const Duration(minutes: 10),
  });

  /// The preview side of a machine's link; null while it is not connected.
  final PreviewTransport? Function(String machineId) transportFor;

  /// With no browser connection for this long the preview closes (provisional).
  final Duration idleAfter;

  PreviewSession? _current;
  StreamSubscription<void>? _activity;
  Timer? _idle;
  int _opens = 0;

  /// The open preview, or null.
  PreviewSession? get current => _current;

  /// Opens a preview of [port] on a machine, closing the one open before. Throws
  /// [PreviewException] or [LinkError]; then nothing is left open.
  Future<PreviewSession> open({
    required String machineId,
    required String machineName,
    required int port,
    required PreviewAddress address,
  }) async {
    final mine = ++_opens;
    await close();
    final transport = transportFor(machineId);
    if (transport == null) {
      throw PreviewException('$machineName is not connected.');
    }
    final lease = await transport.openPreview(port, address);
    if (mine != _opens) {
      // A newer open started while this one waited: the newer one wins.
      await lease.close();
      throw const PreviewException('Another preview was opened.');
    }
    final session = PreviewSession(
      machineId: machineId,
      machineName: machineName,
      port: port,
      lease: lease,
    );
    _current = session;
    _activity = lease.activity.listen(
      (_) => _armIdle(),
      onDone: () => _ended(session),
    );
    _armIdle();
    notifyListeners();
    return session;
  }

  void _armIdle() {
    _idle?.cancel();
    _idle = Timer(idleAfter, () => unawaited(close()));
  }

  /// Closes the open preview, if any. Safe to call twice.
  Future<void> close() async {
    final session = _current;
    if (session == null) return;
    _ended(session);
    await session.lease.close();
  }

  void _ended(PreviewSession session) {
    if (!identical(_current, session)) return;
    _current = null;
    _idle?.cancel();
    _idle = null;
    unawaited(_activity?.cancel());
    _activity = null;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }
}
```

  Check: the 8 tests pass.

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/preview_controller_test.dart)
```

- [x] 3. **Add the failing repository tests.** In `app/test/machines_repository_test.dart`:
  - after the line `import 'package:pocket_herdr/data/services/machine_store.dart';` add
    `import 'package:pocket_herdr/data/wire/preview.dart';`
  - inside `main()`, after the last test `a_short_trip_away_keeps_the_link` (its closing
    `  });`) and before the `}` that closes `main()`, add:

```dart

  test('a_preview_keeps_the_link_in_the_background_until_30s_after_it_closes', () {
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
  });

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
```

  - at the very end of the file (after `extension on DroppingLink { ... }`), add:

```dart

class PreviewLink extends ClosingLink implements PreviewTransport {
  @override
  Future<PreviewLease> openPreview(int port, PreviewAddress address) =>
      throw UnimplementedError();
}
```

  Check: it fails to compile (`keepAliveEnded` and `previewFor` are not defined):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machines_repository_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [x] 4. **The repository.** In `app/lib/data/repositories/machines_repository.dart`:
  - after the field line `  Timer? _idle;` add:

```dart

  /// In the background (paused or hidden) since the last lifecycle change.
  bool _background = false;
```

  - after `  PocketdClient? clientFor(String id) => _clients[id];` add:

```dart

  /// The preview side of a machine's link, while that link is ready.
  PreviewTransport? previewFor(String id) {
    // `Object?`: a Link is not a PreviewTransport by type, so `is` must start wider.
    final Object? link = _links[id];
    return _states[id] == LinkState.ready && link is PreviewTransport
        ? link
        : null;
  }
```

  (Keep `final Object? link`: with `final link` the analyzer cannot promote a `Link?` to
  `PreviewTransport` and reports `return_of_invalid_type`.)
  - replace this block:

```dart
  /// True while notifications watch agents: then links keep reconnecting in the
  /// background (behind the watching service) instead of pausing.
  bool Function()? keepAlive;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      resume();
    } else if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden) &&
        !(keepAlive?.call() ?? false)) {
      pause();
    }
  }
```

  with:

```dart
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
```

  `PreviewTransport` comes from `../services/link.dart`, already imported.

  Check: all tests in the file pass (15: 12 old, 3 new).

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/machines_repository_test.dart)
```

- [x] 5. **Format and analyze.** Run
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/ui/chat/preview_controller.dart test/preview_controller_test.dart)`
  (only these two files) and `(cd app && flutter analyze)`: it must say `No issues found!`.
  Fix issues in the code; never add `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/preview_controller_test.dart test/machines_repository_test.dart test/smoke_test.dart)
(cd app && dart format --output=none --set-exit-if-changed lib/ui/chat/preview_controller.dart test/preview_controller_test.dart)
(cd app && flutter analyze)
grep -q 'class PreviewController extends ChangeNotifier' app/lib/ui/chat/preview_controller.dart
grep -q 'PreviewSession? get current' app/lib/ui/chat/preview_controller.dart
grep -q 'this.idleAfter = const Duration(minutes: 10)' app/lib/ui/chat/preview_controller.dart
grep -q 'void keepAliveEnded()' app/lib/data/repositories/machines_repository.dart
grep -q 'PreviewTransport? previewFor(String id)' app/lib/data/repositories/machines_repository.dart
! grep -rn 'ignore:' app/lib/ui/chat/preview_controller.dart app/test/preview_controller_test.dart
echo "plan 03a ok"
```
