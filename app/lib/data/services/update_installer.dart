import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'installer.dart';

/// Why an update could not be fetched or installed, said for the person.
class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Gets a release's APK and hands it to Android's installer.
abstract interface class Updater {
  /// The verified APK's path. [progress] gets 0..1.
  Future<String> download(
    Uri apk,
    Uri sums, {
    required void Function(double) progress,
  });

  /// Opens the system install dialog. False when Android first needs the
  /// person to allow installs from this app; its settings page is open then.
  Future<bool> install(String path);
}

class AndroidUpdater implements Updater {
  const AndroidUpdater();

  static const _channel = MethodChannel('dev.pocketdevdesk/update');

  @override
  Future<String> download(
    Uri apk,
    Uri sums, {
    required void Function(double) progress,
  }) async {
    final dir = '${(await getTemporaryDirectory()).path}/updates';
    final port = ReceivePort()
      ..listen((p) {
        if (p is double) progress(p);
      });
    try {
      // Network and hashing stay off the UI isolate.
      return await _inIsolate(apk, sums, dir, port.sendPort);
    } finally {
      port.close();
    }
  }

  // Its own function, so the isolate's closure holds only sendable values.
  static Future<String> _inIsolate(
    Uri apk,
    Uri sums,
    String dir,
    SendPort send,
  ) => Isolate.run(() async {
    try {
      return await downloadVerified(
        apk,
        sums,
        dir: Directory(dir),
        progress: send.send,
      );
    } on UpdateException {
      rethrow;
    } on Object {
      throw const UpdateException(
        'The download stopped. Check the connection and try again.',
      );
    }
  });

  @override
  Future<bool> install(String path) async {
    final r = await _channel.invokeMethod<String>('install', {'path': path});
    return r == 'started';
  }
}

/// Downloads [apk] into [dir] and keeps it only if its SHA-256 matches its line
/// in [sums]. Android then refuses an APK not signed with this app's key, so a
/// tampered release cannot replace the app either.
Future<String> downloadVerified(
  Uri apk,
  Uri sums, {
  required Directory dir,
  required void Function(double) progress,
  Duration idle = const Duration(seconds: 30),
}) async {
  for (final u in [apk, sums]) {
    final local = u.host == '127.0.0.1' || u.host == 'localhost';
    if (u.scheme != 'https' && !(local && u.scheme == 'http')) {
      throw const UpdateException('The update link is not secure.');
    }
  }
  final name = apk.pathSegments.last;
  if (!RegExp(r'^[\w.-]+\.apk$').hasMatch(name)) {
    throw const UpdateException('The update is not an APK.');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    Future<HttpClientResponse> get(Uri u) async {
      final res = await (await client.getUrl(u)).close().timeout(idle);
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw UpdateException('GitHub answered ${res.statusCode}.');
      }
      return res;
    }

    final sumsText = await (await get(sums))
        .transform(const SystemEncoding().decoder)
        .join()
        .timeout(idle);
    final want = Installer.parseSums(sumsText)[name];
    if (want == null) {
      throw const UpdateException('The release has no checksum for its APK.');
    }
    await dir.create(recursive: true);
    for (final old in dir.listSync()) {
      old.deleteSync(recursive: true);
    }
    final part = File('${dir.path}/$name.part');
    final res = await get(apk);
    final total = res.contentLength;
    final sink = part.openWrite();
    final hashOut = _Digest();
    final hash = sha256.startChunkedConversion(hashOut);
    var got = 0;
    var shown = -1;
    try {
      // A stalled download gives up instead of waiting for good.
      await for (final chunk in res.timeout(idle)) {
        sink.add(chunk);
        hash.add(chunk);
        got += chunk.length;
        if (total > 0) {
          final pct = got * 100 ~/ total;
          if (pct != shown) {
            shown = pct;
            progress(pct / 100);
          }
        }
      }
    } finally {
      await sink.close();
    }
    hash.close();
    if (hashOut.value.toString() != want.toLowerCase()) {
      await part.delete();
      throw const UpdateException(
        "The download doesn't match its checksum, so it was thrown away.",
      );
    }
    final file = await part.rename('${dir.path}/$name');
    return file.path;
  } on TimeoutException {
    throw const UpdateException(
      'The download stalled. Check the connection and try again.',
    );
  } finally {
    // Also on a timeout: the request in flight goes with it.
    client.close(force: true);
  }
}

class _Digest implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
