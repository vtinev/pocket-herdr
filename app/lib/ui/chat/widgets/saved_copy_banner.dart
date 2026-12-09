import 'package:material_ui/material_ui.dart';

import '../../theme/tokens.dart';

/// Above a chat or a subagent thread whose live feed is not here: a saved copy is
/// never presented as live. [offlineReason] is null while the machine is only
/// connecting.
class SavedCopyBanner extends StatelessWidget {
  const SavedCopyBanner({super.key, required this.offlineReason});

  final String? offlineReason;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: Tk.raised,
    padding: const EdgeInsets.symmetric(horizontal: Tk.s16, vertical: Tk.s8),
    child: Text(
      offlineReason == null
          ? 'Connecting…'
          : 'Last seen from a saved copy · reconnecting',
      style: TextStyle(color: Tk.attention, fontSize: 13),
    ),
  );
}
