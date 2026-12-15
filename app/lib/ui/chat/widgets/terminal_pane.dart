import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/services/link.dart' show LinkError;
import '../../../data/services/pocketd_client.dart';
import '../../shell/toast.dart';
import '../../theme/tokens.dart';
import '../chat_view_model.dart' show ChatViewModel;
import 'composer.dart';
import 'key_row.dart';
import 'live_terminal.dart';

/// A terminal screen with a keyboard: the screen live, the keys to move through it and a
/// line to type. The one view for a plain terminal and for an agent's own screen.
///
/// With [guarded], every key and line carries the hash of the screen last painted; pocketd
/// sends nothing if the screen has moved on, and the view drops the hash until the stream
/// brings the next. Enter is off until a hash has arrived and while the machine is
/// offline. The stream runs only while the machine is reachable and the app is in front.
class TerminalPane extends StatefulWidget {
  const TerminalPane({
    super.key,
    required this.updates,
    required this.send,
    required this.press,
    required this.toasts,
    this.stop,
    this.canStop = false,
    this.stale = false,
    this.offlineReason,
    this.sendOff,
    this.keysOff,
    this.guarded = true,
    this.hint = 'Type to the terminal',
    this.note,
    this.onPromptShowing,
  });

  /// A new screen stream each call: subscribing gives a full redraw, so it is called again
  /// on every resume.
  final Stream<ScreenUpdate> Function() updates;
  final Future<void> Function(String text, String? screenHash) send;
  final Future<void> Function(String key, String? screenHash) press;
  final Future<void> Function()? stop;
  final bool canStop;
  final Toasts toasts;

  /// The machine is not reachable: no stream, no Enter.
  final bool stale;
  final String? offlineReason;

  /// Why the agent's backend takes no typed line; `null` when it does.
  final String? sendOff;

  /// Why the agent's backend takes no keys; `null` when it does.
  final String? keysOff;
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
  final _draft = _Draft();

  /// The hash of the screen as drawn; null until one arrives, and again on a reset, a
  /// pause or a changed screen. A hash having arrived is what makes the view fresh.
  String? _hash;

  /// Null while nobody looks (offline, app in the background): no subscription.
  Stream<ScreenUpdate>? _stream;
  var _background = false;

  bool get _fresh => _hash != null;

  /// Why the stream ended (`gone`, `lost` ...); null while it runs. Nothing more comes on
  /// a closed stream: it says so instead of waiting for ever.
  String? _closed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resubscribe();
  }

  void _resubscribe() {
    _hash = null;
    _closed = null;
    _stream = widget.stale || _background ? null : widget.updates();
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
  void didUpdateWidget(TerminalPane old) {
    super.didUpdateWidget(old);
    if (old.stale != widget.stale) _resubscribe();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _draft.dispose();
    super.dispose();
  }

  String? get _guard => widget.guarded ? _hash : null;

  /// The view calls this while it builds (paused, a new stream) as well as from events.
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

  /// Only the hash the refused key or line carried goes: a newer one that arrived while
  /// it was in flight is the screen now, and an idle prompt never sends another.
  void _lookAgain(String? refused) {
    widget.toasts.show('The screen changed — look again');
    if (_hash == refused) setState(() => _hash = null);
  }

  void _promptShowing(PromptShowing e) {
    widget.toasts.show(e.message);
    widget.onPromptShowing?.call();
  }

  Future<void> _press(String key) async {
    final used = _guard;
    try {
      await widget.press(key, used);
    } on ScreenChanged {
      if (mounted) _lookAgain(used);
      return;
    } on PromptShowing catch (e) {
      if (mounted) _promptShowing(e);
      return;
    } on Unconfirmed catch (e) {
      // The keys may have landed: never "not pressed".
      widget.toasts.show(e.message);
      return;
    } on LinkError {
      // Dropped mid-call: the keys may have landed.
      widget.toasts.show(ChatViewModel.unsureKeys);
      return;
    } on Object catch (e) {
      widget.toasts.show('Not pressed: ${ChatViewModel.reasonOf(e)}');
      return;
    }
  }

  Future<void> _send() async {
    final text = _draft.text.trim();
    if (text.isEmpty || _draft.sending) return;
    // Out of the box on the tap; a refusal puts it back if nothing new was typed.
    void giveBack() {
      if (_draft.text.trim().isEmpty) _draft.text = text;
    }

    final used = _guard;
    _draft.text = '';
    _draft.sending = true;
    _draft.changed();
    try {
      await widget.send(text, used);
    } on ScreenChanged {
      giveBack();
      if (mounted) _lookAgain(used);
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
  }

  @override
  Widget build(BuildContext context) {
    final live = !widget.stale && _fresh;
    // A guarded view types only against a screen it has seen; a plain terminal needs
    // only the link (Enter still waits for a fresh read).
    final reachable =
        _closed == null && (widget.guarded ? live : !widget.stale);
    final canType = reachable && widget.sendOff == null;
    final canPress = reachable && widget.keysOff == null;
    // What the backend does not offer, each reason once.
    final off = {widget.sendOff, widget.keysOff}.nonNulls.join(' ');
    final closed = switch (_closed) {
      null => null,
      'gone' => "It's gone: the terminal was closed on the machine.",
      _ => 'Lost the screen. Go back and open it again.',
    };
    final why = widget.stale
        ? '${widget.offlineReason ?? 'Offline'}. Typing is off until the screen is live.'
        : closed != null
        ? '$closed Typing is off.'
        : off.isNotEmpty
        ? off
        : (_fresh
              ? null
              : 'Waiting for the screen. Typing is off until it shows.');
    return Column(
      children: [
        if (widget.note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Tk.s16, 0, Tk.s16, Tk.s8),
            child: Text(
              widget.note!,
              style: TextStyle(color: Tk.muted, fontSize: 12),
            ),
          ),
        Expanded(
          child: LiveTerminal(
            updates: _stream ?? const Stream.empty(),
            paused: widget.stale || closed != null,
            // What the screen shows; the line under it says why typing is off.
            note: widget.stale || closed == null
                ? null
                : 'Closed on the machine — showing the last screen',
            onHash: _onHash,
            onClosed: (reason) {
              if (mounted) setState(() => _closed = reason);
            },
          ),
        ),
        if (why != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s8, Tk.s16, 0),
            child: Text(why, style: TextStyle(color: Tk.muted, fontSize: 12)),
          ),
        KeyRow(
          onPress: _press,
          enabled: canPress,
          enterEnabled: live && widget.keysOff == null,
        ),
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
