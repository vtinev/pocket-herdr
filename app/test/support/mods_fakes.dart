import 'package:pocket_herdr/data/repositories/mods_repository.dart';
import 'package:pocket_herdr/data/wire/mods.dart';

class FakeMods implements ModsBackend {
  final mods = <String, List<ModInfo>>{};
  final outputs = <String, Object?>{};
  ModException? error;
  final runs = <(String, String, String?)>[];

  @override
  Future<List<ModInfo>> list(String machineId) async => mods[machineId] ?? [];

  @override
  Future<ModOutput> run(String machineId, String name, {String? arg}) async {
    runs.add((machineId, name, arg));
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
