import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'data/app_info.dart';
import 'data/repositories/machines_repository.dart';
import 'data/services/cache_store.dart';
import 'data/services/machine_store.dart';
import 'data/services/notifier.dart';
import 'data/services/ssh_link.dart';
import 'data/services/update_check.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationSupportDirectory();
  final notifier = AndroidNotifier();
  final launchLink = await notifier.init();
  final sums = await rootBundle.loadString('assets/pocketd/SHA256SUMS');
  final services = AppServices(
    machines: MachinesRepository(
      store: MachineStore(const FlutterSecretStore()),
      linkFactory: () => SshLink(
        version: appVersion,
        sumsText: sums,
        loadAsset: (name) async =>
            (await rootBundle.load('assets/pocketd/$name')).buffer
                .asUint8List(),
      ),
    ),
    cache: FileCacheStore(dir),
    chatCache: FileChatCache(dir),
    prefs: FilePrefStore(dir),
    releases: const GithubReleases(),
    notifier: notifier,
    notifyTaps: notifier.taps,
    launchLink: launchLink,
  );
  // Before the first frame, so the app never flashes the default theme.
  await services.theme.load();
  await services.drafts.load();
  runApp(PocketHerdrApp(services: services));
  await services.start();
}
