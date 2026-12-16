import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/services/openai_compat.dart';

void main() {
  test('isInsecureRemote flags plain HTTP external hosts only', () {
    expect(
      OpenAiCompatClient.isInsecureRemote('http://127.0.0.1:11434/v1'),
      isFalse,
    );
    expect(
      OpenAiCompatClient.isInsecureRemote('http://localhost:1234/v1'),
      isFalse,
    );
    expect(
      OpenAiCompatClient.isInsecureRemote('http://192.168.1.50:8080/v1'),
      isFalse,
    );
    expect(
      OpenAiCompatClient.isInsecureRemote('http://100.64.0.1:8080/v1'),
      isFalse,
    );
    expect(
      OpenAiCompatClient.isInsecureRemote('https://api.openai.com/v1'),
      isFalse,
    );
    expect(
      OpenAiCompatClient.isInsecureRemote('http://example.com/v1'),
      isTrue,
    );
    expect(OpenAiCompatClient.isInsecureRemote('http://100.1.2.3/v1'), isTrue);
  });

  test('failures read as plain messages, not Dart errors', () async {
    final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = free.port;
    await free.close();
    final client = OpenAiCompatClient();
    await expectLater(
      client.test(baseUrl: 'http://127.0.0.1:$port/v1'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'Could not reach 127.0.0.1:$port. Is the server running?',
        ),
      ),
    );
    await expectLater(
      client.test(baseUrl: 'ftp://x/v1'),
      throwsA(isA<StateError>()),
    );

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      expect(req.contentLength, greaterThan(0), reason: 'a length, not chunks');
      req.response.write('not json');
      await req.response.close();
    });
    await expectLater(
      client.complete(
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        model: 'm',
        system: '',
        user: 'q',
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'Unexpected response from 127.0.0.1.',
        ),
      ),
    );
  });

  test(
    'complete sends auth header when token given and parses reply',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      String? seenAuth;
      String? seenPath;
      server.listen((req) async {
        seenAuth = req.headers.value(HttpHeaders.authorizationHeader);
        seenPath = req.uri.path;
        await req.drain<void>();
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'All good!'},
                },
              ],
            }),
          );
        await req.response.close();
      });

      final client = OpenAiCompatClient();
      final reply = await client.complete(
        baseUrl: 'http://127.0.0.1:${server.port}/v1/',
        model: 'local-coder',
        token: 'secret-tok',
        system: 'sys',
        user: 'hello',
      );
      expect(reply, 'All good!');
      expect(seenPath, '/v1/chat/completions');
      expect(seenAuth, 'Bearer secret-tok');
    },
  );

  test(
    'test hits /models and omits Authorization when token is empty',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      String? seenAuth;
      String? seenPath;
      server.listen((req) async {
        seenAuth = req.headers.value(HttpHeaders.authorizationHeader);
        seenPath = req.uri.path;
        req.response
          ..statusCode = 200
          ..write('{"data":[]}');
        await req.response.close();
      });

      final client = OpenAiCompatClient();
      await client.test(baseUrl: 'http://127.0.0.1:${server.port}/v1');
      expect(seenPath, '/v1/models');
      expect(seenAuth, isNull);
    },
  );

  test('a server that sends headers and then stalls times out', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final stalled = <HttpResponse>[];
    addTearDown(() async {
      for (final r in stalled) {
        await r.close();
      }
      await server.close(force: true);
    });
    server.listen((req) async {
      await req.drain<void>();
      req.response.bufferOutput = false;
      req.response.statusCode = 200;
      await req.response.flush(); // the headers, then silence
      stalled.add(req.response);
    });
    final client = OpenAiCompatClient(
      timeout: const Duration(milliseconds: 200),
    );
    await expectLater(
      client.complete(
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        model: 'm',
        system: '',
        user: 'hi',
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('timed out'),
        ),
      ),
    );
  });
}
