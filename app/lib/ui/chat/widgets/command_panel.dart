import 'package:material_ui/material_ui.dart';

import '../../../data/models/slash_command.dart';
import '../../theme/tokens.dart';
import 'screen_view.dart';

/// A built-in command answers on the terminal (a cost table, a model picker): this shows
/// that screen live, with the keys to move through it. It reads only while it is open.
Future<void> showCommandPanel(
  BuildContext context, {
  required SlashCommand command,
  required Future<String> Function() read,
  required Future<void> Function(List<String> keys) press,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  backgroundColor: Tk.sheet,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(Tk.radiusSheet)),
  ),
  builder: (context) => SizedBox(
    key: const Key('command-panel'),
    height: MediaQuery.sizeOf(context).height * 0.7,
    child: SafeArea(
      top: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Tk.s16, Tk.s12, Tk.s8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    command.typed,
                    style: const TextStyle(
                      fontFamily: Tk.fontMono,
                      fontSize: 15,
                      color: Tk.accent,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Done'),
                ),
              ],
            ),
          ),
          Expanded(
            child: ScreenView(
              read: read,
              every: const Duration(seconds: 1),
              note: 'Live terminal screen',
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(Tk.s8),
            child: Wrap(
              spacing: Tk.s8,
              runSpacing: Tk.s8,
              alignment: WrapAlignment.center,
              children: [
                for (final (key, label) in const [
                  ('up', '↑'),
                  ('down', '↓'),
                  ('left', '←'),
                  ('right', '→'),
                  ('tab', 'Tab'),
                  ('enter', 'Enter'),
                  ('esc', 'Esc'),
                ])
                  OutlinedButton(
                    key: Key('key-$key'),
                    onPressed: () => press([key]),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(Tk.minTouch, Tk.minTouch),
                      side: const BorderSide(color: Tk.line),
                      foregroundColor: Tk.text,
                    ),
                    child: Text(label),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  ),
);
