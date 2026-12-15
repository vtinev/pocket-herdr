/// Which loopback address on the machine a preview connects to. Never a string from the
/// screen: only these two can be reached.
enum PreviewAddress {
  v4('127.0.0.1'),
  v6('::1');

  const PreviewAddress(this.host);

  /// The address as the machine's SSH server takes it.
  final String host;
}
