import 'package:material_ui/material_ui.dart';

import '../../data/services/update_check.dart';
import '../theme/tokens.dart';

/// A release's notes as short lists: New, Fixed, Faster.
class ReleaseNotesView extends StatelessWidget {
  const ReleaseNotesView({super.key, required this.notes});

  final String notes;

  @override
  Widget build(BuildContext context) {
    final sections = parseNotes(notes);
    if (sections.isEmpty) {
      return Text(
        'Fixes and small improvements.',
        style: TextStyle(color: Tk.textSoft),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final s in sections) ...[
          Padding(
            padding: const EdgeInsets.only(top: Tk.s12, bottom: Tk.s4),
            child: Text(
              s.title,
              style: TextStyle(
                color: Tk.muted,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          for (final item in s.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 8, right: Tk.s12),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Tk.textSoft,
                        shape: BoxShape.circle,
                      ),
                      child: const SizedBox.square(dimension: 4),
                    ),
                  ),
                  Expanded(
                    child: Text(item, style: TextStyle(color: Tk.text)),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

/// A sheet with a title, scrolling notes and what to do at the bottom.
class NotesSheet extends StatelessWidget {
  const NotesSheet({
    super.key,
    required this.title,
    required this.notes,
    required this.footer,
  });

  final String title;
  final String notes;
  final Widget footer;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Tk.s24, Tk.s8, Tk.s24, Tk.s16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                color: Tk.text,
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: Tk.s16),
                child: ReleaseNotesView(notes: notes),
              ),
            ),
            footer,
          ],
        ),
      ),
    ),
  );
}

/// Once, after the app updated itself: what this version added.
Future<void> showWhatsNew(BuildContext context, Release r) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => NotesSheet(
        title: "What's new in ${r.version}",
        notes: r.notes,
        footer: SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: () => Navigator.of(sheet).pop(),
            child: const Text('Got it'),
          ),
        ),
      ),
    );
