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
