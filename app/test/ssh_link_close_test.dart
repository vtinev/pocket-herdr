import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/models/machine_profile.dart';
import 'package:pocketdevdesk/data/services/link.dart';
import 'package:pocketdevdesk/data/services/ssh_link.dart';
import 'package:pocketdevdesk/data/wire/preview.dart';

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

/// Stands in for the SSH worker's preview side. Port 5173 opens on the phone's 15173 and
/// reports one connection; port 4000 fails as an unanswered port does; port 5999 opens and
/// then the link drops. Every `preview.close` is reported to the test.
Future<void> _previewWorker(List<Object?> init) async {
  final toMain = init[0]! as SendPort;
  final report = init[4]! as SendPort;
  final inbox = ReceivePort();
  toMain.send(['port', inbox.sendPort]);
  toMain.send(['ready']);
  inbox.listen((Object? m) {
    final msg = m! as List<Object?>;
    switch (msg[0]) {
      case 'preview.open':
        final id = msg[1]! as int;
        final port = msg[2]! as int;
        report.send('open $port ${msg[3]}');
        if (port == 4000) {
          toMain.send([
            'preview.failed',
            id,
            'Nothing answers on port 4000: Connection refused',
          ]);
          return;
        }
        toMain.send(['preview.opened', id, port + 10000]);
        toMain.send(['preview.activity', id]);
        if (port == 5999) toMain.send(['closed']);
      case 'preview.close':
        report.send('close');
        toMain.send(['preview.closed', msg[1]]);
      case 'close':
        inbox.close();
        Isolate.exit();
    }
  });
}

Future<(SshLink, ReceivePort)> _previewLink() async {
  final report = ReceivePort();
  final link = SshLink(
    version: '0.1.1',
    sumsText: '',
    loadAsset: (_) async => Uint8List(0),
    worker: _previewWorker,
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
  return (link, report);
}

/// A worker that never gets ready.
Future<void> _silentWorker(List<Object?> init) async {
  final toMain = init[0]! as SendPort;
  final inbox = ReceivePort();
  toMain.send(['port', inbox.sendPort]);
  inbox.listen((_) {});
}

void main() {
  test(
    'closing_while_connecting_fails_the_connect_instead_of_hanging',
    () async {
      final link = SshLink(
        version: '0.1.1',
        sumsText: '',
        loadAsset: (_) async => Uint8List(0),
        worker: _silentWorker,
      );
      final connecting = link.connect(
        const MachineProfile(
          id: 'm1',
          name: 'm',
          host: 'h',
          user: 'u',
          auth: PasswordAuth('p'),
        ),
      );
      final outcome = expectLater(
        connecting,
        throwsA(
          isA<LinkError>().having((e) => e.kind, 'kind', LinkFailure.closed),
        ),
      );
      await link.close();
      await outcome;
    },
  );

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

  group('preview', () {
    test('opens_in_the_worker_and_reports_connections', () async {
      final (link, report) = await _previewLink();
      final reports = StreamIterator(report);
      addTearDown(link.close);
      final lease = await link.openPreview(5173, PreviewAddress.v6);
      expect(await reports.moveNext(), isTrue);
      expect(reports.current, 'open 5173 v6');
      expect(lease.localPort, 15173);
      await lease.activity.first;
    });

    test('close_reaches_the_worker_and_ends_the_activity', () async {
      final (link, report) = await _previewLink();
      final reports = StreamIterator(report);
      addTearDown(link.close);
      final lease = await link.openPreview(5173, PreviewAddress.v4);
      final ended = lease.activity.toList();
      await lease.close();
      await ended;
      await reports.moveNext(); // open 5173 v4
      expect(await reports.moveNext(), isTrue);
      expect(reports.current, 'close');
      await lease.close(); // twice is fine
    });

    test('a_failed_open_says_what_happened', () async {
      final (link, _) = await _previewLink();
      addTearDown(link.close);
      await expectLater(
        link.openPreview(4000, PreviewAddress.v4),
        throwsA(
          isA<PreviewException>().having(
            (e) => e.message,
            'message',
            'Nothing answers on port 4000: Connection refused',
          ),
        ),
      );
    });

    test('a_bad_port_is_refused_without_asking_the_worker', () async {
      final (link, report) = await _previewLink();
      final reports = StreamIterator(report);
      addTearDown(link.close);
      for (final port in [0, 65536]) {
        await expectLater(
          link.openPreview(port, PreviewAddress.v4),
          throwsA(isA<PreviewException>()),
        );
      }
      // A good open after them is the first thing the worker hears about.
      await link.openPreview(5173, PreviewAddress.v4);
      expect(await reports.moveNext(), isTrue);
      expect(reports.current, 'open 5173 v4');
    });

    test('losing_the_link_ends_the_preview', () async {
      final (link, _) = await _previewLink();
      addTearDown(link.close);
      final lease = await link.openPreview(5999, PreviewAddress.v4);
      await lease.activity.toList(); // done: the link went away
    });

    test('closing_the_link_ends_the_preview', () async {
      final (link, _) = await _previewLink();
      final lease = await link.openPreview(5173, PreviewAddress.v4);
      final ended = lease.activity.toList();
      await link.close();
      await ended;
    });

    test('not_connected_is_a_link_error', () async {
      final link = SshLink(
        version: '0.1.1',
        sumsText: '',
        loadAsset: (_) async => Uint8List(0),
      );
      await expectLater(
        link.openPreview(5173, PreviewAddress.v4),
        throwsA(isA<LinkError>()),
      );
    });
  });
}
