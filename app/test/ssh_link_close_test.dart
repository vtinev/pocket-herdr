import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_herdr/data/models/machine_profile.dart';
import 'package:pocket_herdr/data/services/ssh_link.dart';

/// Stands in for the SSH worker: ready at once; on `close` it reports that it got to
/// shut its connection down (which takes another event-loop turn), then exits.
Future<void> _fakeWorker(List<Object?> init) async {
  final toMain = init[0]! as SendPort;
  final report = init[4]! as SendPort;
  final inbox = ReceivePort();
  toMain.send(['port', inbox.sendPort]);
  toMain.send(['ready']);
  inbox.listen((Object? m) async {
    if ((m! as List<Object?>)[0] == 'close') {
      // Shutting SSH down sends a disconnect and closes the socket: it takes at least
      // one more turn of the event loop, as here.
      await Future<void>.delayed(Duration.zero);
      report.send('closed cleanly');
      inbox.close();
      Isolate.exit();
    }
  });
}

void main() {
  test('closing_lets_the_worker_shut_its_connection_down', () async {
    final report = ReceivePort();
    final link = SshLink(
      version: '0.1.1',
      sumsText: '',
      loadAsset: (_) async => Uint8List(0),
      worker: _fakeWorker,
      workerExtra: report.sendPort,
    );
    await link.connect(
      const MachineProfile(
        id: 'm1',
        name: 'm',
        host: 'h',
        user: 'u',
        auth: PasswordAuth('p'),
      ),
    );
    await link.close();
    // An SSH connection killed mid-way stays open on the machine, pocketd and all,
    // until TCP gives up on it (about two hours).
    expect(await report.first, 'closed cleanly');
  }, timeout: const Timeout(Duration(seconds: 10)));
}
