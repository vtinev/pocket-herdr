import 'dart:convert';

import '../models/machine_profile.dart';

/// What `pocketd backends` found on a machine: herdr-core, tmux, both or neither.
class BackendsFound {
  const BackendsFound({
    this.hcInstalled = false,
    this.hcRunning = false,
    this.tmuxInstalled = false,
    this.tmuxServer = false,
    this.tmuxVersion,
    this.ovcharLogout,
    this.ovcharLogoutReason,
  });

  /// Nothing found, also what output that cannot be read means.
  static const none = BackendsFound();

  /// Reads pocketd's one JSON line. Anything else is [none], never an error.
  factory BackendsFound.parse(String output) {
    final lines = output.trim().split('\n');
    final Object? json;
    try {
      json = jsonDecode(lines.last);
    } on FormatException {
      return none;
    }
    if (json is! Map<String, Object?>) return none;
    final hc = json['hc'];
    final tmux = json['tmux'];
    final ovchar = json['ovchar'];
    String? text(Object? part, String key) =>
        part is Map<String, Object?> && part[key] is String
        ? part[key]! as String
        : null;
    bool flag(Object? part, String key) =>
        part is Map<String, Object?> && part[key] == true;
    return BackendsFound(
      hcInstalled: flag(hc, 'installed'),
      hcRunning: flag(hc, 'running'),
      tmuxInstalled: flag(tmux, 'installed'),
      tmuxServer: flag(tmux, 'server'),
      tmuxVersion: text(tmux, 'version'),
      ovcharLogout: text(ovchar, 'logout'),
      ovcharLogoutReason: text(ovchar, 'logout_reason'),
    );
  }

  final bool hcInstalled;
  final bool hcRunning;
  final bool tmuxInstalled;

  /// A tmux server is running for this user (its panes can be listed now).
  final bool tmuxServer;

  /// `tmux -V` without the `tmux ` prefix, e.g. `3.5a`.
  final String? tmuxVersion;

  /// Whether a logout ends Ovchar's sessions there: `keeps`, `ends` or `unknown`;
  /// `null` from a pocketd before Ovchar.
  final String? ovcharLogout;

  /// Why, when it is not `keeps`: pocketd's own sentence.
  final String? ovcharLogoutReason;

  /// What to offer the person: what is installed, or `null` when nothing is.
  MachineBackend? get proposal => switch ((hcInstalled, tmuxInstalled)) {
    (true, true) => MachineBackend.both,
    (true, false) => MachineBackend.hc,
    (false, true) => MachineBackend.tmux,
    (false, false) => null,
  };

  @override
  bool operator ==(Object other) =>
      other is BackendsFound &&
      other.hcInstalled == hcInstalled &&
      other.hcRunning == hcRunning &&
      other.tmuxInstalled == tmuxInstalled &&
      other.tmuxServer == tmuxServer &&
      other.tmuxVersion == tmuxVersion;

  @override
  int get hashCode => Object.hash(
    hcInstalled,
    hcRunning,
    tmuxInstalled,
    tmuxServer,
    tmuxVersion,
  );

  @override
  String toString() =>
      'BackendsFound(hc: $hcInstalled/$hcRunning, tmux: $tmuxInstalled/$tmuxServer $tmuxVersion)';
}
