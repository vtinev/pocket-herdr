import '../models/machine_profile.dart';

/// What to do about pocketd on a machine.
class InstallStep {
  const InstallStep.upToDate() : this._(_Kind.upToDate, null);
  const InstallStep.upload(String assetName) : this._(_Kind.upload, assetName);
  const InstallStep.unsupported() : this._(_Kind.unsupported, null);
  const InstallStep._(this._kind, this.assetName);

  final _Kind _kind;

  /// The bundled binary to send, for an upload.
  final String? assetName;

  bool get isUpToDate => _kind == _Kind.upToDate;
  bool get isUpload => _kind == _Kind.upload;
  bool get isUnsupported => _kind == _Kind.unsupported;

  @override
  bool operator ==(Object other) =>
      other is InstallStep &&
      other._kind == _kind &&
      other.assetName == assetName;

  @override
  int get hashCode => Object.hash(_kind, assetName);

  @override
  String toString() =>
      'InstallStep($_kind${assetName == null ? '' : ' $assetName'})';
}

enum _Kind { upToDate, upload, unsupported }

/// Decides whether pocketd must be sent to a machine, and builds the only shell commands
/// the app runs there. A version is the one value that reaches a command, and it must be
/// plain `x.y.z`: nothing else is ever put inside the quotes.
class Installer {
  Installer({required this.sums});

  /// asset name -> sha256 hex, from the bundled `SHA256SUMS`.
  final Map<String, String> sums;

  static final _semver = RegExp(r'^\d+\.\d+\.\d+$');
  static const _dir = r'$HOME/.pocketdevdesk/bin';

  static Map<String, String> parseSums(String text) => {
    for (final line in text.split('\n'))
      if (line.trim().isNotEmpty)
        line.trim().split(RegExp(r'\s+')).last.replaceFirst('*', ''): line
            .trim()
            .split(RegExp(r'\s+'))
            .first,
  };

  static String _checked(String version) {
    if (!_semver.hasMatch(version)) {
      throw ArgumentError.value(version, 'version', 'must look like 1.2.3');
    }
    return version;
  }

  InstallStep plan({
    required String unameM,
    required String? remoteSha,
    required String version,
  }) {
    _checked(version);
    final asset = switch (unameM.trim()) {
      'x86_64' || 'amd64' => 'pocketd-x86_64-linux',
      'aarch64' || 'arm64' => 'pocketd-aarch64-linux',
      _ => null,
    };
    if (asset == null) return const InstallStep.unsupported();
    final want = sums[asset];
    if (want != null &&
        remoteSha != null &&
        remoteSha.trim().toLowerCase() == want.toLowerCase()) {
      return const InstallStep.upToDate();
    }
    return InstallStep.upload(asset);
  }

  /// Reads the installed binary from stdin and puts it in place atomically.
  String uploadCommand(String version) {
    final v = _checked(version);
    return 'sh -c \'mkdir -p "$_dir" && cat > "$_dir/pocketd-$v.tmp" && chmod 700 "$_dir/pocketd-$v.tmp" && mv "$_dir/pocketd-$v.tmp" "$_dir/pocketd-$v"\'';
  }

  /// Prints the sha256 of the installed binary, or nothing when there is none.
  String shaCommand(String version) =>
      'sha256sum "$_dir/pocketd-${_checked(version)}" 2>/dev/null | cut -d" " -f1';

  static final _sessionName = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  static String _sessionFlag(String session) {
    if (!_sessionName.hasMatch(session)) {
      throw ArgumentError.value(
        session,
        'session',
        'letters, digits, - and _ only',
      );
    }
    return session == 'default' ? '' : ' --session $session';
  }

  /// Starts the helper. A herdr-core session other than `default` is named with
  /// `--session`; like the version, it is validated before it can reach the command.
  /// The backend is one of four literal flags, never text from the person.
  String serveCommand(
    String version, {
    String session = 'default',
    MachineBackend backend = MachineBackend.hc,
  }) {
    final flags = _sessionFlag(session);
    final backendFlag = switch (backend) {
      MachineBackend.hc => '',
      MachineBackend.tmux => ' --backend tmux',
      MachineBackend.both => ' --backend both',
      MachineBackend.ovchar => ' --backend ovchar',
    };
    return 'exec "$_dir/pocketd-${_checked(version)}" serve$flags$backendFlag';
  }

  /// Prints one JSON line saying whether herdr-core and tmux are there. Changes nothing.
  String backendsCommand(String version, {String session = 'default'}) {
    final flags = _sessionFlag(session);
    return 'exec "$_dir/pocketd-${_checked(version)}" backends$flags';
  }
}
