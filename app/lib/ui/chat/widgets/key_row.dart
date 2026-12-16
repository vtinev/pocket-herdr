import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';

/// The keys to move through a terminal screen. One bar, shared by a command's panel and
/// the terminal view: Enter always in reach, the rest in a row that scrolls sideways.
/// The arrows open a small pad above the bar, the screen still in view.
class KeyRow extends StatefulWidget {
  const KeyRow({
    super.key,
    required this.onPress,
    this.enabled = true,
    this.enterEnabled = true,
    this.armed,
    this.onArm,
    this.arrowsInline = false,
    this.trailing,
  });

  final void Function(String key) onPress;

  /// Off: every key is dimmed.
  final bool enabled;

  /// Enter can approve what the screen asks: off until the screen shown is live.
  final bool enterEnabled;

  /// `ctrl` or `alt` while it waits for the next typed character; null when neither.
  final String? armed;

  /// Arms or disarms a modifier; no Ctrl or Alt keys without it.
  final ValueChanged<String?>? onArm;

  /// The four arrows in the row itself (a command's panel is mostly arrows).
  final bool arrowsInline;

  /// After Enter: the typing mode switch.
  final Widget? trailing;

  @override
  State<KeyRow> createState() => _KeyRowState();
}

const _arrows = [
  ('up', Icons.keyboard_arrow_up_rounded),
  ('down', Icons.keyboard_arrow_down_rounded),
  ('left', Icons.keyboard_arrow_left_rounded),
  ('right', Icons.keyboard_arrow_right_rounded),
];

class _KeyRowState extends State<KeyRow> {
  var _pad = false;

  VoidCallback? _tap(String key) =>
      widget.enabled ? () => widget.onPress(key) : null;

  Widget _key(
    String key, {
    String? label,
    IconData? icon,
    VoidCallback? onTap,
    bool accent = false,
    String? semantics,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 3),
    child: SizedBox(
      width: 52,
      child: _Key(
        key: Key('key-$key'),
        label: label,
        icon: icon,
        accent: accent,
        semantics: semantics,
        onTap: onTap,
      ),
    ),
  );

  Widget _modifier(String name, String label) {
    final armed = widget.armed == name;
    return _key(
      name,
      label: label,
      accent: armed,
      semantics: armed ? '$label on: the next letter goes with it' : label,
      onTap: widget.enabled ? () => widget.onArm!(armed ? null : name) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final row = [
      _key('esc', label: 'Esc', onTap: _tap('esc')),
      _key('tab', label: 'Tab', onTap: _tap('tab')),
      if (widget.onArm != null) ...[
        _modifier('ctrl', 'Ctrl'),
        _modifier('alt', 'Alt'),
      ],
      if (widget.arrowsInline)
        for (final (k, icon) in _arrows) _key(k, icon: icon, onTap: _tap(k))
      else
        _key(
          'arrows',
          icon: Icons.open_with_rounded,
          accent: _pad,
          semantics: _pad ? 'Hide the arrows' : 'Arrows',
          onTap: () => setState(() => _pad = !_pad),
        ),
      _key('shift+tab', label: '⇧Tab', onTap: _tap('shift+tab')),
      _key(
        'backspace',
        icon: Icons.backspace_outlined,
        semantics: 'Backspace',
        onTap: _tap('backspace'),
      ),
      _key('space', label: 'Space', onTap: _tap('space')),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_pad && !widget.arrowsInline)
          _ArrowPad(key: const Key('arrow-pad'), onTap: _tap),
        Padding(
          padding: const EdgeInsets.fromLTRB(Tk.s12, Tk.s12, Tk.s12, Tk.s8),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: row),
                ),
              ),
              _key(
                'enter',
                icon: Icons.keyboard_return_rounded,
                accent: true,
                semantics: 'Enter',
                onTap: widget.enterEnabled ? _tap('enter') : null,
              ),
              ?widget.trailing,
            ],
          ),
        ),
      ],
    );
  }
}

/// Up above, left, down and right below: the arrows as a thumb finds them.
class _ArrowPad extends StatelessWidget {
  const _ArrowPad({super.key, required this.onTap});

  final VoidCallback? Function(String key) onTap;

  @override
  Widget build(BuildContext context) {
    Widget arrow(String k, IconData icon) => Padding(
      padding: const EdgeInsets.all(3),
      child: SizedBox(
        width: 64,
        child: _Key(
          key: Key('key-$k'),
          icon: icon,
          semantics: k,
          onTap: onTap(k),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: Tk.s8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          arrow('up', Icons.keyboard_arrow_up_rounded),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              arrow('left', Icons.keyboard_arrow_left_rounded),
              arrow('down', Icons.keyboard_arrow_down_rounded),
              arrow('right', Icons.keyboard_arrow_right_rounded),
            ],
          ),
        ],
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({
    super.key,
    required this.onTap,
    this.label,
    this.icon,
    this.accent = false,
    this.semantics,
  });

  /// Null: dimmed and not pressable.
  final VoidCallback? onTap;
  final String? label;
  final IconData? icon;
  final bool accent;
  final String? semantics;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: semantics ?? label,
    child: Opacity(
      opacity: onTap == null ? 0.4 : 1,
      child: Material(
        color: accent ? Tk.accent.withValues(alpha: 0.16) : Tk.raised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: accent ? Tk.accent.withValues(alpha: 0.4) : Tk.line,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox(
            height: 48,
            child: Center(
              child: icon != null
                  ? Icon(icon, size: 22, color: accent ? Tk.accent : Tk.text)
                  : Text(
                      label!,
                      style: TextStyle(
                        fontSize: 13,
                        color: accent ? Tk.accent : Tk.text,
                      ),
                    ),
            ),
          ),
        ),
      ),
    ),
  );
}
