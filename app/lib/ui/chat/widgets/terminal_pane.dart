import 'package:material_ui/material_ui.dart';

import '../../../data/services/link.dart' show LinkError;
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
    this.onPromptShowing,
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

  /// A card answers what the terminal shows: where to go to find it (leave this view).
  final VoidCallback? onPromptShowing;

  @override
  State<TerminalPane> createState() => _TerminalPaneState();
}

class _Draft extends ChangeNotifier {
  String text = '';
  bool sending = false;

  void changed() => notifyListeners();
}

class _TerminalPaneState extends State<TerminalPane>
    with WidgetsBindingObserver {
  final _refresh = ScreenRefresh();
  final _draft = _Draft();
  String? _hash;
  bool _fresh = false;

  /// Bumped whenever what was painted stops counting (resume, offline, a changed
  /// screen): a read that began before it cannot make the view fresh again.
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _forget() {
    _epoch++;
    _fresh = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(_forget);
  }

  @override
  void didUpdateWidget(TerminalPane old) {
    super.didUpdateWidget(old);
    if (old.stale != widget.stale) _forget();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refresh.dispose();
    _draft.dispose();
    super.dispose();
  }

  String? get _guard => widget.guarded ? _hash : null;

  Future<String> _read() async {
    final epoch = _epoch;
    try {
      final s = await widget.read();
      if (epoch == _epoch) {
        _hash = s.hash;
        if (mounted && !_fresh) setState(() => _fresh = true);
      }
      return s.text;
    } on Object {
      if (mounted && _fresh) setState(_forget);
      rethrow;
    }
  }

  void _lookAgain() {
    widget.toasts.show('The screen changed — look again');
    setState(_forget);
    _refresh.now();
  }

  void _promptShowing(PromptShowing e) {
    widget.toasts.show(e.message);
    widget.onPromptShowing?.call();
  }

  Future<void> _press(String key) async {
    try {
      await widget.press(key, _guard);
    } on ScreenChanged {
      if (mounted) _lookAgain();
      return;
    } on PromptShowing catch (e) {
      if (mounted) _promptShowing(e);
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
    // Out of the box on the tap; a refusal puts it back if nothing new was typed.
    void giveBack() {
      if (_draft.text.trim().isEmpty) _draft.text = text;
    }

    _draft.text = '';
    _draft.sending = true;
    _draft.changed();
    try {
      await widget.send(text, _guard);
    } on ScreenChanged {
      giveBack();
      if (mounted) _lookAgain();
    } on PromptShowing catch (e) {
      giveBack();
      if (mounted) _promptShowing(e);
    } on Unconfirmed catch (e) {
      // It may have gone: never back into the box, where a tap would send it twice.
      widget.toasts.show(e.message);
    } on LinkError {
      widget.toasts.show("Couldn't tell if it was sent — check the screen");
    } on Object catch (e) {
      giveBack();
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
    // A guarded view types only against a screen it has seen; a plain terminal needs
    // only the link (Enter still waits for a fresh read).
    final canType = widget.guarded ? live : !widget.stale;
    final why = widget.stale
        ? '${widget.offlineReason ?? 'Offline'}. Typing is off until the screen is live.'
        : (_fresh
              ? null
              : 'Waiting for the screen. Typing is off until it shows.');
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
        KeyRow(onPress: _press, enabled: canType, enterEnabled: live),
        Composer(
          draft: () => _draft.text,
          listenable: _draft,
          onChanged: (t) => _draft.text = t,
          canSend: canType && !_draft.sending && _draft.text.trim().isNotEmpty,
          hint: widget.hint,
          capitalize: false,
          enabled: canType,
          onSend: _send,
          onStop: widget.stop ?? () async {},
          canStop: widget.canStop && widget.stop != null,
          sending: _draft.sending,
        ),
      ],
    );
  }
}
