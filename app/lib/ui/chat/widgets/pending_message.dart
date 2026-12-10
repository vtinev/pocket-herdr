import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';
import '../chat_view_model.dart' show Outgoing, OutgoingState;
import 'markdown_style.dart';

/// A message the person sent that the agent's log has not echoed yet: their bubble,
/// dimmed, with where it stands under it and what they can do about it.
class PendingMessage extends StatelessWidget {
  const PendingMessage({
    super.key,
    required this.message,
    required this.onCheckScreen,
    required this.onSendAgain,
    required this.onEdit,
  });

  final Outgoing message;
  final VoidCallback onCheckScreen;
  final VoidCallback onSendAgain;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final (status, color) = switch (m.state) {
      OutgoingState.sending => ('Sending…', Tk.muted),
      OutgoingState.queued => ('Queued — the agent is busy', Tk.muted),
      OutgoingState.refused => ('Not sent: ${m.reason ?? 'refused'}', Tk.danger),
      OutgoingState.unsure => (
        m.reason ?? "Couldn't tell if it was sent",
        Tk.attention,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Opacity(
          opacity: 0.6,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.85,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Tk.raised,
                borderRadius: BorderRadius.circular(Tk.radiusCard),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Tk.s16,
                  vertical: Tk.s12,
                ),
                child: Text(m.text, style: chatTextStyle),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: Tk.s4),
          child: Text(status, style: TextStyle(color: color, fontSize: 12)),
        ),
        if (m.state == OutgoingState.unsure)
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: onCheckScreen, child: const Text('Check screen')),
              TextButton(onPressed: onSendAgain, child: const Text('Send again')),
            ],
          ),
        if (m.state == OutgoingState.refused)
          TextButton(onPressed: onEdit, child: const Text('Edit')),
      ],
    );
  }
}
