import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../ui/ai/ai.dart';

/// Availability of Gemini Nano via Android AICore.
enum NanoStatus { available, downloadable, unavailable }

class LocalAiStatus {
  const LocalAiStatus({
    required this.nano,
    required this.liteRtSupported,
    this.engineReady = false,
  });

  static const unsupported = LocalAiStatus(
    nano: NanoStatus.unavailable,
    liteRtSupported: false,
  );

  final NanoStatus nano;
  final bool liteRtSupported;

  /// The open-model engine's native code is downloaded (it is not in the APK).
  final bool engineReady;
}

/// An open model the app offers to download, pinned to one revision.
class PhoneModel {
  const PhoneModel(
    this.label,
    this.file,
    this.repo,
    this.revision,
    this.bytes,
    this.note,
  );

  final String label;
  final String file;
  final String repo;
  final String revision;
  final int bytes;
  final String note;

  /// Only listed files run on the GPU: some others answer garbage there with no error to
  /// fall back on (Qwen3-0.6B.litertlm did), so imported files stay on the CPU.
  static bool gpuTested(String? path) =>
      path != null && all.any((m) => path.endsWith('/${m.file}'));

  String get url => 'https://huggingface.co/$repo/resolve/$revision/$file';

  static const all = [
    PhoneModel(
      'Gemma 4 E2B',
      'gemma-4-E2B-it.litertlm',
      'litert-community/gemma-4-E2B-it-litert-lm',
      'ee5aff3ceb300961612fa38b314dd4ff8dfabea0',
      2481831936,
      'Best answers · for phones with 8 GB of memory or more',
    ),
    PhoneModel(
      'Qwen3 0.6B',
      'Qwen3-0.6B_dynamic_wi4b32_afp32.litertlm',
      'litert-community/Qwen3-0.6B',
      '8d42ab5f1db14cad987fac57aeb17d070f9e180d',
      343490560,
      'Small and quick · simpler answers',
    ),
  ];
}

/// Where a model download stands, as Android's download manager reports it.
class ModelDownload {
  const ModelDownload({
    required this.status,
    required this.bytes,
    required this.total,
    this.reason = 0,
  });

  /// running, paused, done or failed.
  final String status;
  final int bytes;
  final int total;
  final int reason;

  /// What to say under the progress bar.
  String get note => switch ((status, reason)) {
    ('paused', 2 || 3) => 'Waiting for Wi-Fi',
    ('paused', _) => 'Paused, will resume',
    ('failed', 1006) => 'Not enough free space on the phone',
    ('failed', _) => 'Download failed',
    _ => total > 0 ? '${(bytes * 100 ~/ total)}%' : 'Starting…',
  };
}

/// On-phone LLM runtime: Gemini Nano via ML Kit GenAI, or an open model run by LiteRT-LM.
abstract class LocalAi {
  Future<LocalAiStatus> status();
  Future<void> downloadNano();

  /// The folder downloaded and imported models live in; null where there is none.
  Future<String?> modelsDir();
  Future<int> download(PhoneModel model);
  Future<ModelDownload?> downloadStatus(int id);
  Future<void> cancelDownload(int id);

  /// Downloads the open-model engine (about 23 MB), checked against pinned hashes.
  Future<void> installEngine();
  Future<void> removeEngine();

  /// Starts loading [modelPath] so the answer that follows does not wait for it.
  Future<void> warm(String modelPath);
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
        engineReady: raw?['engineReady'] == true,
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
        'gpu': PhoneModel.gpuTested(modelPath),
      });
      return text ?? '';
    } on PlatformException catch (e) {
      throw StateError(e.message ?? 'On-phone model failed.');
    }
  }

  @override
  Future<String?> modelsDir() async =>
      Platform.isAndroid ? _channel.invokeMethod<String>('modelsDir') : null;

  @override
  Future<int> download(PhoneModel model) async {
    final id = await _channel.invokeMethod<int>('download', {
      'url': model.url,
      'name': model.file,
    });
    return id!;
  }

  @override
  Future<ModelDownload?> downloadStatus(int id) async {
    final m = await _channel.invokeMapMethod<String, Object?>(
      'downloadStatus',
      {'id': id},
    );
    if (m == null) return null;
    return ModelDownload(
      status: m['status']! as String,
      bytes: (m['bytes']! as num).toInt(),
      total: (m['total']! as num).toInt(),
      reason: (m['reason']! as num).toInt(),
    );
  }

  @override
  Future<void> installEngine() => _channel.invokeMethod<void>('installEngine');

  @override
  Future<void> removeEngine() => _channel.invokeMethod<void>('removeEngine');

  @override
  Future<void> warm(String modelPath) async {
    try {
      await _channel.invokeMethod<void>('warm', {
        'modelPath': modelPath,
        'gpu': PhoneModel.gpuTested(modelPath),
      });
    } on Object {
      // Only a head start; the prompt itself reports any failure.
    }
  }

  @override
  Future<void> cancelDownload(int id) =>
      _channel.invokeMethod<void>('cancelDownload', {'id': id});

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

/// Copies a picked `.litertlm` / `.task` file into [dir], then drops the picker's own copy
/// in the app's cache, so a model of gigabytes is not kept twice.
Future<String> importModelFile(String sourcePath, String dir) async {
  final src = File(sourcePath);
  if (!await src.exists()) {
    throw StateError('The chosen file could not be read.');
  }
  final name = src.uri.pathSegments.lastOrNull ?? 'local.litertlm';
  if (await File('$dir/$name').exists()) {
    throw StateError('A model with this name is already on the phone.');
  }
  final dest = await src.copy('$dir/$name');
  final cache = (await getTemporaryDirectory()).resolveSymbolicLinksSync();
  if (src.resolveSymbolicLinksSync().startsWith('$cache/')) {
    await src.delete();
  }
  return dest.path;
}

/// Deletes a model file, only one inside [dir]. Sync: one unlink, however big the file.
void deleteModelFile(String? path, String dir) {
  if (path == null || path.isEmpty) return;
  final file = File(path);
  if (!file.existsSync()) return;
  if (file.resolveSymbolicLinksSync().startsWith(
    '${Directory(dir).resolveSymbolicLinksSync()}/',
  )) {
    file.deleteSync();
  }
}

/// Deletes models imported by 0.16.0 and 0.16.1 into app support storage; models now live
/// in the folder [LocalAi.modelsDir] gives, so these were only taking gigabytes.
/// Returns that folder, so a setting that still points into it can be cleared.
Future<String?> removeOldImportedModels() async {
  try {
    final dir = Directory(
      '${(await getApplicationSupportDirectory()).path}/models',
    );
    if (await dir.exists()) await dir.delete(recursive: true);
    return dir.path;
  } on Object {
    return null;
  }
}

/// Picks up the model download under way, wherever it was left: finished, it becomes the
/// chosen model when none is chosen; failed or gone, it is cleared. Safe to call anywhere,
/// any number of times. [running] is the status of one still going; [error] says why one
/// failed.
Future<({ModelDownload? running, String? error})> settleModelDownload(
  AiSettings ai,
  LocalAi localAi,
) async {
  final d = ai.download;
  if (d == null) return (running: null, error: null);
  final ModelDownload? p;
  try {
    p = await localAi.downloadStatus(d.id);
  } on Object {
    // Not answered (no bridge, or the phone is busy): the download stays recorded.
    return (running: null, error: null);
  }
  if (ai.download != d) {
    return (running: null, error: null); // settled meanwhile
  }
  if (p == null || p.status == 'failed') {
    await localAi.cancelDownload(d.id);
    await ai.setDownload(null);
    return (running: null, error: p?.note ?? 'The download was cancelled.');
  }
  if (p.status == 'done') {
    await ai.setDownload(null);
    final dir = await localAi.modelsDir();
    if (ai.liteRtModelPath == null && dir != null) {
      await ai.setLiteRtModelPath('$dir/${d.file}');
    }
    return (running: null, error: null);
  }
  return (running: p, error: null);
}
