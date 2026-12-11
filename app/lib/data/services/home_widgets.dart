import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

/// The home-screen widgets: what they show is written here by the app, read by Android.
abstract interface class HomeWidgets {
  /// Replaces what widget [name] (`needs_you`, `mods`) shows.
  Future<void> write(String name, Map<String, Object?> data);
}

class AndroidHomeWidgets implements HomeWidgets {
  AndroidHomeWidgets() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'link' && call.arguments is String) {
        _taps.add(call.arguments as String);
      }
    });
  }

  static const _channel = MethodChannel('dev.pocketherdr/widgets');
  final _taps = StreamController<String>.broadcast();

  /// The links of tapped widgets while the app runs.
  Stream<String> get taps => _taps.stream;

  /// The link of the widget tap that launched the app, if one did.
  Future<String?> initialLink() => _channel.invokeMethod<String>('initialLink');

  @override
  Future<void> write(String name, Map<String, Object?> data) =>
      _channel.invokeMethod('write', {'name': name, 'json': jsonEncode(data)});
}
