import 'package:material_ui/material_ui.dart';

import '../../../data/models/slash_command.dart';
import '../../theme/tokens.dart';

/// The agent's own `/` menu, above the composer while a command word is typed.
class CommandSuggestions extends StatelessWidget {
  const CommandSuggestions({
    super.key,
    required this.commands,
    required this.onPick,
  });

  final List<SlashCommand> commands;
  final ValueChanged<SlashCommand> onPick;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('command-suggestions'),
      constraints: const BoxConstraints(maxHeight: 260),
      margin: const EdgeInsets.fromLTRB(Tk.s12, 0, Tk.s12, Tk.s4),
      decoration: BoxDecoration(
        color: Tk.raised,
        borderRadius: BorderRadius.circular(Tk.radiusCard),
        border: Border.all(color: Tk.line),
      ),
      child: ListView.builder(
        shrinkWrap: true,
        reverse: true, // the best match sits next to the thumb
        padding: const EdgeInsets.symmetric(vertical: Tk.s4),
        itemCount: commands.length,
        itemBuilder: (context, i) {
          final c = commands[i];
          return InkWell(
            onTap: () => onPick(c),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: Tk.minTouch),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Tk.s16,
                  vertical: Tk.s8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            c.typed,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: Tk.fontMono,
                              fontSize: 13.5,
                              color: Tk.accent,
                            ),
                          ),
                        ),
                        const SizedBox(width: Tk.s8),
                        Text(
                          c.source,
                          style: const TextStyle(color: Tk.muted, fontSize: 11),
                        ),
                      ],
                    ),
                    if (c.description.isNotEmpty)
                      Text(
                        c.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Tk.muted, fontSize: 12.5),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
