import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/models/slash_command.dart';
import '../../../data/services/pocketd_client.dart' show ScreenUpdate;
import '../../theme/tokens.dart';
import 'key_row.dart';
import 'live_terminal.dart';

/// A built-in command answers on the terminal (a server list, a model picker): this shows
/// that screen live, with the keys to move through it. It streams only while it is open.
///
/// [updates] gives a new stream each call (a redraw each time); the panel asks again on
/// every resume and un-stale, and holds none while [stale] or the app is in the background.
/// Keys are off until a hash has shown the screen they would act on.
Future<void> showCommandPanel(
  BuildContext context, {
  required SlashCommand command,
  required Stream<ScreenUpdate> Function() updates,
  required bool Function() stale,
  required Listenable listenable,
  required Future<void> Function(List<String> keys) press,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Tk.sheet,
    showDragHandle: true,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(Tk.radiusSheet)),
    ),
    builder: (context) => _Panel(
      command: command,
      updates: updates,
      stale: stale,
      listenable: listenable,
      press: press,
    ),
  );
}

class _Panel extends StatefulWidget {
  const _Panel({
    required this.command,
    required this.updates,
    required this.stale,
    required this.listenable,
    required this.press,
  });

  final SlashCommand command;
  final Stream<ScreenUpdate> Function() updates;
  final bool Function() stale;
  final Listenable listenable;
  final Future<void> Function(List<String> keys) press;

  @override
  State<_Panel> createState() => _PanelState();
}

class _PanelState extends State<_Panel> with WidgetsBindingObserver {
  Stream<ScreenUpdate>? _stream;
  String? _hash;
  var _background = false;
  late var _stale = widget.stale();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.listenable.addListener(_linkChanged);
    _resubscribe();
  }

  void _resubscribe() {
    _hash = null;
    _stream = _stale || _background ? null : widget.updates();
  }

  void _linkChanged() {
    final now = widget.stale();
    if (now == _stale || !mounted) return;
    _stale = now;
    setState(_resubscribe);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final away =
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    if (away == _background) return;
    _background = away;
    setState(_resubscribe);
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_linkChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onHash(String? hash) {
    if (_hash == hash) return;
    _hash = hash;
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final command = widget.command;
    return ConstrainedBox(
      key: const Key('command-panel'),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s8, Tk.s8),
              child: Row(
                children: [
                  Text(
                    command.typed,
                    style: TextStyle(
                      fontFamily: Tk.fontMono,
                      fontSize: 15,
                      color: Tk.accent,
                    ),
                  ),
                  const SizedBox(width: Tk.s8),
                  Expanded(
                    child: Text(
                      'live on the terminal',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Tk.muted, fontSize: 12),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ),
            Flexible(
              child: LiveTerminal(
                updates: _stream ?? const Stream.empty(),
                paused: _stale,
                onHash: _onHash,
              ),
            ),
            KeyRow(
              onPress: (key) => widget.press([key]),
              enabled: !_stale && _hash != null,
              arrowsInline: true,
            ),
          ],
        ),
      ),
    );
  }
}
