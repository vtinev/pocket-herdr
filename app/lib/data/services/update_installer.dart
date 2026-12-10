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

  static const _channel = MethodChannel('dev.pocketherdr/update');

  @override
  Future<String> download(
    Uri apk,
    Uri sums, {
    required void Function(double) progress,
  }) async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
    final port = ReceivePort();
    final done = Completer<String>();
    port.listen((m) {
      switch (m) {
        case double p:
          progress(p);
        case ('done', String path):
          done.complete(path);
        case ('error', String msg):
          done.completeError(UpdateException(msg));
      }
    });
    // Network and hashing stay off the UI isolate.
    await Isolate.spawn(_worker, (port.sendPort, apk, sums, dir.path));
    try {
      return await done.future;
    } finally {
      port.close();
    }
  }

  static Future<void> _worker((SendPort, Uri, Uri, String) args) async {
    final (send, apk, sums, dir) = args;
    try {
      final path = await downloadVerified(
        apk,
        sums,
        dir: Directory(dir),
        progress: send.send,
      );
      send.send(('done', path));
    } on UpdateException catch (e) {
      send.send(('error', e.message));
    } on Object {
      send.send((
        'error',
        "The download stopped. Check the connection and try again.",
      ));
    }
  }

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
      final res = await (await client.getUrl(u)).close();
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw UpdateException('GitHub answered ${res.statusCode}.');
      }
      return res;
    }

    final sumsText = await (await get(sums))
        .transform(const SystemEncoding().decoder)
        .join();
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
      await for (final chunk in res) {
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
  } finally {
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
