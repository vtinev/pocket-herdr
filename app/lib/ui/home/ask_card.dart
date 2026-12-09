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
  static bool needsHold(Choice c, bool high) =>
      _standing.hasMatch(c.label) || (high && _approves.hasMatch(c.label));

  /// One option of a question: its label, the description under it, and when the phone
  /// cannot answer it, dimmed with why. A plain question is one tap.
  Widget _option(Choice c, bool high) {
    final reason = c.unavailable;
    // A second guard: whatever the ask's kind, a risky or standing choice is held.
    if (needsHold(c, high)) {
      return Padding(
        padding: const EdgeInsets.only(bottom: Tk.s8),
        child: HoldButton(
          label: c.label,
          enabled: enabled && reason == null,
          onFire: () => onChoose(c.id),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: Tk.s8),
      child: OutlinedButton(
        onPressed: enabled && reason == null ? () => onChoose(c.id) : null,
        style: OutlinedButton.styleFrom(
          alignment: Alignment.centerLeft,
          minimumSize: const Size.fromHeight(Tk.minTouch),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(c.label, overflow: TextOverflow.ellipsis),
            for (final line in [?c.detail, ?reason])
              Text(
                line,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Tk.muted, fontSize: 12),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final high = ask.risk == Risk.high;
    final question = ask.kind == AskKind.question;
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
                    style: TextStyle(
                      fontFamily: Tk.fontMono,
                      fontSize: 13,
                      color: Tk.text,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: Tk.s12),
            if (question)
              for (final c in ask.choices) _option(c, high)
            else
              Wrap(
                spacing: Tk.s8,
                runSpacing: Tk.s8,
                children: [
                  for (final c in ask.choices)
                    if (needsHold(c, high))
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
