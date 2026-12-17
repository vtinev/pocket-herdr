import 'package:material_ui/material_ui.dart';

import '../../../data/wire/chat_event.dart';
import '../../theme/tokens.dart';
import 'markdown_style.dart';

/// A compaction as a quiet divider; a command's output under the command's name;
/// another agent's report as markdown under who sent it.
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
            Expanded(child: Divider(color: Tk.line)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Tk.s12),
              child: Text(
                notice.text,
                style: TextStyle(color: Tk.muted, fontSize: 12),
              ),
            ),
            Expanded(child: Divider(color: Tk.line)),
          ],
        ),
      );
    }
    if (notice.markdown) return _Report(title: notice.text, text: detail);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          notice.text,
          style: TextStyle(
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
            style: TextStyle(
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

/// Another agent's report: its first lines, the rest one tap away.
class _Report extends StatefulWidget {
  const _Report({required this.title, required this.text});

  final String title;
  final String text;

  @override
  State<_Report> createState() => _ReportState();
}

class _ReportState extends State<_Report> {
  bool _open = false;

  // shortcut: length, not measured height, decides "Show all"; measure if short
  // reports with many lines get cut.
  bool get _long => widget.text.length > 600;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(Tk.s12),
    decoration: BoxDecoration(
      color: Tk.background,
      borderRadius: BorderRadius.circular(Tk.radiusChip),
      border: Border.all(color: Tk.line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.smart_toy_outlined, size: 16, color: Tk.muted),
            const SizedBox(width: Tk.s8),
            Expanded(
              child: Text(
                widget.title,
                style: TextStyle(
                  color: Tk.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: Tk.s8),
        if (_long && !_open)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ClipRect(
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: ChatMarkdown(widget.text),
              ),
            ),
          )
        else
          ChatMarkdown(widget.text),
        if (_long)
          TextButton(
            onPressed: () => setState(() => _open = !_open),
            child: Text(_open ? 'Show less' : 'Show all'),
          ),
      ],
    ),
  );
}
