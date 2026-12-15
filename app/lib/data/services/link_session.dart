import 'dart:typed_data';

import '../models/machine_profile.dart';
import 'backends_found.dart';
import 'installer.dart';
import 'jsonrpc_peer.dart';
import 'link.dart';

class RemoteResult {
  const RemoteResult(this.stdout, this.exitCode);

  final String stdout;
  final int exitCode;
}

/// A started command on the machine: lines from its stdout, lines to its stdin.
abstract interface class RemoteChannel {
  Stream<String> get lines;
  void write(String line);
  Future<void> close();
}

/// What the link needs from an SSH connection. Faked in tests, dartssh2 in the app.
abstract interface class RemoteHost {
  Future<RemoteResult> run(String command);

  /// Run `command` with `bytes` on its stdin and wait for it to finish.
  Future<RemoteResult> upload(String command, Uint8List bytes);

  Future<RemoteChannel> exec(String command);

  void close();
}

/// A machine with a working pocketd on the other end, after hello.
class LinkSession {
  LinkSession._(this.peer, this.channel, this.hello, this.found);

  final JsonRpcPeer peer;
  final RemoteChannel channel;
  final Map<String, Object?> hello;

  /// What `pocketd backends` found on the machine before `serve` started.
  final BackendsFound found;

  /// Install pocketd if needed, check the chosen [backend] is there, start
  /// `pocketd serve`, say hello. [onFound] hears what was found as soon as it is known,
  /// also when the link then fails. Every failure is a [LinkError] that names its cause.
  static Future<LinkSession> establish({
    required RemoteHost host,
    required Installer installer,
    required Future<Uint8List> Function(String assetName) loadAsset,
    required String version,
    String session = 'default',
    MachineBackend backend = MachineBackend.hc,
    void Function(BackendsFound found)? onFound,
  }) async {
    final uname = (await host.run('uname -m')).stdout.trim();
    final installed = (await host.run(installer.shaCommand(version))).stdout
        .trim();
    final step = installer.plan(
      unameM: uname,
      remoteSha: installed.isEmpty ? null : installed,
      version: version,
    );
    if (step.isUnsupported) {
      throw LinkError(
        LinkFailure.unsupportedArch,
        'this machine reports "$uname"',
      );
    }
    if (step.isUpload) {
      final asset = step.assetName!;
      final sent = await host.upload(
        installer.uploadCommand(version),
        await loadAsset(asset),
      );
      if (sent.exitCode != 0) {
        throw LinkError(
          LinkFailure.installFailed,
          'the upload ended with status ${sent.exitCode}',
        );
      }
      // The binary is run only after it is proven to be the one that was sent.
      final after = (await host.run(installer.shaCommand(version))).stdout
          .trim()
          .toLowerCase();
      if (after != installer.sums[asset]?.toLowerCase()) {
        throw const LinkError(
          LinkFailure.installFailed,
          'the uploaded file does not match',
        );
      }
    }
    final detected = await host.run(
      installer.backendsCommand(version, session: session),
    );
    final found = detected.exitCode == 0
        ? BackendsFound.parse(detected.stdout)
        : BackendsFound.none;
    onFound?.call(found);
    switch (backend) {
      case MachineBackend.hc when !found.hcInstalled:
        throw const LinkError(
          LinkFailure.hcMissing,
          'herdr-core (hc) is not installed',
        );
      case MachineBackend.tmux when !found.tmuxInstalled:
        throw const LinkError(LinkFailure.tmuxMissing, 'tmux is not installed');
      case MachineBackend.both when !found.hcInstalled && !found.tmuxInstalled:
        throw const LinkError(
          LinkFailure.hcMissing,
          'neither herdr-core (hc) nor tmux is installed',
        );
      default:
    }

    final channel = await host.exec(
      installer.serveCommand(version, session: session, backend: backend),
    );
    final peer = JsonRpcPeer(channel.lines, channel.write);
    try {
      final hello = await peer.call('hello', {'app_version': version});
      return LinkSession._(peer, channel, hello, found);
    } on RpcException catch (e) {
      await peer.close();
      throw switch (e.code) {
        -32010 => LinkError(
          LinkFailure.versionMismatch,
          'the app is $version, the machine runs ${e.data?['pocketd_version']}',
        ),
        -32030 => LinkError(
          LinkFailure.hcNotRunning,
          'no herdr-core socket at ${e.data?['socket']}',
        ),
        _ => LinkError(LinkFailure.closed, e.message),
      };
    } on LinkError {
      await peer.close();
      rethrow;
    }
  }
}
