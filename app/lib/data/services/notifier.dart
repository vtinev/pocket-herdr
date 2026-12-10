import 'dart:async';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../ui/notify/notify_policy.dart';

/// The phone's notifications and the background watch. Nothing leaves the device.
abstract interface class Notifier {
  /// Android 13+ asks the person; false when refused.
  Future<bool> requestPermission();
  Future<void> show(Show s);
  Future<void> cancel(String key);

  /// Starts, or updates, the quiet "Watching N agents" service that keeps links open.
  Future<void> startWatching(String text);
  Future<void> stopWatching();

  /// Asks once to be left out of battery optimisation, so watching survives Doze.
  Future<void> askBatteryExemption();
}

class AndroidNotifier implements Notifier {
  AndroidNotifier();

  final _plugin = FlutterLocalNotificationsPlugin();
  final _taps = StreamController<String>.broadcast();
  bool _watching = false;

  /// The links of tapped notifications (`pocketherdr://agent/<machine>/<terminal>`).
  Stream<String> get taps => _taps.stream;

  static const _asks = AndroidNotificationDetails(
    'needs_you',
    'An agent needs you',
    channelDescription:
        'When an agent asks something, and when one finishes if '
        'you turned that on.',
    importance: Importance.high,
    priority: Priority.high,
    category: AndroidNotificationCategory.message,
  );

  /// Sets up both plugins; the link that launched the app, if a notification did.
  Future<String?> init() async {
    await _plugin.initialize(
      settings: const InitializationSettings(
        // The status bar's white crook; the launcher icon shrinks to a blob there.
        android: AndroidInitializationSettings('@drawable/ic_stat_crook'),
      ),
      onDidReceiveNotificationResponse: (r) {
        if (r.payload case final p?) _taps.add(p);
      },
    );
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'watching',
        channelName: 'Watching agents',
        channelDescription: 'Shown while pocket-herdr keeps your machines connected in the background.',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
      ),
    );
    final launch = await _plugin.getNotificationAppLaunchDetails();
    return launch?.didNotificationLaunchApp == true
        ? launch?.notificationResponse?.payload
        : null;
  }

  static int _id(String key) => key.hashCode & 0x7fffffff;

  @override
  Future<bool> requestPermission() async {
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return await android?.requestNotificationsPermission() ?? false;
  }

  @override
  Future<void> show(Show s) => _plugin.show(
    id: _id(s.key),
    title: s.title,
    body: s.body,
    notificationDetails: const NotificationDetails(android: _asks),
    payload: s.link,
  );

  @override
  Future<void> cancel(String key) => _plugin.cancel(id: _id(key));

  @override
  Future<void> startWatching(String text) async {
    if (_watching) {
      await FlutterForegroundTask.updateService(
        notificationTitle: 'pocket-herdr',
        notificationText: text,
      );
      return;
    }
    _watching = true;
    await FlutterForegroundTask.startService(
      serviceId: 7,
      serviceTypes: [ForegroundServiceTypes.specialUse],
      notificationTitle: 'pocket-herdr',
      notificationText: text,
      notificationIcon: const NotificationIcon(
        metaDataName: 'dev.pocketherdr.STAT_ICON',
      ),
    );
  }

  @override
  Future<void> stopWatching() async {
    if (!_watching) return;
    _watching = false;
    await FlutterForegroundTask.stopService();
  }

  @override
  Future<void> askBatteryExemption() async {
    if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    }
  }
}
