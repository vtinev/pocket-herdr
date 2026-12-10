import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:pocket_herdr/data/models/machine_profile.dart';
import 'package:pocket_herdr/data/services/link.dart';
import 'package:pocket_herdr/data/services/link_session.dart';

/// A [Link] the test scripts: results by method, notifications pushed by hand.
class FakeLink implements Link {
  final calls = <(String, Map<String, Object?>)>[];
  final Map<String, Object? Function(Map<String, Object?>)> handlers = {};
  final _notifications = StreamController<RpcNotification>.broadcast();

  bool get hasListeners => _notifications.hasListener;

  void notify(String method, Map<String, Object?> params) =>
      _notifications.add(RpcNotification(method, params));

  @override
  Future<Map<String, Object?>> call(
    String method,
    Map<String, Object?> params,
  ) async {
    calls.add((method, params));
    final handler = handlers[method];
    if (handler == null) throw StateError('no script for $method');
    // A handler may answer later (a Future), to hold a call in flight.
    final r = handler(params);
    final v = r is Future ? await r : r;
    return (v as Map<String, Object?>?) ?? <String, Object?>{};
  }

  @override
  Stream<RpcNotification> get notifications => _notifications.stream;

  @override
  Stream<LinkState> get states => const Stream.empty();

  @override
  Future<void> connect(MachineProfile profile) async {}

  @override
  String? get observedHostKey => null;

  @override
  String? get observedJumpHostKey => null;

  @override
  Future<void> close() async {}
}

/// A remote machine for [LinkSession]: scripted command output, and a pocketd that answers hello.
class FakeHost implements RemoteHost {
  FakeHost({
    this.uname = 'x86_64',
    this.installedSha,
    this.hasHc = true,
    this.helloReply,
  });

  String uname;
  String? installedSha;
  bool hasHc;

  /// What pocketd answers to `hello`: a JSON-RPC response body (`result` or `error`).
  Map<String, Object?>? helloReply;

  final commands = <String>[];
  final uploads = <(String, Uint8List)>[];
  late final FakeChannel channel = FakeChannel(this);

  @override
  Future<RemoteResult> run(String command) async {
    commands.add(command);
    if (command.startsWith('uname')) return RemoteResult('$uname\n', 0);
    if (command.contains('sha256sum')) {
      return RemoteResult(
        installedSha == null ? '' : '$installedSha\n',
        installedSha == null ? 1 : 0,
      );
    }
    if (command.contains('command -v hc')) {
      return hasHc
          ? const RemoteResult('/usr/bin/hc\n', 0)
          : const RemoteResult('', 1);
    }
    throw StateError('unexpected command: $command');
  }

  /// After an upload the installed binary has the sha of what was sent.
  String Function(Uint8List) shaOf = (bytes) => 'sha-of-${bytes.length}';

  @override
  Future<RemoteResult> upload(String command, Uint8List bytes) async {
    commands.add(command);
    uploads.add((command, bytes));
    installedSha = shaOf(bytes);
    return const RemoteResult('', 0);
  }

  @override
  Future<RemoteChannel> exec(String command) async {
    commands.add(command);
    return channel;
  }

  @override
  void close() {}
}

class FakeChannel implements RemoteChannel {
  FakeChannel(this.host);

  final FakeHost host;
  final _lines = StreamController<String>();
  final written = <Map<String, Object?>>[];

  @override
  Stream<String> get lines => _lines.stream;

  @override
  void write(String line) {
    final request = jsonDecode(line) as Map<String, Object?>;
    written.add(request);
    if (request['method'] == 'hello') {
      final reply =
          host.helloReply ??
          {
            'result': {
              'pocketd_version': '0.1.0',
              'hc_version': '0.1.23',
              'machine': 'm',
              'user': 'u',
            },
          };
      _lines.add(jsonEncode({'jsonrpc': '2.0', 'id': request['id'], ...reply}));
    }
  }

  @override
  Future<void> close() async => _lines.close();
}
