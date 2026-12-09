import 'package:material_ui/material_ui.dart';

import '../../../data/wire/chat_event.dart';
import '../../theme/tokens.dart';

/// The agent's plan as a checklist.
class PlanView extends StatelessWidget {
  const PlanView({super.key, required this.plan});

  final ChatPlan plan;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Tk.surface,
        borderRadius: BorderRadius.circular(Tk.radiusChip),
      ),
      child: Padding(
        padding: const EdgeInsets.all(Tk.s12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final i in plan.items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Tk.s4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      switch (i.status) {
                        PlanStatus.done => Icons.check_circle,
                        PlanStatus.active => Icons.play_circle_outline,
                        PlanStatus.pending => Icons.radio_button_unchecked,
                      },
                      size: 18,
                      color: i.status == PlanStatus.done
                          ? Tk.ok
                          : (i.status == PlanStatus.active
                                ? Tk.accent
                                : Tk.muted),
                    ),
                    const SizedBox(width: Tk.s8),
                    Expanded(
                      child: Text(
                        i.text,
                        style: TextStyle(
                          decoration: i.status == PlanStatus.done
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
