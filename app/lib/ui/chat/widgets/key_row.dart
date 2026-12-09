import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';

/// The keys to move through a terminal screen: Esc, Tab, the arrows and Enter. One row,
/// shared by a command's panel and a plain terminal.
class KeyRow extends StatelessWidget {
  const KeyRow({
    super.key,
    required this.onPress,
    this.enabled = true,
    this.enterEnabled = true,
  });

  final void Function(String key) onPress;

  /// Off: every key is dimmed.
  final bool enabled;

  /// Enter can approve what the screen asks: off until the screen shown is live.
  final bool enterEnabled;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Tk.s12, Tk.s12, Tk.s12, Tk.s8),
    child: Row(
      children: [
        for (final (key, label, icon) in const [
          ('esc', 'Esc', null),
          ('tab', 'Tab', null),
          ('up', null, Icons.keyboard_arrow_up_rounded),
          ('down', null, Icons.keyboard_arrow_down_rounded),
          ('left', null, Icons.keyboard_arrow_left_rounded),
          ('right', null, Icons.keyboard_arrow_right_rounded),
          ('enter', null, Icons.keyboard_return_rounded),
        ])
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: _Key(
                key: Key('key-$key'),
                label: label,
                icon: icon,
                accent: key == 'enter',
                onTap: !enabled || (key == 'enter' && !enterEnabled)
                    ? null
                    : () => onPress(key),
              ),
            ),
          ),
      ],
    ),
  );
}

class _Key extends StatelessWidget {
  const _Key({
    super.key,
    required this.onTap,
    this.label,
    this.icon,
    this.accent = false,
  });

  /// Null: dimmed and not pressable.
  final VoidCallback? onTap;
  final String? label;
  final IconData? icon;
  final bool accent;

  @override
  Widget build(BuildContext context) => Opacity(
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
                : Text(label!, style: TextStyle(fontSize: 13, color: Tk.text)),
          ),
        ),
      ),
    ),
  );
}
