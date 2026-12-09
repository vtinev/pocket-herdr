import 'package:material_ui/material_ui.dart';

import '../../../data/models/slash_command.dart';
import '../../theme/tokens.dart';
import 'key_row.dart';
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
    shape: RoundedRectangleBorder(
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
              child: ScreenView(
                read: read,
                refresh: refresh,
                every: const Duration(seconds: 1),
              ),
            ),
            KeyRow(onPress: tap),
          ],
        ),
      ),
    ),
  ).whenComplete(refresh.dispose);
}
