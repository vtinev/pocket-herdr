import 'package:pocketdevdesk/data/repositories/mods_repository.dart';
import 'package:pocketdevdesk/data/wire/mods.dart';

class FakeMods implements ModsBackend {
  final mods = <String, List<ModInfo>>{};
  final outputs = <String, Object?>{};
  ModException? error;
  final runs = <(String, String, String?)>[];
  final runOptions = <Map<String, String>>[];

  @override
  Future<List<ModInfo>> list(String machineId) async => mods[machineId] ?? [];

  @override
  Future<ModOutput> run(
    String machineId,
    String name, {
    String? arg,
    Map<String, String> options = const {},
  }) async {
    runs.add((machineId, name, arg));
    runOptions.add(options);
    if (error != null) throw error!;
    return ModOutput.fromJson(outputs[name]);
  }
}

ModInfo modInfo(
  String name, {
  List<String> places = const ['page', 'home_strip'],
  String? error,
  String? icon,
  String? digest,
}) => ModInfo(
  name: name,
  title: name == 'plan-quotas' ? 'Plan Quotas' : name,
  version: '1.0.0',
  places: places,
  error: error,
  icon: icon,
  digest: digest,
);

/// Records each installing call as one line, such as `install disk null`.
class FakeInstaller implements ModsInstaller {
  final calls = <String>[];
  List<GalleryStatus> statuses = [];

  /// Thrown by `galleryStatus`.
  ModException? statusError;

  /// Thrown by the next action, then cleared.
  ModException? error;
  ModFetch? fetched;

  Future<void> _record(String line) async {
    calls.add(line);
    final e = error;
    error = null;
    if (e != null) throw e;
  }

  @override
  Future<List<GalleryStatus>> galleryStatus(String machineId) async {
    if (statusError case final e?) throw e;
    return statuses;
  }

  @override
  Future<void> galleryInstall(
    String machineId,
    String id, {
    required String? expect,
  }) => _record('install $id $expect');

  @override
  Future<void> galleryRemove(
    String machineId,
    String id, {
    required String expect,
  }) => _record('remove $id $expect');

  @override
  Future<ModFetch> fetch(String machineId, String url) async {
    await _record('fetch $url');
    return fetched!;
  }

  @override
  Future<void> install(String machineId, ModFetch fetched) =>
      _record('mod-install ${fetched.stage} ${fetched.commit}');
}
