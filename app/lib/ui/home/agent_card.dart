import 'package:material_ui/material_ui.dart';

import '../../data/repositories/agents_repository.dart';
import '../../data/wire/agent.dart';
import '../../data/wire/ask.dart';
import '../../data/repositories/project_info_repository.dart';
import '../projects/project_logo.dart';
import '../shell/provider_logo.dart';
import '../theme/tokens.dart';
import 'ask_card.dart';

/// "5m", "3h", "2d". Under a minute is "now": a seconds counter would move at rest.
String formatAge(Duration d) {
  if (d.inMinutes < 1) return 'now';
  if (d.inHours < 1) return '${d.inMinutes}m';
  if (d.inDays < 1) return '${d.inHours}h';
  return '${d.inDays}d';
}

String _seenText(Duration d) =>
    d.inMinutes < 1 ? 'just now' : '${formatAge(d)} ago';

/// One agent: kind, title, where it runs, how long it has been in this state, what it is doing.
class AgentCard extends StatelessWidget {
  const AgentCard({
    super.key,
    required this.item,
    required this.now,
    required this.onOpen,
    required this.ask,
    required this.answering,
    required this.onAnswer,
    this.onAnswerMany,
    this.onOpenScreen,
    this.info,
    this.refusal,
    this.finished = false,
    this.pinned = false,
    this.onHold,
  });

  /// Finished a turn the person has not looked at yet.
  final bool finished;
  final bool pinned;

  /// A long press: the session's actions.
  final VoidCallback? onHold;

  final MachineAgent item;
  final DateTime now;
  final VoidCallback onOpen;

  /// The ask to show, or null when there is none (or it was already answered).
  final Ask? ask;
  final bool answering;
  final ValueChanged<String> onAnswer;
  final ValueChanged<List<String>>? onAnswerMany;

  /// Opens the terminal screen itself: for a prompt the phone could not read.
  final VoidCallback? onOpenScreen;

  /// The project's git branch, beside its name; none without it.
  final ProjectInfoBackend? info;

  /// Why the last answer to [ask] was refused; shown under its choices.
  final String? refusal;

  /// Nothing written by a working agent for this long shows as quiet.
  static const _quietAfter = Duration(minutes: 10);

  /// Only states worth a glance get a dot; idle and a seen finish stay quiet.
  Color? _phaseDot(Phase p) => switch (p) {
    Phase.needsYou => Tk.attention,
    Phase.working => Tk.accent,
    Phase.error => Tk.danger,
    _ when finished => Tk.ok,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final a = item.agent;
    final since = DateTime.fromMillisecondsSinceEpoch(a.phaseSinceMs);
    Duration ago(DateTime t) =>
        now.difference(t).isNegative ? Duration.zero : now.difference(t);
    // "Working" for hours with nothing written for a while reads as quiet.
    final quiet = a.phase == Phase.working && a.activeMs != null
        ? ago(DateTime.fromMillisecondsSinceEpoch(a.activeMs!))
        : null;
    final age = quiet != null && quiet >= _quietAfter
        ? 'quiet ${formatAge(quiet)}'
        : formatAge(ago(since));
    final seen = item.seenAt;
    final needs = a.phase == Phase.needsYou;
    final card = Material(
      color: Tk.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Tk.radiusCard),
        side: needs ? BorderSide(color: Tk.attention) : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onOpen,
            onLongPress: onHold,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                Tk.s16,
                Tk.s12,
                Tk.s16,
                ask == null ? Tk.s12 : 0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      ProviderLogo(a.kind),
                      const SizedBox(width: Tk.s12),
                      Expanded(
                        child: Text(
                          a.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      if (pinned) ...[
                        const SizedBox(width: Tk.s8),
                        Icon(
                          Icons.push_pin_outlined,
                          key: const Key('pinned'),
                          size: 14,
                          color: Tk.muted,
                          semanticLabel: 'Pinned',
                        ),
                      ],
                      if (finished && a.phase != Phase.needsYou) ...[
                        const SizedBox(width: Tk.s8),
                        Text(
                          'Done',
                          style: TextStyle(color: Tk.ok, fontSize: 12),
                        ),
                      ],
                      if (_phaseDot(a.phase) case final dot?) ...[
                        const SizedBox(width: Tk.s8),
                        DecoratedBox(
                          key: const Key('phase-dot'),
                          decoration: BoxDecoration(
                            color: dot,
                            shape: BoxShape.circle,
                          ),
                          child: const SizedBox.square(dimension: 8),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: Tk.s4),
                  Padding(
                    // Under the title, past the logo.
                    padding: const EdgeInsets.only(left: 30),
                    child: ProjectInfoBuilder(
                      backend: info,
                      machineId: item.machineId,
                      path: (a.projectRoot ?? a.cwd).replaceAll(
                        RegExp(r'/+$'),
                        '',
                      ),
                      builder: (context, p) => Text(
                        [
                          a.projectName,
                          ?p?.branchLabel,
                          ?a.paneLabel,
                          item.machineName,
                          age,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Tk.muted, fontSize: 13),
                      ),
                    ),
                  ),
                  if (item.stale && item.offlineReason != null) ...[
                    const SizedBox(height: Tk.s4),
                    Text(
                      seen == null
                          ? item.offlineReason!
                          : '${item.offlineReason!} · last seen ${_seenText(ago(seen))}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Tk.attention, fontSize: 13),
                    ),
                  ] else if (a.activity != null) ...[
                    const SizedBox(height: Tk.s4),
                    Text(
                      a.activity!,
                      // Two lines only for what needs the person; the rest stays quiet.
                      maxLines: needs ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14),
                    ),
                  ],
                  // Waiting on the person with nothing the phone could read (and not an answer just
                  // given): point at the real screen, where the prompt is.
                  if (needs &&
                      ask == null &&
                      a.ask == null &&
                      !item.stale &&
                      onOpenScreen != null) ...[
                    const SizedBox(height: Tk.s8),
                    InkWell(
                      onTap: onOpenScreen,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: Tk.minTouch,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Needs you — open it to answer',
                            style: TextStyle(color: Tk.muted, fontSize: 13),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          // The prompt sits outside the card's long press: a slow tap or a hold on a
          // choice must answer, never lose the arena to the session sheet (500 ms).
          if (ask != null)
            GestureDetector(
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  Tk.s16,
                  Tk.s12,
                  Tk.s16,
                  Tk.s12,
                ),
                child: AskCard(
                  key: ValueKey('ask/${ask!.id}'),
                  ask: ask!,
                  enabled: !item.stale && !answering && a.can('answer'),
                  onChoose: onAnswer,
                  onSubmit: onAnswerMany,
                  // Stale with no reason yet: the link is coming back. The choices
                  // are off until then; this says why a tap does nothing.
                  refusal:
                      refusal ??
                      (item.stale && item.offlineReason == null
                          ? 'Connecting to ${item.machineName}…'
                          : a.whyNot('answer')),
                ),
              ),
            ),
        ],
      ),
    );
    return Opacity(opacity: item.stale ? 0.6 : 1, child: card);
  }
}
