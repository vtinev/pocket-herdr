import 'dart:typed_data';

import '../models/machine_profile.dart';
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
  LinkSession._(this.peer, this.channel, this.hello);

  final JsonRpcPeer peer;
  final RemoteChannel channel;
  final Map<String, Object?> hello;

  /// Install pocketd if needed, check herdr-core is there, start `pocketd serve`, say hello.
  /// Every failure is a [LinkError] that names its cause.
  static Future<LinkSession> establish({
    required RemoteHost host,
    required Installer installer,
    required Future<Uint8List> Function(String assetName) loadAsset,
    required String version,
    String session = 'default',
    MachineBackend backend = MachineBackend.hc,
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
    // `hc` often lives in ~/.local/bin, which a non-interactive SSH command does not have on PATH.
    final hc = await host.run(
      r'command -v hc >/dev/null 2>&1 || [ -x "$HOME/.local/bin/hc" ] || [ -x "$HOME/.cargo/bin/hc" ]',
    );
    if (hc.exitCode != 0) {
      throw const LinkError(
        LinkFailure.hcMissing,
        'herdr-core (hc) is not installed',
      );
    }

    final channel = await host.exec(
      installer.serveCommand(version, session: session, backend: backend),
    );
    final peer = JsonRpcPeer(channel.lines, channel.write);
    try {
      final hello = await peer.call('hello', {'app_version': version});
      return LinkSession._(peer, channel, hello);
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
