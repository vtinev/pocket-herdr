import 'package:material_ui/material_ui.dart';

import '../../data/wire/mods.dart';
import '../theme/tokens.dart';
import 'mod_icon.dart';
import 'blocks.dart';
import 'mod_page.dart';
import 'mods_controller.dart';

/// The enabled mods' one-line summaries on the home screen; a tap opens the mod.
/// Nothing at all when there are none.
class HomeStrips extends StatelessWidget {
  const HomeStrips({super.key, required this.controller});

  final ModsController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final strips = controller.strips;
      if (strips.isEmpty) return const SizedBox.shrink();
      final machines = strips.map((s) => s.machineId).toSet().length;
      return Padding(
        padding: const EdgeInsets.fromLTRB(Tk.s8, 0, Tk.s8, Tk.s4),
        child: Column(
          children: [
            for (final s in strips)
              InkWell(
                borderRadius: BorderRadius.circular(Tk.radiusChip),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ModPage(
                      mods: controller.backend,
                      machineId: s.machineId,
                      machineName: s.machineName,
                      mod: s.mod,
                      options: controller.options(s.machineId, s.mod.name),
                    ),
                  ),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 40),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Tk.s8),
                    child: Row(
                      children: [
                        Icon(
                          modIcon(s.mod.icon),
                          size: 16,
                          color: _quiet(s.strip.tone),
                        ),
                        const SizedBox(width: Tk.s8),
                        Expanded(
                          child: Text(
                            s.strip.text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: _quiet(s.strip.tone),
                            ),
                          ),
                        ),
                        if (machines > 1)
                          Text(
                            s.machineName,
                            style: TextStyle(fontSize: 12, color: Tk.muted),
                          ),
                        Icon(Icons.chevron_right, size: 18, color: Tk.muted),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// At rest a fine strip is plain text: only what needs the person is loud.
Color _quiet(ModTone t) => t == ModTone.ok ? Tk.textSoft : toneColor(t);
