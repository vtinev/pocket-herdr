# 04b. The preview sheet and the "Preview open" bar

**Scope:** `app/lib/ui/chat/widgets/preview_sheet.dart` (new), `app/test/preview_sheet_test.dart` (new).
Do not touch anything else. Do not commit.

Executes release plan `../2026-12-14-previews-gallery.md` §A, fourth checkbox ("Screen"):
the sheet (machine name, listed ports with program and folder, a field to type a port, the
recent ports), Open (lease, then `launchUrl(..., mode: LaunchMode.inAppBrowserView)`, with
`LaunchMode.externalApplication` when `supportsLaunchMode` says no) and the bar with Open
again and Close. Plan 04c puts them in the chat screen and the app.

**Prerequisites:** plans 03a and 04a are done. Proof (must print `ok`):

```sh
grep -q 'class PreviewController' app/lib/ui/chat/preview_controller.dart && grep -q 'abstract interface class PreviewBackend' app/lib/data/repositories/preview_repository.dart && echo ok
```

## Context

`url_launcher` is already a dependency; the only call today is in
`app/lib/ui/chat/widgets/markdown_style.dart` (`launchUrl(uri, mode:
LaunchMode.externalApplication)`), and no test fakes it. So the launch is injected:
`ChatPreview.launch` defaults to `launchPreview` and tests pass a function that records URLs.
The app's sheets are `showModalBottomSheet` with `backgroundColor: Tk.sheet` and
`showDragHandle: true` (see `_showMenu` in `chat_screen.dart`); this one does the same.

## Behaviour (rules)

1. The sheet loads the recent ports and the listed ports when it opens. While listing it
   shows a 2 px `LinearProgressIndicator`. A listing failure shows
   `Couldn't list the ports: <why>` (`Key('preview-ports-error')`); an empty list shows
   `No program is listening on this machine. Type a port below.` The field and Open stay in
   every case (a pocketd without `preview.ports` gives an empty list).
2. A listed port is a `ListTile` with `Key('preview-port-<port>')`, title `<port>  <program>`
   (just `<port>` without a program) and the folder as subtitle; a tap opens it on the
   address pocketd reported.
3. A typed port (`Key('preview-port-field')`, button `Key('preview-open')` "Open", or the
   keyboard's submit) goes through `parsePreviewPort`; invalid shows `Type a port from 1 to
   65535.` in `Key('preview-error')` and opens nothing. It opens on the listed address when
   the port is listed, else `PreviewAddress.v4`. A recent port is an `ActionChip`
   `Key('preview-recent-<port>')` and opens the same way. Editing the field clears the error.
4. Open: FIRST `controller.open(...)`; on any error show `Couldn't open port <port>: <why>`
   and keep the sheet and the typed text. THEN `backend.remember(machineId, port)`, THEN
   `launch(session.url)`; false or a throw shows
   `Couldn't open a browser tab. The preview is open at <url>` (the preview stays open, the
   bar can retry). Success closes the sheet. While opening, Open and the tiles are disabled.
   `<why>` is the message of a `PreviewException` or `RpcException`, `the connection closed.`
   for a `LinkError`.
5. `PreviewBar` shows only while `controller.current` is not null:
   `Key('preview-bar')`, the session's `serviceLine`, `Key('preview-again')` "Open again"
   (calls `launch(url)` again) and `Key('preview-close')` "Close" (`controller.close()`).
6. `launchPreview(url)`: `LaunchMode.inAppBrowserView` when
   `supportsLaunchMode(LaunchMode.inAppBrowserView)` is true, else
   `LaunchMode.externalApplication`. It is not unit-tested (platform); the phone test covers it.

All 9 tests below were run against exactly this code on 2026-12-14 and pass. Each test ends
by closing the preview (`previewTest`): an open preview's 10-minute idle timer would
otherwise fail the widget test's "no pending timers" check.

## Steps

- [x] 1. **Add the failing tests.** Create `app/test/preview_sheet_test.dart` with exactly:

```dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/data/repositories/preview_repository.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/wire/preview.dart';
import 'package:pocket_herdr/ui/chat/preview_controller.dart';
import 'package:pocket_herdr/ui/chat/widgets/preview_sheet.dart';
import 'package:pocket_herdr/ui/theme/tokens.dart';

class FakePreviewBackend implements PreviewBackend {
  List<PreviewPort> listed = const [];
  Object? portsError;
  List<int> recentPorts = const [];
  final remembered = <int>[];

  @override
  Future<List<PreviewPort>> ports(String machineId) async {
    if (portsError case final e?) throw e;
    return listed;
  }

  @override
  Future<List<int>> recent(String machineId) async => recentPorts;

  @override
  Future<void> remember(String machineId, int port) async =>
      remembered.add(port);
}

class FakeTransport implements PreviewTransport {
  final opens = <(int, PreviewAddress)>[];
  final activities = <StreamController<void>>[];
  PreviewException? failWith;

  @override
  Future<PreviewLease> openPreview(int port, PreviewAddress address) async {
    opens.add((port, address));
    if (failWith case final e?) throw e;
    final activity = StreamController<void>.broadcast();
    activities.add(activity);
    return PreviewLease(
      localPort: 10000 + port,
      activity: activity.stream,
      closer: () async {
        if (!activity.isClosed) await activity.close();
      },
    );
  }
}

void main() {
  late FakePreviewBackend backend;
  late FakeTransport transport;
  late PreviewController controller;
  late List<String> launches;
  late bool launchWorks;
  late ChatPreview preview;

  setUp(() {
    backend = FakePreviewBackend();
    transport = FakeTransport();
    controller = PreviewController(transportFor: (_) => transport);
    launches = [];
    launchWorks = true;
    preview = ChatPreview(
      backend: backend,
      controller: controller,
      launch: (url) async {
        launches.add('$url');
        return launchWorks;
      },
    );
  });

  /// A widget test that closes the preview at its end: the idle timer of a preview left
  /// open must not outlive the test.
  void previewTest(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        await body(tester);
        await controller.close();
      });

  /// A chat-like page with the bar on top and a button that opens the sheet.
  Future<void> showSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: PocketTheme.current(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                PreviewBar(preview: preview),
                TextButton(
                  onPressed: () => showPreviewSheet(
                    context,
                    preview,
                    machineId: 'm1',
                    machineName: 'WSL',
                  ),
                  child: const Text('menu'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('menu'));
    await tester.pumpAndSettle();
  }

  Future<void> typeAndOpen(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const Key('preview-port-field')), text);
    await tester.tap(find.byKey(const Key('preview-open')));
    await tester.pumpAndSettle();
  }

  previewTest('a_listed_port_shows_program_and_folder_and_opens_on_tap', (
    tester,
  ) async {
    backend.listed = const [
      PreviewPort(
        port: 5173,
        address: PreviewAddress.v6,
        program: 'node',
        cwd: '/home/u/app',
      ),
      PreviewPort(port: 8080, address: PreviewAddress.v4),
    ];
    await showSheet(tester);
    expect(find.text('Preview on WSL'), findsOneWidget);
    expect(find.text('5173  node'), findsOneWidget);
    expect(find.text('/home/u/app'), findsOneWidget);
    expect(find.text('8080'), findsOneWidget);
    await tester.tap(find.byKey(const Key('preview-port-5173')));
    await tester.pumpAndSettle();
    expect(transport.opens, [(5173, PreviewAddress.v6)]);
    expect(launches, ['http://127.0.0.1:15173/']);
    expect(backend.remembered, [5173]);
    expect(find.byType(PreviewSheet), findsNothing, reason: 'the sheet closes');
  });

  previewTest('a_typed_port_opens_on_127_0_0_1', (tester) async {
    await showSheet(tester);
    await typeAndOpen(tester, '3000');
    expect(transport.opens, [(3000, PreviewAddress.v4)]);
    expect(launches, ['http://127.0.0.1:13000/']);
  });

  previewTest('an_invalid_port_says_so_and_keeps_the_text', (tester) async {
    await showSheet(tester);
    await typeAndOpen(tester, '70000');
    expect(find.text('Type a port from 1 to 65535.'), findsOneWidget);
    expect(find.text('70000'), findsOneWidget);
    expect(transport.opens, isEmpty);
    // Editing clears the error.
    await tester.enterText(find.byKey(const Key('preview-port-field')), '7000');
    await tester.pump();
    expect(find.byKey(const Key('preview-error')), findsNothing);
  });

  previewTest('a_failed_open_says_what_happened_and_keeps_the_typed_port', (
    tester,
  ) async {
    transport.failWith = const PreviewException(
      'Nothing answers on port 4000: Connection refused',
    );
    await showSheet(tester);
    await typeAndOpen(tester, '4000');
    expect(
      find.text(
        "Couldn't open port 4000: Nothing answers on port 4000: Connection refused",
      ),
      findsOneWidget,
    );
    expect(find.text('4000'), findsOneWidget);
    expect(find.byType(PreviewSheet), findsOneWidget);
    expect(controller.current, isNull);
    expect(launches, isEmpty);
  });

  previewTest('no_browser_tab_says_so_and_the_preview_stays_open', (
    tester,
  ) async {
    launchWorks = false;
    await showSheet(tester);
    await typeAndOpen(tester, '5173');
    expect(
      find.text(
        "Couldn't open a browser tab. The preview is open at http://127.0.0.1:15173/",
      ),
      findsOneWidget,
    );
    expect(controller.current, isNotNull);
  });

  previewTest('recent_ports_are_offered', (tester) async {
    backend.recentPorts = const [3000, 8000];
    await showSheet(tester);
    await tester.tap(find.byKey(const Key('preview-recent-8000')));
    await tester.pumpAndSettle();
    expect(transport.opens, [(8000, PreviewAddress.v4)]);
  });

  previewTest('no_listed_ports_still_offers_the_typed_port', (tester) async {
    await showSheet(tester);
    expect(
      find.text('No program is listening on this machine. Type a port below.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('preview-port-field')), findsOneWidget);
  });

  previewTest('a_listing_failure_says_so_and_keeps_the_field', (tester) async {
    backend.portsError = const RpcException(-32000, 'proc is unreadable');
    await showSheet(tester);
    expect(
      find.text("Couldn't list the ports: proc is unreadable"),
      findsOneWidget,
    );
    await typeAndOpen(tester, '5173');
    expect(transport.opens, [(5173, PreviewAddress.v4)]);
  });

  previewTest('the_bar_opens_again_and_closes', (tester) async {
    await showSheet(tester);
    expect(find.byKey(const Key('preview-bar')), findsNothing);
    await typeAndOpen(tester, '5173');
    expect(find.text('Preview open: WSL, port 5173'), findsOneWidget);
    await tester.tap(find.byKey(const Key('preview-again')));
    await tester.pump();
    expect(launches, hasLength(2));
    expect(launches.last, 'http://127.0.0.1:15173/');
    await tester.tap(find.byKey(const Key('preview-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('preview-bar')), findsNothing);
    expect(controller.current, isNull);
    expect(transport.activities.single.isClosed, isTrue);
  });
}
```

  Check: it fails to compile (`preview_sheet.dart` does not exist):

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/preview_sheet_test.dart) ; echo "exit=$?  (expected: non-zero)"
```

- [x] 2. **The sheet and the bar.** Create `app/lib/ui/chat/widgets/preview_sheet.dart` with
  exactly:

```dart
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../data/repositories/preview_repository.dart';
import '../../../data/services/link.dart';
import '../../../data/wire/preview.dart';
import '../../theme/tokens.dart';
import '../preview_controller.dart';

/// Opens [url] in a browser tab over the app (a Chrome Custom Tab), or in the browser
/// app where such tabs are not supported. False when nothing could open it.
Future<bool> launchPreview(Uri url) async {
  final tab = await supportsLaunchMode(LaunchMode.inAppBrowserView);
  return launchUrl(
    url,
    mode: tab ? LaunchMode.inAppBrowserView : LaunchMode.externalApplication,
  );
}

/// What a chat needs for Preview, built once by the app.
class ChatPreview {
  ChatPreview({
    required this.backend,
    required this.controller,
    this.launch = launchPreview,
  });

  final PreviewBackend backend;
  final PreviewController controller;

  /// Opens a URL in a browser tab; tests pass a fake.
  final Future<bool> Function(Uri url) launch;
}

String _why(Object e) => switch (e) {
  PreviewException(:final message) => message,
  RpcException(:final message) => message,
  LinkError() => 'the connection closed.',
  _ => '$e',
};

/// The sheet behind the chat menu's Preview.
Future<void> showPreviewSheet(
  BuildContext context,
  ChatPreview preview, {
  required String machineId,
  required String machineName,
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: Tk.sheet,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheet) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
    child: SafeArea(
      child: PreviewSheet(
        preview: preview,
        machineId: machineId,
        machineName: machineName,
      ),
    ),
  ),
);

/// The machine's listening ports, its recent ones and a field to type one. Opening one
/// starts the tunnel and shows the page in a browser tab.
class PreviewSheet extends StatefulWidget {
  const PreviewSheet({
    super.key,
    required this.preview,
    required this.machineId,
    required this.machineName,
  });

  final ChatPreview preview;
  final String machineId;
  final String machineName;

  @override
  State<PreviewSheet> createState() => _PreviewSheetState();
}

class _PreviewSheetState extends State<PreviewSheet> {
  final _field = TextEditingController();
  List<PreviewPort>? _ports;
  String? _portsError;
  List<int> _recent = const [];
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final backend = widget.preview.backend;
    final recent = await backend.recent(widget.machineId);
    if (mounted) setState(() => _recent = recent);
    try {
      final ports = await backend.ports(widget.machineId);
      if (mounted) setState(() => _ports = ports);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _ports = const [];
          _portsError = "Couldn't list the ports: ${_why(e)}";
        });
      }
    }
  }

  /// A listed port opens on the address pocketd reported; any other on `127.0.0.1`.
  void _openPort(int port) {
    final listed = _ports?.where((p) => p.port == port).firstOrNull;
    unawaited(_open(port, listed?.address ?? PreviewAddress.v4));
  }

  void _openTyped() {
    final port = parsePreviewPort(_field.text);
    if (port == null) {
      setState(() => _error = 'Type a port from 1 to 65535.');
      return;
    }
    _openPort(port);
  }

  Future<void> _open(int port, PreviewAddress address) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final preview = widget.preview;
    final PreviewSession session;
    try {
      session = await preview.controller.open(
        machineId: widget.machineId,
        machineName: widget.machineName,
        port: port,
        address: address,
      );
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = "Couldn't open port $port: ${_why(e)}";
        });
      }
      return;
    }
    await preview.backend.remember(widget.machineId, port);
    bool launched;
    try {
      launched = await preview.launch(session.url);
    } on Object {
      launched = false;
    }
    if (!mounted) return;
    if (!launched) {
      setState(() {
        _busy = false;
        _error =
            "Couldn't open a browser tab. The preview is open at ${session.url}";
      });
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final ports = _ports;
    final muted = TextStyle(color: Tk.muted);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Preview on ${widget.machineName}',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: Tk.s4),
          Text(
            "Opens a port of this machine in a browser tab, through this app's connection.",
            style: muted,
          ),
          const SizedBox(height: Tk.s8),
          if (ports == null)
            const LinearProgressIndicator(minHeight: 2)
          else if (_portsError case final e?)
            Text(e, key: const Key('preview-ports-error'), style: muted)
          else if (ports.isEmpty)
            Text(
              'No program is listening on this machine. Type a port below.',
              style: muted,
            )
          else
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final p in ports)
                    ListTile(
                      key: Key('preview-port-${p.port}'),
                      contentPadding: EdgeInsets.zero,
                      enabled: !_busy,
                      leading: const Icon(Icons.language),
                      title: Text('${p.port}  ${p.program ?? ''}'.trim()),
                      subtitle: p.cwd == null
                          ? null
                          : Text(
                              p.cwd!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                      onTap: () => unawaited(_open(p.port, p.address)),
                    ),
                ],
              ),
            ),
          if (_recent.isNotEmpty) ...[
            const SizedBox(height: Tk.s8),
            Wrap(
              spacing: Tk.s8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Recent', style: muted),
                for (final port in _recent)
                  ActionChip(
                    key: Key('preview-recent-$port'),
                    label: Text('$port'),
                    onPressed: _busy ? null : () => _openPort(port),
                  ),
              ],
            ),
          ],
          const SizedBox(height: Tk.s8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('preview-port-field'),
                  controller: _field,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    hintText: 'Port, e.g. 5173',
                  ),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  onSubmitted: (_) => _openTyped(),
                ),
              ),
              const SizedBox(width: Tk.s8),
              FilledButton(
                key: const Key('preview-open'),
                onPressed: _busy ? null : _openTyped,
                child: const Text('Open'),
              ),
            ],
          ),
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          if (_error case final e?)
            Padding(
              padding: const EdgeInsets.only(top: Tk.s8),
              child: Text(
                e,
                key: const Key('preview-error'),
                style: TextStyle(color: Tk.danger),
              ),
            ),
        ],
      ),
    );
  }
}

/// While a preview is open: what is open, Open again, Close.
class PreviewBar extends StatelessWidget {
  const PreviewBar({super.key, required this.preview});

  final ChatPreview preview;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: preview.controller,
    builder: (context, _) {
      final session = preview.controller.current;
      if (session == null) return const SizedBox.shrink();
      return Container(
        key: const Key('preview-bar'),
        color: Tk.raised,
        padding: const EdgeInsets.symmetric(horizontal: Tk.s16),
        child: Row(
          children: [
            Icon(Icons.language, size: 16, color: Tk.textSoft),
            const SizedBox(width: Tk.s8),
            Expanded(
              child: Text(
                session.serviceLine,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              key: const Key('preview-again'),
              onPressed: () => unawaited(preview.launch(session.url)),
              child: const Text('Open again'),
            ),
            TextButton(
              key: const Key('preview-close'),
              onPressed: () => unawaited(preview.controller.close()),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    },
  );
}
```

  Check: all 9 tests pass.

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/preview_sheet_test.dart)
```

  If one fails, fix `preview_sheet.dart`, not the test. Do not add `pump` loops with
  durations.

- [x] 3. **Format and analyze.** Run
  `export PATH="$HOME/development/flutter/bin:$PATH"; (cd app && dart format lib/ui/chat/widgets/preview_sheet.dart test/preview_sheet_test.dart)`
  then `(cd app && flutter analyze)`: `No issues found!`. Fix issues in the code; never add
  `// ignore:`.

## Final check

```sh
set -e
export PATH="$HOME/development/flutter/bin:$PATH"
(cd app && flutter test test/preview_sheet_test.dart test/preview_controller_test.dart)
(cd app && dart format --output=none --set-exit-if-changed lib/ui/chat/widgets/preview_sheet.dart test/preview_sheet_test.dart)
(cd app && flutter analyze)
grep -q 'mode: tab ? LaunchMode.inAppBrowserView : LaunchMode.externalApplication' app/lib/ui/chat/widgets/preview_sheet.dart
grep -q 'supportsLaunchMode(LaunchMode.inAppBrowserView)' app/lib/ui/chat/widgets/preview_sheet.dart
grep -q 'class PreviewBar extends StatelessWidget' app/lib/ui/chat/widgets/preview_sheet.dart
grep -q 'class ChatPreview' app/lib/ui/chat/widgets/preview_sheet.dart
! grep -rn 'ignore:' app/lib/ui/chat/widgets/preview_sheet.dart app/test/preview_sheet_test.dart
echo "plan 04b ok"
```
