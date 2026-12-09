import 'package:material_ui/material_ui.dart';

import '../../../data/models/slash_command.dart';
import '../../theme/tokens.dart';
import 'screen_view.dart';

/// A built-in command answers on the terminal (a server list, a model picker): this shows
/// that screen live, with the keys to move through it. It reads only while it is open.
Future<void> showCommandPanel(
  BuildContext context, {
  required SlashCommand command,
  required Future<String> Function() read,
  required Future<void> Function(List<String> keys) press,
}) {
  final refresh = ScreenRefresh();
  Future<void> tap(String key) async {
    await press([key]);
    refresh.now();
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Tk.sheet,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(Tk.radiusSheet)),
    ),
    builder: (context) => ConstrainedBox(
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
                    style: const TextStyle(
                      fontFamily: Tk.fontMono,
                      fontSize: 15,
                      color: Tk.accent,
                    ),
                  ),
                  const SizedBox(width: Tk.s8),
                  const Expanded(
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
              child: ScreenView(
                read: read,
                refresh: refresh,
                every: const Duration(seconds: 1),
              ),
            ),
            Padding(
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
                          onTap: () => tap(key),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  ).whenComplete(refresh.dispose);
}

class _Key extends StatelessWidget {
  const _Key({
    super.key,
    required this.onTap,
    this.label,
    this.icon,
    this.accent = false,
  });

  final VoidCallback onTap;
  final String? label;
  final IconData? icon;
  final bool accent;

  @override
  Widget build(BuildContext context) => Material(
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
                  style: const TextStyle(fontSize: 13, color: Tk.text),
                ),
        ),
      ),
    ),
  );
}
