import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/services/update_check.dart';
import 'package:pocketdevdesk/data/services/update_installer.dart';

// Its own file: widget tests replace HttpClient with one that always answers 400.
void main() {
  group('download_verified', () {
    late HttpServer server;
    late Directory dir;
    final apk = utf8.encode('not really an apk' * 1000);
    var sum = sha256.convert(apk).toString();

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('upd');
      sum = sha256.convert(apk).toString();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) {
        if (req.uri.path == '/SHA256SUMS') {
          req.response.write('$sum  pocketdevdesk-0.5.0.apk\nabc  pocketd\n');
        } else {
          req.response.contentLength = apk.length;
          req.response.add(apk);
        }
        req.response.close();
      });
    });
    tearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    Uri at(String p) => Uri.parse('http://127.0.0.1:${server.port}/$p');

    test('keeps_a_matching_apk', () async {
      final seen = <double>[];
      final path = await downloadVerified(
        at('pocketdevdesk-0.5.0.apk'),
        at('SHA256SUMS'),
        dir: dir,
        progress: seen.add,
      );
      expect(File(path).readAsBytesSync(), apk);
      expect(seen.last, 1);
    });

    test('throws_away_a_mismatch', () async {
      sum = 'f' * 64;
      await expectLater(
        downloadVerified(
          at('pocketdevdesk-0.5.0.apk'),
          at('SHA256SUMS'),
          dir: dir,
          progress: (_) {},
        ),
        throwsA(isA<UpdateException>()),
      );
      expect(dir.listSync(), isEmpty);
    });

    test('refuses_plain_http_off_this_machine', () async {
      await expectLater(
        downloadVerified(
          Uri.parse('http://example.com/pocketdevdesk-0.5.0.apk'),
          Uri.parse('https://example.com/SHA256SUMS'),
          dir: dir,
          progress: (_) {},
        ),
        throwsA(isA<UpdateException>()),
      );
    });
  });

  group('a server that stops answering', () {
    late HttpServer server;
    final held = <HttpResponse>[];

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (req.uri.path == '/SHA256SUMS') {
          req.response.write('${'a' * 64}  pocketdevdesk-0.5.0.apk\n');
          await req.response.close();
          return;
        }
        // Headers and a first piece, then nothing more, ever.
        req.response
          ..bufferOutput = false
          ..contentLength = 1000
          ..add(utf8.encode('{"tag_name": "v1'));
        await req.response.flush();
        held.add(req.response);
      });
    });
    tearDown(() async {
      held.clear();
      await server.close(force: true);
    });

    Uri at(String p) => Uri.parse('http://127.0.0.1:${server.port}/$p');

    test('the_update_check_gives_up', () async {
      final releases = GithubReleases(
        api: 'http://127.0.0.1:${server.port}',
        timeout: const Duration(milliseconds: 100),
      );
      await expectLater(releases.latest(), throwsA(isA<TimeoutException>()));
    });

    test('the_download_gives_up_with_a_reason', () async {
      final dir = await Directory.systemTemp.createTemp('upd');
      addTearDown(() => dir.delete(recursive: true));
      await expectLater(
        downloadVerified(
          at('pocketdevdesk-0.5.0.apk'),
          at('SHA256SUMS'),
          dir: dir,
          progress: (_) {},
          idle: const Duration(milliseconds: 100),
        ),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('stalled'),
          ),
        ),
      );
    });
  });
}
