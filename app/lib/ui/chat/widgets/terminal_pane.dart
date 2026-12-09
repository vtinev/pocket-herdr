import 'package:material_ui/material_ui.dart';

import '../../../data/services/pocketd_client.dart';
import '../../shell/toast.dart';
import '../../theme/tokens.dart';
import '../chat_view_model.dart' show ChatViewModel;
import 'composer.dart';
import 'key_row.dart';
import 'screen_view.dart';

/// A terminal screen with a keyboard: the screen live, the keys to move through it and a
/// line to type. The one view for a plain terminal and for an agent's own screen.
///
/// With [guarded], every key and line carries the hash of the screen last painted; pocketd
/// sends nothing if the screen has moved on, and the view looks again. Enter is off until
/// a fresh screen has painted and while the machine is offline.
class TerminalPane extends StatefulWidget {
  const TerminalPane({
    super.key,
    required this.read,
    required this.send,
    required this.press,
    required this.toasts,
    this.stop,
    this.canStop = false,
    this.stale = false,
    this.offlineReason,
    this.guarded = true,
    this.hint = 'Type to the terminal',
    this.note,
  });

  final Future<Screen> Function() read;
  final Future<void> Function(String text, String? screenHash) send;
  final Future<void> Function(String key, String? screenHash) press;
  final Future<void> Function()? stop;
  final bool canStop;
  final Toasts toasts;

  /// The machine is not reachable: no reads, no Enter.
  final bool stale;
  final String? offlineReason;
  final bool guarded;
  final String hint;
  final String? note;

  @override
  State<TerminalPane> createState() => _TerminalPaneState();
}

class _Draft extends ChangeNotifier {
  String text = '';
  bool sending = false;

  void changed() => notifyListeners();
}

class _TerminalPaneState extends State<TerminalPane> {
  final _refresh = ScreenRefresh();
  final _draft = _Draft();
  String? _hash;
  bool _fresh = false;

  @override
  void dispose() {
    _refresh.dispose();
    _draft.dispose();
    super.dispose();
  }

  String? get _guard => widget.guarded ? _hash : null;

  Future<String> _read() async {
    try {
      final s = await widget.read();
      _hash = s.hash;
      if (mounted && !_fresh) setState(() => _fresh = true);
      return s.text;
    } on Object {
      if (mounted && _fresh) setState(() => _fresh = false);
      rethrow;
    }
  }

  void _lookAgain() {
    widget.toasts.show('The screen changed — look again');
    _refresh.now();
  }

  Future<void> _press(String key) async {
    try {
      await widget.press(key, _guard);
    } on ScreenChanged {
      if (mounted) _lookAgain();
      return;
    } on Object catch (e) {
      widget.toasts.show('Not pressed: ${ChatViewModel.reasonOf(e)}');
      return;
    }
    if (mounted) _refresh.now();
  }

  Future<void> _send() async {
    final text = _draft.text.trim();
    if (text.isEmpty || _draft.sending) return;
    _draft.sending = true;
    _draft.changed();
    try {
      await widget.send(text, _guard);
      _draft.text = '';
    } on ScreenChanged {
      if (mounted) _lookAgain();
    } on Object catch (e) {
      // The line stays in the box.
      widget.toasts.show('Not sent: ${ChatViewModel.reasonOf(e)}');
    } finally {
      _draft.sending = false;
      _draft.changed();
    }
    if (mounted) _refresh.now();
  }

  @override
  Widget build(BuildContext context) {
    final live = !widget.stale && _fresh;
    final why = widget.stale
        ? '${widget.offlineReason ?? 'Offline'}. Enter is off until the screen is live.'
        : (_fresh
              ? null
              : 'Waiting for the screen. Enter is off until it shows.');
    return Column(
      children: [
        Expanded(
          child: ScreenView(
            read: _read,
            refresh: _refresh,
            paused: widget.stale,
            note: widget.note,
          ),
        ),
        if (why != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, 0),
            child: Text(why, style: TextStyle(color: Tk.muted, fontSize: 12)),
          ),
        KeyRow(onPress: _press, enterEnabled: live),
        Composer(
          draft: () => _draft.text,
          listenable: _draft,
          onChanged: (t) => _draft.text = t,
          canSend: !_draft.sending && _draft.text.trim().isNotEmpty,
          hint: widget.hint,
          capitalize: false,
          onSend: _send,
          onStop: widget.stop ?? () async {},
          canStop: widget.canStop && widget.stop != null,
          sending: _draft.sending,
        ),
      ],
    );
  }
}
