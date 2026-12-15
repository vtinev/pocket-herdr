/// Which loopback address on the machine a preview connects to. Never a string from the
/// screen: only these two can be reached.
enum PreviewAddress {
  v4('127.0.0.1'),
  v6('::1');

  const PreviewAddress(this.host);

  /// The address as the machine's SSH server takes it.
  final String host;

  /// The address as pocketd writes it; null for anything else.
  static PreviewAddress? fromWire(Object? text) => switch (text) {
    '127.0.0.1' => v4,
    '::1' => v6,
    _ => null,
  };
}

/// One listening port on the machine, from `preview.ports`.
class PreviewPort {
  const PreviewPort({
    required this.port,
    required this.address,
    this.program,
    this.cwd,
  });

  /// Null for an entry the phone cannot use: a port outside 1–65535 or an address
  /// other than the two loopback ones.
  static PreviewPort? tryFromJson(Map<String, Object?> j) {
    final port = j['port'];
    final address = PreviewAddress.fromWire(j['address']);
    if (port is! int || port < 1 || port > 65535 || address == null) {
      return null;
    }
    return PreviewPort(
      port: port,
      address: address,
      program: j['program'] as String?,
      cwd: j['cwd'] as String?,
    );
  }

  final int port;
  final PreviewAddress address;

  /// The program listening (`node`), when pocketd could read it.
  final String? program;

  /// Its working folder, when pocketd could read it.
  final String? cwd;
}

/// A port typed by the person: decimal digits only, 1–65535; null otherwise.
int? parsePreviewPort(String text) {
  final t = text.trim();
  if (!RegExp(r'^[0-9]{1,5}$').hasMatch(t)) return null;
  final port = int.parse(t);
  return port >= 1 && port <= 65535 ? port : null;
}
