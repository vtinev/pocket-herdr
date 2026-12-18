import 'package:material_ui/material_ui.dart';

import '../../data/models/machine_profile.dart';
import '../theme/tokens.dart';

/// Where a machine's agents come from, as the form's choice and the machines list both
/// show it: one source, one icon and one name, so the two never drift.
extension BackendLook on MachineBackend {
  String get label => switch (this) {
    MachineBackend.hc => 'herdr-core',
    MachineBackend.tmux => 'tmux',
    MachineBackend.both => 'Both',
    MachineBackend.ovchar => 'Ovchar',
  };

  /// One line under the name in the form's choice.
  String get blurb => switch (this) {
    MachineBackend.hc => 'Agents herdr-core runs',
    MachineBackend.tmux => 'Agents in your tmux panes',
    MachineBackend.both => 'herdr-core and tmux together',
    MachineBackend.ovchar => 'Sessions PocketDevDesk keeps itself',
  };

  /// Ovchar is new: marked so until the owner says it is done.
  bool get experimental => this == MachineBackend.ovchar;
}

/// The source's icon: Both is herdr-core's and tmux's side by side.
class BackendIcon extends StatelessWidget {
  const BackendIcon(this.backend, {super.key, this.size = 22});

  final MachineBackend backend;
  final double size;

  static IconData _one(MachineBackend b) => switch (b) {
    MachineBackend.hc => Icons.hub_outlined,
    MachineBackend.tmux => Icons.view_quilt_outlined,
    MachineBackend.ovchar => Icons.cottage_outlined,
    MachineBackend.both => Icons.hub_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final color = Tk.textSoft;
    if (backend != MachineBackend.both) {
      return Icon(_one(backend), size: size, color: color);
    }
    final small = size * 0.72;
    return SizedBox(
      width: size * 1.4,
      height: size,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            child: Icon(_one(MachineBackend.hc), size: small, color: color),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: Icon(_one(MachineBackend.tmux), size: small, color: color),
          ),
        ],
      ),
    );
  }
}
