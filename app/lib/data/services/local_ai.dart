import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Availability of Gemini Nano via Android AICore.
enum NanoStatus { available, downloadable, unavailable }

class LocalAiStatus {
  const LocalAiStatus({required this.nano});

  static const unsupported = LocalAiStatus(nano: NanoStatus.unavailable);

  final NanoStatus nano;
}

/// On-phone LLM runtime: Gemini Nano via ML Kit GenAI. Nothing is bundled; Android
/// (AICore) downloads the model only when the person asks.
abstract class LocalAi {
  Future<LocalAiStatus> status();
  Future<void> downloadNano();
  Future<String> prompt({
    required String backend,
    required String system,
    required String user,
  });
}

/// Android `MethodChannel` implementation (`dev.pocketdevdesk/local_ai`).
class MethodChannelLocalAi implements LocalAi {
  const MethodChannelLocalAi([
    this._channel = const MethodChannel('dev.pocketdevdesk/local_ai'),
  ]);

  final MethodChannel _channel;

  @override
  Future<LocalAiStatus> status() async {
    if (!Platform.isAndroid) return LocalAiStatus.unsupported;
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('status');
      final nano = switch (raw?['nano']) {
        'available' => NanoStatus.available,
        'downloadable' => NanoStatus.downloadable,
        _ => NanoStatus.unavailable,
      };
      return LocalAiStatus(nano: nano);
    } on PlatformException {
      return LocalAiStatus.unsupported;
    } on MissingPluginException {
      return LocalAiStatus.unsupported;
    }
  }

  @override
  Future<void> downloadNano() async {
    if (!Platform.isAndroid) {
      throw StateError('Gemini Nano is only available on Android.');
    }
    try {
      await _channel.invokeMethod<void>('downloadNano');
    } on PlatformException catch (e) {
      throw StateError(e.message ?? 'Gemini Nano download failed.');
    }
  }

  @override
  Future<String> prompt({
    required String backend,
    required String system,
    required String user,
  }) async {
    if (!Platform.isAndroid) {
      throw StateError('On-phone models are only available on Android.');
    }
    try {
      final text = await _channel.invokeMethod<String>('prompt', {
        'backend': backend,
        'system': system,
        'user': user,
      });
      return text ?? '';
    } on PlatformException catch (e) {
      throw StateError(e.message ?? 'On-phone model failed.');
    }
  }
}

/// Deletes model files imported by 0.16.x, which bundled its own engine; they can be
/// gigabytes and nothing reads them now.
Future<void> removeImportedModels() async {
  try {
    final dir = Directory(
      '${(await getApplicationSupportDirectory()).path}/models',
    );
    if (await dir.exists()) await dir.delete(recursive: true);
  } on Object {
    // Tried again on the next start.
  }
}
