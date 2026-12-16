import 'package:material_ui/material_ui.dart';

import '../../data/wire/ask.dart';
import '../shell/hold_button.dart';
import '../theme/tokens.dart';

/// The question an agent is waiting on, answerable from the card.
/// The command is shown whole: the person sees what they approve.
class AskCard extends StatefulWidget {
  const AskCard({
    super.key,
    required this.ask,
    required this.enabled,
    required this.onChoose,
    this.onSubmit,
    this.refusal,
  });

  final Ask ask;

  /// False while an answer is in flight or the copy is not live: every choice is dimmed.
  final bool enabled;
  final ValueChanged<String> onChoose;

  /// A multi-select question: the ids ticked when the person submits.
  final ValueChanged<List<String>>? onSubmit;

  /// Why the last answer was refused, shown under the choices until it no longer applies.
  final String? refusal;

  static final _approves = RegExp(
    r'^\s*(yes|allow|approve|run|accept|trust)\b',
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

  @override
  State<AskCard> createState() => _AskCardState();
}

class _AskCardState extends State<AskCard> {
  /// The boxes of a multi-select question: what the screen shows, until the person ticks.
  late final Set<String> _ticked = {
    for (final c in widget.ask.choices)
      if (c.checked) c.id,
  };

  Ask get ask => widget.ask;
  bool get enabled => widget.enabled;
  bool get _high => ask.risk == Risk.high;

  /// Labels too long for a row of buttons are stacked as tiles instead of cut.
  bool get _long => ask.choices.any((c) => c.label.length > 18);

  /// The lines under a label: the description, then why the phone cannot answer it.
  List<Widget> _notes(Choice c) => [
    for (final line in [?c.detail, ?c.unavailable])
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          line,
          style: TextStyle(color: Tk.textSoft, fontSize: 13, height: 1.35),
        ),
      ),
  ];

  /// One option of a question: its label, the description under it, and when the phone
  /// cannot answer it, dimmed with why. A plain question is one tap.
  Widget _option(Choice c) {
    final reason = c.unavailable;
    // A second guard: whatever the ask's kind, a risky or standing choice is held.
    if (AskCard.needsHold(c, _high)) {
      return Padding(
        padding: const EdgeInsets.only(bottom: Tk.s8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HoldButton(
              dense: true,
              label: c.label,
              enabled: enabled && reason == null,
              onFire: () => widget.onChoose(c.id),
            ),
            ..._notes(c),
          ],
        ),
      );
    }
    final on = enabled && reason == null;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Tk.radiusChip),
      side: BorderSide(color: on && c.primary ? Tk.accentSoft : Tk.line),
    );
    // A tile, not a pill: the label and its whole description wrap inside it.
    return Padding(
      padding: const EdgeInsets.only(bottom: Tk.s8),
      child: Semantics(
        button: true,
        enabled: on,
        child: Material(
          color: Colors.transparent,
          shape: shape,
          child: InkWell(
            customBorder: shape,
            onTap: on ? () => widget.onChoose(c.id) : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: Tk.minTouch),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      c.label,
                      style: TextStyle(
                        color: on ? Tk.text : Tk.muted,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    ..._notes(c),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// One box of a multi-select question. Ticking is local; Submit sends them all.
  Widget _box(Choice c) {
    final on = enabled && c.unavailable == null;
    return InkWell(
      onTap: on ? () => setState(() => _toggle(c.id)) : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Tk.minTouch),
        child: Row(
          children: [
            Checkbox(
              value: _ticked.contains(c.id),
              onChanged: on ? (_) => setState(() => _toggle(c.id)) : null,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.label, style: const TextStyle(fontSize: 15)),
                  ..._notes(c),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _toggle(String id) {
    if (!_ticked.remove(id)) _ticked.add(id);
  }

  Widget _submit() {
    final ids = [
      for (final c in ask.choices)
        if (_ticked.contains(c.id)) c.id,
    ];
    final send = widget.onSubmit;
    // Submitting a standing or risky choice is held, like choosing it alone.
    final hold = ask.choices.any(
      (c) => _ticked.contains(c.id) && AskCard.needsHold(c, _high),
    );
    final on = enabled && send != null;
    // Behind tabs the review page follows: the agent gets nothing until it.
    final label = ask.tabs.isEmpty ? 'Submit' : 'Next';
    return Padding(
      padding: const EdgeInsets.only(top: Tk.s8),
      child: hold
          ? HoldButton(
              dense: true,
              label: label,
              enabled: on,
              onFire: () => send?.call(ids),
            )
          : FilledButton(
              onPressed: on ? () => send(ids) : null,
              child: Text(label),
            ),
    );
  }

  /// The questions of a call that asks several, the one showing now in full strength.
  Widget _tabs() => Padding(
    padding: const EdgeInsets.only(bottom: Tk.s8),
    child: Wrap(
      spacing: Tk.s12,
      children: [
        for (final t in ask.tabs)
          Text(
            t,
            style: TextStyle(
              fontSize: 12,
              fontWeight: t == ask.tab ? FontWeight.w600 : FontWeight.w400,
              color: t == ask.tab ? Tk.text : Tk.muted,
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final question = ask.kind == AskKind.question;
    final theme = Theme.of(context);
    // Compact buttons: 36 dp to see, 13 sp text; the touch area stays 48.
    final compact = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(48, 36)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 14),
      ),
      textStyle: WidgetStatePropertyAll(
        TextStyle(
          fontFamily: Tk.fontSans,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
      tapTargetSize: MaterialTapTargetSize.padded,
    );
    return Theme(
      data: theme.copyWith(
        filledButtonTheme: FilledButtonThemeData(
          style: compact.merge(theme.filledButtonTheme.style),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: compact.merge(theme.outlinedButtonTheme.style),
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Tk.raised,
          borderRadius: BorderRadius.circular(Tk.radiusChip),
        ),
        child: Padding(
          padding: const EdgeInsets.all(Tk.s12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (ask.tabs.isNotEmpty) _tabs(),
              // The whole question: the person can't answer what they can't read.
              Text(
                ask.subject,
                style: const TextStyle(
                  fontSize: 15,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                ),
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
              if (ask.multi) ...[
                for (final c in ask.choices) _box(c),
                _submit(),
              ] else if (question || _long)
                for (final c in ask.choices) _option(c)
              else
                Wrap(
                  spacing: Tk.s8,
                  runSpacing: Tk.s8,
                  children: [
                    for (final c in ask.choices)
                      if (AskCard.needsHold(c, _high))
                        HoldButton(
                          dense: true,
                          label: c.label,
                          enabled: enabled && c.unavailable == null,
                          onFire: () => widget.onChoose(c.id),
                        )
                      else if (c.primary)
                        FilledButton(
                          onPressed: enabled && c.unavailable == null
                              ? () => widget.onChoose(c.id)
                              : null,
                          child: Text(c.label, overflow: TextOverflow.ellipsis),
                        )
                      else
                        OutlinedButton(
                          onPressed: enabled && c.unavailable == null
                              ? () => widget.onChoose(c.id)
                              : null,
                          child: Text(c.label, overflow: TextOverflow.ellipsis),
                        ),
                  ],
                ),
              // A choice the phone cannot give stays, dimmed, with why.
              if (!ask.multi && !question && !_long)
                for (final c in ask.choices)
                  if (c.unavailable case final why?)
                    Padding(
                      padding: const EdgeInsets.only(top: Tk.s8),
                      child: Text(
                        '${c.label}: $why',
                        style: TextStyle(color: Tk.muted, fontSize: 13),
                      ),
                    ),
              if (widget.refusal case final why?)
                Padding(
                  padding: const EdgeInsets.only(top: Tk.s8),
                  child: Text(
                    why,
                    key: const Key('ask-refusal'),
                    style: TextStyle(color: Tk.muted, fontSize: 13),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
