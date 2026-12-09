import 'package:material_ui/material_ui.dart';

import '../../data/wire/ask.dart';
import '../shell/hold_button.dart';
import '../theme/tokens.dart';

/// The question an agent is waiting on, answerable from the card.
/// The command is shown whole: the person sees what they approve.
class AskCard extends StatelessWidget {
  const AskCard({
    super.key,
    required this.ask,
    required this.enabled,
    required this.onChoose,
  });

  final Ask ask;

  /// False while an answer is in flight or the copy is not live: every choice is dimmed.
  final bool enabled;
  final ValueChanged<String> onChoose;

  static final _approves = RegExp(
    r'^\s*(yes|allow|approve|run|accept)\b',
    caseSensitive: false,
  );
  static final _standing = RegExp(
    r"auto[- ]?mode|always|don'?t ask again|do not ask again|for the rest|for this session|bypass",
    caseSensitive: false,
  );

  /// What needs a hold: any approval of a risky command, and any choice that grants standing
  /// permission (auto mode, always allow) whatever the command: one stray tap must never
  /// approve or switch off the questions.
  static bool _needsHold(Choice c, bool high) =>
      _standing.hasMatch(c.label) || (high && _approves.hasMatch(c.label));

  @override
  Widget build(BuildContext context) {
    final high = ask.risk == Risk.high;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Tk.raised,
        borderRadius: BorderRadius.circular(Tk.radiusChip),
      ),
      child: Padding(
        padding: const EdgeInsets.all(Tk.s12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              ask.subject,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (ask.command case final command?) ...[
              const SizedBox(height: Tk.s8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 120),
                child: SingleChildScrollView(
                  child: SelectableText(
                    command,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      color: Tk.text,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: Tk.s12),
            Wrap(
              spacing: Tk.s8,
              runSpacing: Tk.s8,
              children: [
                for (final c in ask.choices)
                  if (_needsHold(c, high))
                    HoldButton(
                      label: c.label,
                      enabled: enabled,
                      onFire: () => onChoose(c.id),
                    )
                  else if (c.primary)
                    FilledButton(
                      onPressed: enabled ? () => onChoose(c.id) : null,
                      child: Text(c.label, overflow: TextOverflow.ellipsis),
                    )
                  else
                    OutlinedButton(
                      onPressed: enabled ? () => onChoose(c.id) : null,
                      child: Text(c.label, overflow: TextOverflow.ellipsis),
                    ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
