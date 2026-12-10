import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';

/// A button that must be held for 600 ms. For what is risky or cannot be undone.
/// The fill starts on pointer-down; letting go or sliding off cancels it.
class HoldButton extends StatefulWidget {
  const HoldButton({
    super.key,
    required this.label,
    required this.onFire,
    this.enabled = true,
    this.color,
    this.dense = false,
  });

  static const holdTime = Duration(milliseconds: 600);

  final String label;
  final VoidCallback onFire;
  final bool enabled;

  /// Danger by default: a hold guards what is risky.
  final Color? color;

  /// On a card: 36 dp to see and 13 sp text; the touch area stays 48.
  final bool dense;

  @override
  State<HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<HoldButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fill;
  bool _armed = false;

  /// A tap (too short a hold) shows how to use it for a moment.
  Timer? _hint;

  /// The hold just fired: the release that ends it is not a tap.
  bool _fired = false;

  @override
  void initState() {
    super.initState();
    _fill = AnimationController(vsync: this, duration: HoldButton.holdTime)
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) {
          _fired = true;
          if (widget.enabled) {
            widget.onFire();
          }
          _fill.value = 0;
          _armed = false;
        }
      });
  }

  @override
  void didUpdateWidget(HoldButton old) {
    super.didUpdateWidget(old);
    // A hold belongs to the button the finger went down on: if it was disabled or changed
    // under the finger, the hold is over.
    if (!widget.enabled || old.label != widget.label) {
      _cancel();
    }
  }

  @override
  void dispose() {
    _hint?.cancel();
    _fill.dispose();
    super.dispose();
  }

  void _cancel() {
    if (!mounted) return;
    _armed = false;
    _fill.value = 0;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    return Semantics(
      button: true,
      enabled: enabled,
      label: '${widget.label}, hold to confirm',
      onLongPress: enabled ? widget.onFire : null,
      // A tap is taken here, never by the card under it: it says how to confirm.
      child: GestureDetector(
        onTap: () => setState(() {
          if (_fired) return;
          _hint?.cancel();
          _hint = Timer(const Duration(seconds: 2), () {
            if (mounted) setState(() => _hint = null);
          });
        }),
        child: Listener(
          onPointerDown: enabled
              ? (_) {
                  _fired = false;
                  _armed = true;
                  _fill.forward(from: 0);
                }
              : null,
          onPointerUp: (_) => _cancel(),
          onPointerCancel: (_) => _cancel(),
          onPointerMove: (e) {
            if (!_armed) return;
            final box = context.findRenderObject()! as RenderBox;
            if (!(Offset.zero & box.size).contains(
              box.globalToLocal(e.position),
            )) {
              _cancel();
            }
          },
          child: Padding(
            padding: EdgeInsets.symmetric(
              vertical: widget.dense ? (Tk.minTouch - 36) / 2 : 0,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: widget.dense ? 36 : Tk.minTouch,
                minWidth: Tk.minTouch,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Tk.radiusPill),
                child: AnimatedBuilder(
                  animation: _fill,
                  builder: (context, _) => DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: enabled ? (widget.color ?? Tk.danger) : Tk.muted,
                      ),
                      borderRadius: BorderRadius.circular(Tk.radiusPill),
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned.fill(
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: _fill.value,
                            child: ColoredBox(
                              color: (widget.color ?? Tk.danger).withValues(
                                alpha: 0.35,
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: widget.dense ? 14 : Tk.s16,
                            vertical: widget.dense ? Tk.s8 : Tk.s12,
                          ),
                          child: Text(
                            _hint != null
                                ? 'Hold to confirm'
                                : 'Hold: ${widget.label}',
                            style: TextStyle(
                              color: enabled
                                  ? (widget.color ?? Tk.danger)
                                  : Tk.muted,
                              fontWeight: FontWeight.w600,
                              fontSize: widget.dense ? 13 : null,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
