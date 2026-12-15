import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// The home-screen widgets: what they show is written here by the app, read by Android.
abstract interface class HomeWidgets {
  /// Replaces what widget data [name] (`needs_you`, `mods`, `mod:<machine>/<mod>`) holds.
  Future<void> write(String name, Map<String, Object?> data);

  /// Keeps a picture for the widgets; the path to give them.
  Future<String> saveImage(String name, Uint8List png);

  /// Deletes the saved pictures not named in [keep].
  Future<void> keepImages(Set<String> keep);
}

class AndroidHomeWidgets implements HomeWidgets {
  /// [dir] must be inside the app's files folder: Android reads nothing else.
  AndroidHomeWidgets(this.dir) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'link' && call.arguments is String) {
        _taps.add(call.arguments as String);
      } else if (call.method == 'refresh') {
        _refreshes.add(null);
      }
    });
  }

  final Directory dir;
  static const _channel = MethodChannel('dev.pocketdevdesk/widgets');
  final _taps = StreamController<String>.broadcast();
  final _refreshes = StreamController<void>.broadcast();

  /// Taps on a widget's refresh button while the app runs (in the background).
  Stream<void> get refreshes => _refreshes.stream;

  /// The links of tapped widgets while the app runs.
  Stream<String> get taps => _taps.stream;

  /// The link of the widget tap that launched the app, if one did.
  Future<String?> initialLink() => _channel.invokeMethod<String>('initialLink');

  @override
  Future<void> write(String name, Map<String, Object?> data) =>
      _channel.invokeMethod('write', {'name': name, 'json': jsonEncode(data)});

  @override
  Future<String> saveImage(String name, Uint8List png) async {
    await dir.create(recursive: true);
    // Always written: a name says what a picture shows, not how it was drawn, so
    // an update that draws differently must replace it. Renamed into place, so the
    // widget never reads half a file.
    final f = File('${dir.path}/$name.png');
    final tmp = File('${dir.path}/$name.tmp');
    await tmp.writeAsBytes(png, flush: true);
    await tmp.rename(f.path);
    return f.path;
  }

  @override
  Future<void> keepImages(Set<String> keep) async {
    if (!await dir.exists()) return;
    await for (final f in dir.list()) {
      // Only finished pictures: a .tmp is one being written right now.
      final file = f.uri.pathSegments.last;
      if (f is! File || !file.endsWith('.png')) continue;
      if (!keep.contains(file.replaceAll('.png', ''))) await f.delete();
    }
  }
}
