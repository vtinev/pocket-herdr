import 'package:material_ui/material_ui.dart';

import '../../../data/wire/chat_event.dart';
import '../../theme/tokens.dart';

/// A compaction as a quiet divider; a command's output under the command's name.
class NoticeView extends StatelessWidget {
  const NoticeView({super.key, required this.notice});

  final ChatNotice notice;

  @override
  Widget build(BuildContext context) {
    final detail = notice.detail;
    if (detail == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Tk.s8),
        child: Row(
          children: [
            const Expanded(child: Divider(color: Tk.line)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Tk.s12),
              child: Text(
                notice.text,
                style: const TextStyle(color: Tk.muted, fontSize: 12),
              ),
            ),
            const Expanded(child: Divider(color: Tk.line)),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          notice.text,
          style: const TextStyle(
            color: Tk.muted,
            fontSize: 12,
            fontFamily: Tk.fontMono,
          ),
        ),
        const SizedBox(height: Tk.s4),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(Tk.s12),
          decoration: BoxDecoration(
            color: Tk.background,
            borderRadius: BorderRadius.circular(Tk.radiusChip),
            border: Border.all(color: Tk.line),
          ),
          // Text, not SelectableText: with maxLines that reserves every line, even empty.
          child: Text(
            detail,
            maxLines: 12,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: Tk.fontMono,
              fontSize: 12.5,
              height: 1.45,
              color: Tk.textSoft,
            ),
          ),
        ),
      ],
    );
  }
}
