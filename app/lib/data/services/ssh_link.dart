import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;

import '../models/machine_profile.dart';
import '../wire/preview.dart';
import 'backends_found.dart';
import 'installer.dart';
import 'keep_alive.dart';
import 'link.dart';
import 'link_session.dart';
import 'preview_tunnel.dart';

/// A [RemoteHost] over a dartssh2 connection.
class DartSshHost implements RemoteHost {
  DartSshHost(this.client);

  final SSHClient client;

  @override
  Future<RemoteResult> run(String command) async {
    final r = await client.runWithResult(command);
    return RemoteResult(
      utf8.decode(r.stdout, allowMalformed: true),
      r.exitCode ?? -1,
    );
  }

  @override
  Future<RemoteResult> upload(String command, Uint8List bytes) async {
    final session = await client.execute(command);
    session.stdin.add(bytes);
    await session.stdin.close();
    final out = await session.stdout
        .cast<List<int>>()
        .transform(utf8.decoder)
        .join();
    await session.done;
    return RemoteResult(out, session.exitCode ?? -1);
  }

  @override
  Future<RemoteChannel> exec(String command) async =>
      _SshChannel(await client.execute(command));

  @override
  void close() => client.close();
}

class _SshChannel implements RemoteChannel {
  _SshChannel(this._session);

  final SSHSession _session;

  @override
  late final Stream<String> lines = _session.stdout
      .cast<List<int>>()
      .transform(utf8.decoder)
      .transform(const LineSplitter());

  @override
  void write(String line) => _session.stdin.add(utf8.encode('$line\n'));

  @override
  Future<void> close() async => _session.close();
}

/// One machine over SSH. Everything slow (the network, crypto, the JSON from pocketd)
/// runs in its own isolate so the UI thread never waits for it.
class SshLink implements Link, PreviewTransport {
  SshLink({
    required this.version,
    required this.sumsText,
    required this.loadAsset,
    @visibleForTesting this.worker = _worker,
    @visibleForTesting this.workerExtra,
  });

  /// A link that installs the pocketd bundled in the APK.
  static Future<SshLink> fromBundle(String version) async => SshLink(
    version: version,
    sumsText: await rootBundle.loadString('assets/pocketd/SHA256SUMS'),
    loadAsset: (name) async =>
        (await rootBundle.load('assets/pocketd/$name')).buffer.asUint8List(),
  );

  final String version;
  final String sumsText;
  final Future<Uint8List> Function(String assetName) loadAsset;

  /// The isolate's entry point: the SSH worker, or a test's stand-in.
  final Future<void> Function(List<Object?> init) worker;

  /// Passed to a test's worker as the fifth item of its init list.
  final Object? workerExtra;

  final _states = StreamController<LinkState>.broadcast();
  final _notifications = StreamController<RpcNotification>.broadcast();
  final _calls = <int, Completer<Map<String, Object?>>>{};
  int _nextCall = 1;
  final _previewOpens = <int, Completer<PreviewLease>>{};
  final _previews = <int, StreamController<void>>{};
  Isolate? _isolate;
  Completer<void>? _ready;
  int _epoch = 0; // bumped by every close, so a connect can tell it was closed
  ReceivePort? _inbox;
  SendPort? _toWorker;
  String? _hostKey;
  String? _jumpHostKey;
  BackendsFound? _found;
  Map<String, Object?>? _hello;

  @override
  Stream<LinkState> get states => _states.stream;

  @override
  Stream<RpcNotification> get notifications => _notifications.stream;

  @override
  String? get observedHostKey => _hostKey;

  @override
  String? get observedJumpHostKey => _jumpHostKey;

  @override
  BackendsFound? get found => _found;

  @override
  Map<String, Object?>? get hello => _hello;

  @override
  Future<void> connect(MachineProfile profile) async {
    final closing = close();
    final epoch = _epoch;
    await closing;
    if (_epoch != epoch) {
      throw const LinkError(LinkFailure.closed, 'the connection closed');
    }
    _found = null;
    _hello = null;
    _states.add(LinkState.connecting);
    final inbox = ReceivePort();
    _inbox = inbox;
    final ready = Completer<void>();
    _ready = ready;
    inbox.listen((Object? m) {
      final msg = m! as List<Object?>;
      switch (msg[0]) {
        case 'port':
          _toWorker = msg[1]! as SendPort;
        case 'hostkey':
          _hostKey = msg[1] as String?;
          _jumpHostKey = msg[2] as String?;
        case 'found':
          _found = msg[1] as BackendsFound?;
        case 'hello':
          _hello = (msg[1]! as Map).cast<String, Object?>();
        case 'ready':
          _states.add(LinkState.ready);
          ready.complete();
        case 'failed':
          final kind = LinkFailure.values.byName(msg[1]! as String);
          _states.add(
            linkNeedsAttention.contains(kind)
                ? LinkState.attention
                : LinkState.closed,
          );
          if (!ready.isCompleted) {
            final detail = msg[2]! as String;
            ready.completeError(
              kind == LinkFailure.hostKeyChanged
                  ? LinkError.keyChanged(
                      detail,
                      presentedKey: msg[3] as String?,
                      jump: msg[4] == true,
                    )
                  : LinkError(kind, detail),
            );
          }
        case 'asset':
          final name = msg[1]! as String;
          loadAsset(name).then(
            (bytes) => _toWorker?.send([
              'asset',
              name,
              TransferableTypedData.fromList([bytes]),
            ]),
            // The worker waits for it: it must hear of a failure too.
            onError: (Object e) =>
                _toWorker?.send(['asset.failed', name, '$e']),
          );
        case 'result':
          _calls.remove(msg[1])?.complete(msg[2]! as Map<String, Object?>);
        case 'error':
          final data = msg[4] as Map<String, Object?>?;
          final link = data?['link'] as String?;
          _calls
              .remove(msg[1])
              ?.completeError(
                link != null
                    ? LinkError(
                        LinkFailure.values.byName(link),
                        msg[3]! as String,
                      )
                    : RpcException(msg[2]! as int, msg[3]! as String, data),
              );
        case 'notify':
          _notifications.add(
            RpcNotification(
              msg[1]! as String,
              (msg[2]! as Map).cast<String, Object?>(),
            ),
          );
        case 'closed':
          _failPending();
          _states.add(LinkState.closed);
        case 'preview.opened':
          final id = msg[1]! as int;
          final opening = _previewOpens.remove(id);
          if (opening == null) {
            // Nobody waits for it any more: close it on the machine side too.
            _toWorker?.send(['preview.close', id]);
            return;
          }
          final activity = StreamController<void>.broadcast();
          _previews[id] = activity;
          opening.complete(
            PreviewLease(
              localPort: msg[2]! as int,
              activity: activity.stream,
              closer: () => _closePreview(id),
            ),
          );
        case 'preview.failed':
          _previewOpens
              .remove(msg[1])
              ?.completeError(PreviewException(msg[2]! as String));
        case 'preview.activity':
          _previews[msg[1]]?.add(null);
        case 'preview.closed':
          _previews.remove(msg[1])?.close();
      }
    });
    final spawned = await Isolate.spawn(worker, <Object?>[
      inbox.sendPort,
      jsonEncode(profile.toJson()),
      version,
      sumsText,
      workerExtra,
    ]);
    if (_epoch != epoch) {
      // Closed while spawning: nothing else knows this isolate, so it dies here.
      spawned.kill(priority: Isolate.immediate);
    } else {
      _isolate = spawned;
    }
    return ready.future;
  }

  @override
  Future<Map<String, Object?>> call(
    String method,
    Map<String, Object?> params,
  ) {
    final to = _toWorker;
    if (to == null) {
      return Future.error(const LinkError(LinkFailure.closed, 'not connected'));
    }
    final id = _nextCall++;
    final completer = Completer<Map<String, Object?>>();
    _calls[id] = completer;
    to.send(['call', id, method, params]);
    return completer.future;
  }

  @override
  Future<PreviewLease> openPreview(int port, PreviewAddress address) {
    if (port < 1 || port > 65535) {
      return Future.error(
        PreviewException('Port $port is not between 1 and 65535.'),
      );
    }
    final to = _toWorker;
    if (to == null) {
      return Future.error(const LinkError(LinkFailure.closed, 'not connected'));
    }
    final id = _nextCall++;
    final opening = Completer<PreviewLease>();
    _previewOpens[id] = opening;
    to.send(['preview.open', id, port, address.name]);
    return opening.future;
  }

  Future<void> _closePreview(int id) async {
    final activity = _previews.remove(id);
    if (activity == null) return;
    _toWorker?.send(['preview.close', id]);
    await activity.close();
  }

  void _failPending() {
    for (final opening in _previewOpens.values) {
      opening.completeError(
        const LinkError(LinkFailure.closed, 'the connection closed'),
      );
    }
    _previewOpens.clear();
    for (final activity in _previews.values) {
      activity.close();
    }
    _previews.clear();
    for (final c in _calls.values) {
      c.completeError(
        const LinkError(LinkFailure.closed, 'the connection closed'),
      );
    }
    _calls.clear();
  }

  /// How long a closing worker gets to shut its SSH connection down before it is killed.
  static const closeGrace = Duration(seconds: 2);

  @override
  Future<void> close() async {
    _epoch++;
    final ready = _ready;
    _ready = null;
    if (ready != null && !ready.isCompleted) {
      ready.completeError(
        const LinkError(LinkFailure.closed, 'the connection closed'),
      );
    }
    final to = _toWorker;
    final isolate = _isolate;
    _toWorker = null;
    _isolate = null;
    if (to != null && isolate != null) {
      // The worker closes SSH and exits by itself. Killed at once, it never got to: the
      // connection stayed open on the machine, pocketd and all, until TCP gave up on it
      // (about two hours), and every reconnect left one more behind.
      final exited = ReceivePort();
      final kill = Timer(closeGrace, () {
        isolate.kill(priority: Isolate.immediate);
        exited.close();
      });
      isolate.addOnExitListener(exited.sendPort);
      exited.first.then((_) {
        kill.cancel();
        exited.close();
      }, onError: (Object _) {});
      to.send(['close']);
    } else {
      isolate?.kill();
    }
    _inbox?.close();
    _inbox = null;
    _failPending();
  }
}

/// The key pairs in a PEM, or an [LinkFailure.authFailed] that says what is wrong with it:
/// a wrong passphrase is the person's to fix, not something to retry.
@visibleForTesting
List<SSHKeyPair> parseIdentities(String pem, String? passphrase) {
  try {
    return SSHKeyPair.fromPem(pem, passphrase);
  } on SSHKeyDecryptError {
    throw const LinkError(
      LinkFailure.authFailed,
      'the key passphrase is wrong',
    );
  } on SSHKeyDecodeError catch (e) {
    throw LinkError(
      LinkFailure.authFailed,
      'the key cannot be read: ${e.message}',
    );
  } on UnsupportedError catch (e) {
    throw LinkError(
      LinkFailure.authFailed,
      'the key cannot be read: ${e.message}',
    );
  }
}

String _hex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// The isolate entry point: SSH, install, pocketd, and the JSON, off the UI thread.
Future<void> _worker(List<Object?> init) async {
  final toMain = init[0]! as SendPort;
  final profile = MachineProfile.fromJson(
    (jsonDecode(init[1]! as String) as Map).cast<String, Object?>(),
  );
  final version = init[2]! as String;
  final installer = Installer(sums: Installer.parseSums(init[3]! as String));
  final inbox = ReceivePort();
  toMain.send(['port', inbox.sendPort]);

  final assets = <String, Completer<Uint8List>>{};
  LinkSession? session;
  SSHClient? client;

  /// The jump host's connection, when the machine is reached through one.
  SSHClient? jumpClient;
  final tunnels = <int, PreviewTunnel>{};
  void closeTunnels() {
    for (final t in tunnels.values.toList()) {
      t.close();
    }
    tunnels.clear();
  }

  inbox.listen((Object? m) {
    final msg = m! as List<Object?>;
    switch (msg[0]) {
      case 'asset':
        assets
            .remove(msg[1])
            ?.complete(
              (msg[2]! as TransferableTypedData).materialize().asUint8List(),
            );
      case 'asset.failed':
        assets
            .remove(msg[1])
            ?.completeError(
              StateError("the app's ${msg[1]} could not be read: ${msg[2]}"),
            );
      case 'call':
        final id = msg[1]! as int;
        final peer = session?.peer;
        if (peer == null) {
          toMain.send([
            'error',
            id,
            0,
            'not connected',
            {'link': 'closed'},
          ]);
          return;
        }
        peer
            .call(msg[2]! as String, (msg[3]! as Map).cast<String, Object?>())
            .then(
              (r) => toMain.send(['result', id, r]),
              onError: (Object e) {
                if (e is RpcException) {
                  toMain.send(['error', id, e.code, e.message, e.data]);
                } else if (e is LinkError) {
                  toMain.send([
                    'error',
                    id,
                    0,
                    e.detail,
                    {'link': e.kind.name},
                  ]);
                } else {
                  toMain.send([
                    'error',
                    id,
                    0,
                    '$e',
                    {'link': 'closed'},
                  ]);
                }
              },
            );
      case 'preview.open':
        final id = msg[1]! as int;
        final target = client;
        if (target == null || session == null) {
          toMain.send(['preview.failed', id, 'Not connected to the machine.']);
          return;
        }
        PreviewTunnel.open(
          port: msg[2]! as int,
          address: PreviewAddress.values.byName(msg[3]! as String),
          // The final machine's client: through a jump host too, the port is the machine's.
          dial: (host, port) => target.forwardLocal(host, port),
        ).then(
          (t) {
            tunnels[id] = t;
            t.activity.listen(
              (_) => toMain.send(['preview.activity', id]),
              onDone: () {
                tunnels.remove(id);
                toMain.send(['preview.closed', id]);
              },
            );
            toMain.send(['preview.opened', id, t.localPort]);
          },
          onError: (Object e) => toMain.send([
            'preview.failed',
            id,
            e is PreviewException ? e.message : '$e',
          ]),
        );
      case 'preview.close':
        tunnels.remove(msg[1])?.close();
      case 'close':
        closeTunnels();
        inbox.close();
        unawaited(() async {
          client?.close();
          try {
            await client?.done;
          } on Object {
            // Closed with an error is closed.
          }
          jumpClient?.close();
          try {
            await jumpClient?.done;
          } on Object {
            // Closed with an error is closed.
          }
          Isolate.exit();
        }());
    }
  });

  // Both keys are trusted on first use and checked before any sign-in after that: a
  // jump host carries the same password, so an unchecked one could take it.
  String? seenKey;
  String? seenJumpKey;
  String? keyMismatch; // who presented a different key
  FutureOr<bool> verify(String type, Uint8List fingerprint) {
    seenKey = '$type:${_hex(fingerprint)}';
    if (profile.hostKey == null || profile.hostKey == seenKey) return true;
    keyMismatch = 'the machine';
    return false;
  }

  FutureOr<bool> verifyJump(String type, Uint8List fingerprint) {
    seenJumpKey = '$type:${_hex(fingerprint)}';
    final pinned = profile.jumpHostKey;
    if (pinned == null || pinned == seenJumpKey) return true;
    keyMismatch = 'the jump host';
    return false;
  }

  Future<SSHClient> open(
    SSHSocket socket,
    String user, {
    required SSHHostkeyVerifyHandler verifyKey,
  }) async {
    final auth = profile.auth;
    final List<SSHKeyPair>? identities;
    try {
      identities = auth is KeyAuth
          ? parseIdentities(auth.privateKeyPem, auth.passphrase)
          : null;
    } on LinkError {
      await socket.close();
      rethrow;
    }
    final c = SSHClient(
      socket,
      username: user,
      identities: identities,
      onPasswordRequest: auth is PasswordAuth ? () => auth.password : null,
      onVerifyHostKey: verifyKey,
      // Our own keepalive below: dartssh2's ping waits for its reply forever.
      keepAliveInterval: null,
    );
    try {
      await c.authenticated;
    } on SSHAuthFailError catch (e) {
      c.close();
      throw LinkError(LinkFailure.authFailed, e.message);
    } catch (e) {
      c.close();
      final jump = keyMismatch == 'the jump host';
      throw keyMismatch != null
          ? LinkError.keyChanged(
              '$keyMismatch presented a different host key',
              presentedKey: jump ? seenJumpKey : seenKey,
              jump: jump,
            )
          : LinkError(LinkFailure.unreachable, '$e');
    }
    return c;
  }

  try {
    Future<SSHSocket> dial(String host, int port) async {
      try {
        return await SSHSocket.connect(
          host,
          port,
          timeout: const Duration(seconds: 15),
        );
      } on Object catch (e) {
        throw LinkError(LinkFailure.unreachable, '$host:$port: $e');
      }
    }

    SSHSocket socket;
    final jump = profile.jumpHost;
    if (jump == null) {
      socket = await dial(profile.host, profile.port);
    } else {
      // `[user@]host[:port]`.
      final userAndHost = jump.contains('@')
          ? jump.split('@')
          : [profile.user, jump];
      final hostAndPort = userAndHost[1].split(':');
      final jumpPort = hostAndPort.length > 1
          ? int.tryParse(hostAndPort[1]) ?? 22
          : 22;
      final viaJump = jumpClient = await open(
        await dial(hostAndPort[0], jumpPort),
        userAndHost[0],
        verifyKey: verifyJump,
      );
      socket = await viaJump.forwardLocal(profile.host, profile.port);
    }
    client = await open(socket, profile.user, verifyKey: verify);
    final target = client;
    final stopKeepAlive = keepAlive(target.ping, () {
      toMain.send(['closed']);
      target.close();
    });
    void ended() {
      stopKeepAlive();
      closeTunnels();
      // The machine's connection ran through the jump host's: that one goes too.
      jumpClient?.close();
      toMain.send(['closed']);
    }

    client.done.then((_) => ended(), onError: (Object _) => ended());
    session = await LinkSession.establish(
      host: DartSshHost(client),
      installer: installer,
      loadAsset: (name) {
        final c = assets[name] = Completer<Uint8List>();
        toMain.send(['asset', name]);
        return c.future;
      },
      version: version,
      session: profile.hcSession,
      backend: profile.backend,
      onFound: (found) => toMain.send(['found', found]),
    );
    session.peer.notifications.listen(
      (n) => toMain.send([
        'notify',
        n.method,
        // Screen bytes arrive as base64: decode them here, not on the UI isolate.
        if (n.method == 'screen.data' && n.params['b64'] is String)
          {...n.params, 'bytes': base64Decode(n.params['b64']! as String)}
            ..remove('b64')
        else
          n.params,
      ]),
    );
    session.peer.closed.then((_) => toMain.send(['closed']));
    toMain.send(['hello', session.hello]);
    toMain.send(['hostkey', seenKey, seenJumpKey]);
    toMain.send(['ready']);
  } on LinkError catch (e) {
    toMain.send(['failed', e.kind.name, e.detail, e.presentedKey, e.jump]);
    client?.close();
    jumpClient?.close();
  } on Object catch (e) {
    toMain.send(['failed', LinkFailure.unreachable.name, '$e', null, false]);
    client?.close();
    jumpClient?.close();
  }
}
