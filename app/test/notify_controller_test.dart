import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/services/notifier.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/notify/notify_controller.dart';
import 'package:pocketdevdesk/ui/notify/notify_policy.dart';

import 'support/home_fakes.dart';

class FakeNotifier implements Notifier {
  bool grant = true;
  final log = <String>[];

  @override
  Future<bool> requestPermission() async {
    log.add('permission');
    return grant;
  }

  @override
  Future<void> show(Show s) async => log.add('show ${s.key}');

  @override
  Future<void> cancel(String key) async => log.add('cancel $key');

  @override
  Future<void> startWatching(String text, {bool closeAction = false}) async =>
      log.add('watch $text${closeAction ? ' +close' : ''}');

  @override
  Stream<void> get closePressed => const Stream.empty();

  @override
  Future<void> stopWatching() async => log.add('stop');

  @override
  Future<void> askBatteryExemption() async => log.add('battery');
}

class StreamSource extends FakeSource {
  StreamSource() : super([]);
  final ctrl = StreamController<List<MachineAgent>>.broadcast();

  @override
  Stream<List<MachineAgent>> get agents => ctrl.stream;
}

MachineAgent busy(String t) => onMachine('m1', agent(t, phase: Phase.working));
MachineAgent asks(String t) =>
    onMachine('m1', agent(t, phase: Phase.needsYou, ask: ask()));
MachineAgent rests(String t) => onMachine('m1', agent(t));

void main() {
  late FakeNotifier n;
  late StreamSource src;
  late NotifyController c;
  var idled = 0;

  Future<void> feed(List<MachineAgent> l) async {
    src.ctrl.add(l);
    await pumpEventQueue();
  }

  setUp(() async {
    n = FakeNotifier();
    src = StreamSource();
    idled = 0;
    c = NotifyController(
      notifier: n,
      source: src,
      prefs: MemoryPrefs(),
      onIdleInBackground: () => idled++,
    );
    await c.load();
    c.start();
  });

  test('off_does_nothing', () async {
    c.didChangeAppLifecycleState(AppLifecycleState.paused);
    await feed([busy('t1')]);
    await feed([asks('t1')]);
    expect(n.log, isEmpty);
    expect(c.shouldWatch, isFalse);
  });

  test('refused_permission_keeps_it_off_with_the_reason', () async {
    n.grant = false;
    await c.setEnabled(true);
    expect(c.enabled, isFalse);
    expect(c.refused, isNotNull);
  });

  test('turning_it_on_asks_for_the_battery_exemption_once', () async {
    await c.setEnabled(true);
    await c.setEnabled(false);
    await c.setEnabled(true);
    expect(n.log.where((l) => l == 'battery'), hasLength(1));
  });

  test('watches_in_the_background_only_while_an_agent_is_busy', () async {
    await c.setEnabled(true);
    n.log.clear();
    await feed([busy('t1'), rests('t2')]);
    expect(n.log, isEmpty, reason: 'not while the app is open');
    expect(c.shouldWatch, isTrue, reason: 'links stay up when it goes away');
    c.didChangeAppLifecycleState(AppLifecycleState.paused);
    await pumpEventQueue();
    expect(n.log, ['watch Watching 1 agent']);
    await feed([asks('t1'), rests('t2')]);
    expect(n.log.last, 'show m1/t1');
    await feed([rests('t1'), rests('t2')]);
    expect(n.log.sublist(n.log.length - 2), ['cancel m1/t1', 'stop']);
    expect(idled, 1, reason: 'nothing to watch: the links can close');
    expect(c.shouldWatch, isFalse);
  });

  test('a_dropped_link_in_the_background_keeps_watching', () async {
    // The radio drops for a moment: the agents turn stale. Stopping now would close the
    // links for good, and nothing would be announced until the app is opened again.
    await c.setEnabled(true);
    await feed([busy('t1')]);
    c.didChangeAppLifecycleState(AppLifecycleState.paused);
    await pumpEventQueue();
    await feed([
      onMachine('m1', agent('t1', phase: Phase.working), stale: true),
    ]);
    expect(idled, 0, reason: 'the links keep reconnecting behind the service');
    expect(c.shouldWatch, isTrue);
    expect(n.log, isNot(contains('stop')));
  });

  test('coming_back_stops_watching_and_clears', () async {
    await c.setEnabled(true);
    await feed([busy('t1')]);
    c.didChangeAppLifecycleState(AppLifecycleState.paused);
    await feed([asks('t1')]);
    n.log.clear();
    c.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(n.log, containsAll(['stop', 'cancel m1/t1']));
  });

  test('a_busy_shell_is_not_watched', () async {
    await c.setEnabled(true);
    c.didChangeAppLifecycleState(AppLifecycleState.paused);
    final shell = onMachine(
      'm1',
      agent('t5', kind: AgentKind.shell, phase: Phase.working, hasChat: false),
    );
    await feed([shell]);
    expect(c.shouldWatch, isFalse);
    expect(n.log.where((l) => l.startsWith('watch')), isEmpty);
    await feed([shell, busy('t1')]);
    expect(n.log.last, 'watch Watching 1 agent', reason: 'only the agent');
    expect(c.shouldWatch, isTrue);
  });

  test(
    'a_preview_keeps_the_service_with_a_close_button_even_when_off',
    () async {
      expect(c.enabled, isFalse);
      await c.setPreview('Preview open: WSL, port 5173');
      expect(n.log, ['watch Preview open: WSL, port 5173 +close']);
      await c.setPreview(null);
      expect(n.log.last, 'stop');
      expect(idled, 0, reason: 'in front, nothing has to close');
    },
  );

  test('a_preview_closed_in_the_background_lets_the_links_close', () async {
    c.didChangeAppLifecycleState(AppLifecycleState.paused);
    await c.setPreview('Preview open: WSL, port 5173');
    await c.setPreview(null);
    expect(n.log.last, 'stop');
    expect(idled, 1);
  });

  test('preview_and_watching_share_one_service', () async {
    await c.setEnabled(true);
    await feed([busy('t1')]);
    c.didChangeAppLifecycleState(AppLifecycleState.paused);
    await pumpEventQueue();
    n.log.clear();
    await c.setPreview('Preview open: WSL, port 5173');
    expect(n.log, [
      'watch Preview open: WSL, port 5173 · Watching 1 agent +close',
    ]);
    await c.setPreview(null);
    expect(n.log.last, 'watch Watching 1 agent', reason: 'still watching');
    expect(n.log, isNot(contains('stop')));
    expect(idled, 0);
  });
}
