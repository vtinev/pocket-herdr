import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'data/app_info.dart';
import 'data/repositories/machines_repository.dart';
import 'data/services/cache_store.dart';
import 'data/services/home_widgets.dart';
import 'data/services/incoming_share.dart';
import 'data/services/machine_store.dart';
import 'data/services/notifier.dart';
import 'data/services/ssh_link.dart';
import 'data/services/update_check.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getApplicationSupportDirectory();
  final notifier = AndroidNotifier();
  // getApplicationSupportDirectory is the app's files folder, where Android reads them.
  final widgets = AndroidHomeWidgets(Directory('${dir.path}/widgets'));
  final launchLink = await notifier.init() ?? await widgets.initialLink();
  final taps = StreamController<String>.broadcast();
  notifier.taps.listen(taps.add);
  widgets.taps.listen(taps.add);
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
    logos: FileLogoStore(dir),
    releases: const GithubReleases(),
    notifier: notifier,
    notifyTaps: taps.stream,
    launchLink: launchLink,
    homeWidgets: widgets,
    shares: IncomingShare(),
  );
  widgets.refreshes.listen((_) => unawaited(services.refreshWidgets()));
  // Before the first frame, so the app never flashes the default theme.
  await services.theme.load();
  await services.drafts.load();
  runApp(PocketDevDeskApp(services: services));
  await services.start();
}
