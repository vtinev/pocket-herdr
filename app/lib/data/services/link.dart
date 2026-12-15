import '../models/machine_profile.dart';
import '../wire/preview.dart';
import 'backends_found.dart';

enum LinkState { connecting, ready, attention, closed }

/// Why a link could not be made or kept. Each has a next step the person can take.
enum LinkFailure {
  unreachable,
  authFailed,
  hostKeyChanged,
  unsupportedArch,
  hcMissing,
  tmuxMissing,
  hcNotRunning,
  installFailed,
  versionMismatch,
  closed,
}

/// Failures where retrying the same thing cannot help: the person has to act.
const linkNeedsAttention = {
  LinkFailure.authFailed,
  LinkFailure.hostKeyChanged,
  LinkFailure.unsupportedArch,
  LinkFailure.hcMissing,
  LinkFailure.tmuxMissing,
  LinkFailure.versionMismatch,
  LinkFailure.installFailed,
};

class LinkError implements Exception {
  const LinkError(this.kind, [this.detail = ''])
    : presentedKey = null,
      jump = false;

  /// A pinned host key did not match: [presentedKey] is the key that was presented
  /// (`type:hex`), and [jump] is true when the jump host presented it.
  const LinkError.keyChanged(
    this.detail, {
    required this.presentedKey,
    required this.jump,
  }) : kind = LinkFailure.hostKeyChanged;

  final LinkFailure kind;
  final String detail;

  /// Only for [LinkFailure.hostKeyChanged]: the key presented instead of the pinned one.
  final String? presentedKey;

  /// Only for [LinkFailure.hostKeyChanged]: true when the jump host's key changed.
  final bool jump;

  @override
  String toString() =>
      'LinkError(${kind.name}${detail.isEmpty ? '' : ': $detail'})';
}

/// A JSON-RPC error answer from pocketd.
class RpcException implements Exception {
  const RpcException(this.code, this.message, [this.data]);

  final int code;
  final String message;
  final Map<String, Object?>? data;

  @override
  String toString() => 'RpcException($code: $message)';
}

class RpcNotification {
  const RpcNotification(this.method, this.params);

  final String method;
  final Map<String, Object?> params;
}

/// One live connection to one machine's pocketd.
abstract interface class Link {
  Future<void> connect(MachineProfile profile);

  Stream<LinkState> get states;

  Future<Map<String, Object?>> call(String method, Map<String, Object?> params);

  Stream<RpcNotification> get notifications;

  /// The host key seen on the last connect (`type:hex`), for the caller to remember.
  String? get observedHostKey;

  /// The jump host's key seen on the last connect, if it hopped through one.
  String? get observedJumpHostKey;

  /// What the last connect found on the machine (herdr-core, tmux), once it got that far,
  /// also when it then failed. `null` when it stopped before.
  BackendsFound? get found;

  /// pocketd's answer to `hello` on the last successful connect; `null` before one.
  Map<String, Object?>? get hello;

  Future<void> close();
}

/// A preview could not be opened. [message] says what failed, in words for the person.
class PreviewException implements Exception {
  const PreviewException(this.message);

  final String message;

  @override
  String toString() => 'PreviewException($message)';
}

/// Opens web previews: a port on the phone's `127.0.0.1` forwarded to a port on the machine.
abstract interface class PreviewTransport {
  /// Throws [PreviewException] (bad port, nothing answering, nowhere to listen) or
  /// [LinkError] (not connected).
  Future<PreviewLease> openPreview(int port, PreviewAddress address);
}

/// One open preview. [activity] fires once per browser connection and once a minute while
/// any connection is open; it is done when the preview has ended for any reason: [close],
/// an error, or the link going away.
class PreviewLease {
  PreviewLease({
    required this.localPort,
    required this.activity,
    required this._closer,
  });

  /// The port on the phone's `127.0.0.1` that the browser opens.
  final int localPort;

  final Stream<void> activity;

  final Future<void> Function() _closer;

  /// Stops the preview. Safe to call twice.
  Future<void> close() => _closer();
}
