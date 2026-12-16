import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Availability of Gemini Nano via Android AICore.
enum NanoStatus { available, downloadable, unavailable }

class LocalAiStatus {
  const LocalAiStatus({required this.nano, required this.liteRtSupported});

  static const unsupported = LocalAiStatus(
    nano: NanoStatus.unavailable,
    liteRtSupported: false,
  );

  final NanoStatus nano;
  final bool liteRtSupported;
}

/// On-phone LLM runtime (Gemini Nano via ML Kit GenAI, or LiteRT-LM fallback).
abstract class LocalAi {
  Future<LocalAiStatus> status();
  Future<void> downloadNano();
  Future<String> prompt({
    required String backend,
    required String system,
    required String user,
    String? modelPath,
  });
  Future<void> unload();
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
      return LocalAiStatus(
        nano: nano,
        liteRtSupported: raw?['litertSupported'] == true,
      );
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
    String? modelPath,
  }) async {
    if (!Platform.isAndroid) {
      throw StateError('On-phone models are only available on Android.');
    }
    try {
      final text = await _channel.invokeMethod<String>('prompt', {
        'backend': backend,
        'system': system,
        'user': user,
        'modelPath': ?modelPath,
      });
      return text ?? '';
    } on PlatformException catch (e) {
      throw StateError(e.message ?? 'On-phone model failed.');
    }
  }

  @override
  Future<void> unload() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('unload');
    } on Object {
      // Best-effort memory release.
    }
  }
}

/// Copies a user-picked `.litertlm` / `.task` file into private app storage.
Future<String> copyLocalModelFile(String sourcePath) async {
  final src = File(sourcePath);
  if (!await src.exists()) {
    throw StateError('Selected model file could not be read.');
  }
  final support = await getApplicationSupportDirectory();
  final dir = Directory('${support.path}/models');
  await dir.create(recursive: true);
  final name = src.uri.pathSegments.isNotEmpty
      ? src.uri.pathSegments.last
      : 'local.litertlm';
  final dest = File('${dir.path}/$name');
  await src.copy(dest.path);
  return dest.path;
}

/// Deletes a previously imported model file, only if it lives inside `<appSupportDir>/models`.
Future<void> deleteLocalModelFile(String? path) async {
  if (path == null || path.isEmpty) return;
  try {
    final support = await getApplicationSupportDirectory();
    final modelsDir = Directory('${support.path}/models')
        .resolveSymbolicLinksSync();
    final file = File(path);
    if (!await file.exists()) return;
    final resolved = file.resolveSymbolicLinksSync();
    if (resolved.startsWith('$modelsDir${Platform.pathSeparator}')) {
      await file.delete();
    }
  } on Object {
    // Best-effort cleanup.
  }
}
