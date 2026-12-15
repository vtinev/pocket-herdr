# 03b. The keep-alive service line and Close button, wired in the app

**Scope:** `app/lib/data/services/notifier.dart`, `app/lib/ui/notify/notify_controller.dart`,
`app/test/notify_controller_test.dart`, `app/lib/app.dart`.
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §A, third checkbox, second half:
while a preview is open the existing keep-alive service (`flutter_foreground_task`) runs with
the line `Preview open: <machine>, port <n>` and a Close button, also with notifications
switched off; `AppServices` owns the one `PreviewController`.

**Prerequisites:** plan 03a is done. Proof (must print `ok`):

```sh
grep -q 'class PreviewController' app/lib/ui/chat/preview_controller.dart && grep -q 'void keepAliveEnded()' app/lib/data/repositories/machines_repository.dart && echo ok
```

## How it works today

`NotifyController` (app/lib/ui/notify/notify_controller.dart) alone starts and stops the
service through `Notifier.startWatching(text)` / `stopWatching()`; it runs only while
notifications are on, the app is in the background and an agent is busy. When it stops in
the background it calls `onIdleInBackground` (which pauses the links). In `app.dart`,
`machines.keepAlive = agents.keepAlive = () => notify!.shouldWatch;`.

## Behaviour (rules)

1. One service, one owner: the preview never calls `Notifier` itself; it goes through
   `NotifyController.setPreview(String? line)`.
2. `NotifyController._apply` builds the service text from parts: the preview line (if any),
   then `Watching N agents` (only when notifications are on, the app is in the background
   and an agent is busy), joined by ` · `. Non-empty: start or update the service with that
   text and `closeAction: true` exactly when a preview line is present. Empty while running:
   stop it, and in the background call `onIdleInBackground`. Notification shows/cancels
   still happen only when notifications are on.
3. `Notifier.startWatching(String text, {bool closeAction = false})`; `Notifier.closePressed`
   is a `Stream<void>`. In `AndroidNotifier` a Close button (`NotificationButton(id: 'close',
   text: 'Close')`) needs a task handler in the service's own isolate (`serviceTask`), which
   sends the button id to the app (`FlutterForegroundTask.sendDataToMain`); `init()` opens
   the port (`initCommunicationPort`) and turns `'close'` into a `closePressed` event. The
   handler is passed only when `closeAction` is true, so watching alone starts no second
   Flutter engine.
4. `app.dart`: `machines.keepAlive` is true while watching OR while a preview is open;
   `agents.keepAlive` stays watching only (the agent feed may rest during a preview). When
   the preview changes, `notify?.setPreview(preview.current?.serviceLine)`; when it has
   closed, `machines.keepAliveEnded()`. `notifier?.closePressed` closes the preview.
   `refreshWidgets` re-pauses the links only when `machines.keepAlive` is false (today it
   asks `notify?.shouldWatch`, which would close an open preview's link after a widget
   refresh).

The Android side (rule 3's button) cannot run in unit tests; docs/phone-test.md covers it.
The 3 new tests and all 7 old ones in notify_controller_test.dart were run against exactly
this code on 2026-12-14 and pass, as did smoke_test.dart and open_chat_test.dart (they build
`AppServices`).

## Steps

- [ ] 1. **Add the failing tests.** In `app/test/notify_controller_test.dart`, in
  `class FakeNotifier`, replace

```dart
  @override
  Future<void> startWatching(String text) async => log.add('watch $text');
```

  with

```dart
  @override
  Future<void> startWatching(String text, {bool closeAction = false}) async =>
      log.add('watch $text${closeAction ? ' +close' : ''}');

  @override
  Stream<void> get closePressed => const Stream.empty();
```

  and inside `main()`, after the last test `a_busy_shell_is_not_watched` (its `  });`) and
  before the `}` that closes `main()`, add:

```dart

  test(
    'a_preview_keeps_the_service_with_a_close_button_even_when_off',
    () async {
      expect(c.enabled, isFalse);
      await c.setPreview('Preview open: WSL, port 5173');
      expect(n.log, ['watch Preview open: WSL, port 5173 +close']);
      await c.setPreview(null);
      expect(n.log.last, 'stop');
      expect(idled, 0, reason: 'in front, nothing has to close');
    },
  );

  test('a_preview_closed_in_the_background_lets_the_links_close', () async {
    c.didChangeAppLifecycleState(AppLifecycleState.paused);
    await c.setPreview('Preview open: WSL, port 5173');
    await c.setPreview(null);
    expect(n.log.last, 'stop');
    expect(idled, 1);
  });

  test('preview_and_watching_share_one_service', () async {
    await c.setEnabled(true);
    await feed([busy('t1')]);
    c.didChangeAppLifecycleState(AppLifecycleState.paused);
    await pumpEventQueue();
    n.log.clear();
    await c.setPreview('Preview open: WSL, port 5173');
    expect(n.log, [
      'watch Preview open: WSL, port 5173 · Watching 1 agent +close',
    ]);
    await c.setPreview(null);
    expect(n.log.last, 'watch Watching 1 agent', reason: 'still watching');
    expect(n.log, isNot(contains('stop')));
    expect(idled, 0);
  });
```

  Check: it fails to compile (`closePressed` / `setPreview` are not defined):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/notify_controller_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [ ] 2. **The interface.** In `app/lib/data/services/notifier.dart`, in
  `abstract interface class Notifier`, replace

```dart
  /// Starts, or updates, the quiet "Watching N agents" service that keeps links open.
  Future<void> startWatching(String text);
  Future<void> stopWatching();
```

  with

```dart
  /// Starts, or updates, the quiet service that keeps links open ("Watching N agents",
  /// "Preview open: ..."). With [closeAction] its notification has a Close button whose
  /// presses arrive on [closePressed].
  Future<void> startWatching(String text, {bool closeAction = false});
  Future<void> stopWatching();

  /// The service notification's Close button was pressed.
  Stream<void> get closePressed;
```

- [ ] 3. **The Android side.** In the same file:
  - insert just before `class AndroidNotifier implements Notifier {`:

```dart
/// The service's own isolate: it only passes a button press on to the app.
@pragma('vm:entry-point')
void serviceTask() => FlutterForegroundTask.setTaskHandler(_ServiceTask());

class _ServiceTask extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationButtonPressed(String id) =>
      FlutterForegroundTask.sendDataToMain(id);
}

```

  - replace

```dart
  final _taps = StreamController<String>.broadcast();
  bool _watching = false;
```

  with

```dart
  final _taps = StreamController<String>.broadcast();
  final _closes = StreamController<void>.broadcast();
  bool _watching = false;

  static const _closeId = 'close';

  @override
  Stream<void> get closePressed => _closes.stream;
```

  - in `init()`, insert before `    final launch = await _plugin.getNotificationAppLaunchDetails();`:

```dart
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.addTaskDataCallback((Object data) {
      if (data == _closeId) _closes.add(null);
    });
```

  - replace the whole `startWatching` method with:

```dart
  @override
  Future<void> startWatching(String text, {bool closeAction = false}) async {
    // The Close button needs the service's own isolate (serviceTask); without one,
    // watching alone starts no second engine.
    final buttons = closeAction
        ? const [NotificationButton(id: _closeId, text: 'Close')]
        : const <NotificationButton>[];
    if (_watching) {
      await FlutterForegroundTask.updateService(
        notificationTitle: 'pocket-herdr',
        notificationText: text,
        notificationButtons: buttons,
        callback: closeAction ? serviceTask : null,
      );
      return;
    }
    _watching = true;
    await FlutterForegroundTask.startService(
      serviceId: 7,
      serviceTypes: [ForegroundServiceTypes.specialUse],
      notificationTitle: 'pocket-herdr',
      notificationText: text,
      notificationIcon: const NotificationIcon(
        metaDataName: 'dev.pocketherdr.STAT_ICON',
      ),
      notificationButtons: buttons,
      callback: closeAction ? serviceTask : null,
    );
  }
```

  Check: `(cd app && flutter analyze lib/data/services/notifier.dart)` shows no error
  (with the PATH export first).

- [ ] 4. **The controller.** In `app/lib/ui/notify/notify_controller.dart`:
  - after the field `  String? _watchText;` add:

```dart

  /// The service's line for an open preview, or null.
  String? _preview;
```

  - insert before `  Future<void> setFinished(bool on) async {`:

```dart
  /// Shows [line] in the keep-alive service while a preview is open, with a Close
  /// button, whether or not notifications are on; null when it has closed.
  Future<void> setPreview(String? line) async {
    if (line == _preview) return;
    _preview = line;
    await _apply();
  }

```

  - replace the start of `_apply` up to (not including) `} else if (_watching) {`, i.e. this:

```dart
  Future<void> _apply() async {
    if (!enabled) {
      if (_watching) await _stop();
      return;
    }
    for (final a in _policy.update(_last, clock(), foreground: _foreground)) {
      switch (a) {
        case final Show s:
          await notifier.show(s);
        case Cancel(:final key):
          await notifier.cancel(key);
      }
    }
    if (!_foreground && _busy) {
      final n = _last
          .where(
            (a) =>
                a.agent.kind != AgentKind.shell &&
                !a.stale &&
                a.agent.phase != Phase.idle,
          )
          .length;
      final text = 'Watching $n agent${n == 1 ? '' : 's'}';
      if (!_watching || text != _watchText) {
        _watching = true;
        _watchText = text;
        await notifier.startWatching(text);
      }
    } else if (_watching) {
```

  with:

```dart
  Future<void> _apply() async {
    if (enabled) {
      for (final a in _policy.update(_last, clock(), foreground: _foreground)) {
        switch (a) {
          case final Show s:
            await notifier.show(s);
          case Cancel(:final key):
            await notifier.cancel(key);
        }
      }
    }
    final watch = enabled && !_foreground && _busy;
    final parts = [?_preview, if (watch) _watchLine()];
    if (parts.isNotEmpty) {
      final text = parts.join(' · ');
      if (!_watching || text != _watchText) {
        _watching = true;
        _watchText = text;
        await notifier.startWatching(text, closeAction: _preview != null);
      }
    } else if (_watching) {
```

  (the `} else if (_watching) { await _stop(); if (!_foreground) onIdleInBackground?.call(); }`
  that follows stays as it is). `?_preview` is Dart's null-aware list element: it adds
  `_preview` only when it is not null.
  - insert before `  Future<void> _stop() async {`:

```dart
  String _watchLine() {
    final n = _last
        .where(
          (a) =>
              a.agent.kind != AgentKind.shell &&
              !a.stale &&
              a.agent.phase != Phase.idle,
        )
        .length;
    return 'Watching $n agent${n == 1 ? '' : 's'}';
  }

```

  Check: all 10 tests pass.

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/notify_controller_test.dart)
```

- [ ] 5. **Wire it in the app.** In `app/lib/app.dart`:
  - after `import 'ui/chat/chat_view_models.dart';` add `import 'ui/chat/preview_controller.dart';`
  - in the `AppServices` constructor replace

```dart
      machines.keepAlive = agents.keepAlive = () => notify!.shouldWatch;
    }
```

  with

```dart
      agents.keepAlive = () => notify!.shouldWatch;
    }
    // A preview holds the links open in the background like watching does, and shows
    // in the same keep-alive service, with a Close button.
    machines.keepAlive = () =>
        (notify?.shouldWatch ?? false) || preview.current != null;
    preview.addListener(() {
      unawaited(notify?.setPreview(preview.current?.serviceLine));
      if (preview.current == null) machines.keepAliveEnded();
    });
    notifier?.closePressed.listen((_) => unawaited(preview.close()));
```

  - after the field line `  late final ModsController mods;` add:

```dart

  /// The one web preview the app can have open.
  late final PreviewController preview = PreviewController(
    transportFor: machines.previewFor,
  );
```

  - in `refreshWidgets`, replace
    `    if (resting && !front && !(notify?.shouldWatch ?? false)) {` with
    `    if (resting && !front && !(machines.keepAlive?.call() ?? false)) {`

  Check: the app still builds its services:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/smoke_test.dart test/open_chat_test.dart)
```

- [ ] 6. **Format and analyze.** Run
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/data/services/notifier.dart lib/ui/notify/notify_controller.dart test/notify_controller_test.dart lib/app.dart)`
  then `(cd app && flutter analyze)`: it must say `No issues found!`. Fix issues in the code;
  never add `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/notify_controller_test.dart test/preview_controller_test.dart test/machines_repository_test.dart test/smoke_test.dart test/open_chat_test.dart)
(cd app && dart format --output=none --set-exit-if-changed lib/data/services/notifier.dart lib/ui/notify/notify_controller.dart test/notify_controller_test.dart lib/app.dart)
(cd app && flutter analyze)
grep -q 'Future<void> startWatching(String text, {bool closeAction = false});' app/lib/data/services/notifier.dart
grep -q 'Stream<void> get closePressed;' app/lib/data/services/notifier.dart
grep -q "@pragma('vm:entry-point')" app/lib/data/services/notifier.dart
grep -q 'Future<void> setPreview(String? line)' app/lib/ui/notify/notify_controller.dart
grep -q 'machines.keepAliveEnded()' app/lib/app.dart
grep -q 'late final PreviewController preview' app/lib/app.dart
! grep -q 'machines.keepAlive = agents.keepAlive' app/lib/app.dart
! grep -rn 'ignore:' app/lib/data/services/notifier.dart app/lib/ui/notify/notify_controller.dart
echo "plan 03b ok"
```
