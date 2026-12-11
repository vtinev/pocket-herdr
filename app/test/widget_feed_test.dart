import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_herdr/data/repositories/agents_repository.dart';
import 'package:pocket_herdr/data/services/home_widgets.dart';
import 'package:pocket_herdr/data/wire/agent.dart';
import 'package:pocket_herdr/data/wire/mods.dart';
import 'package:pocket_herdr/ui/mods/mods_controller.dart';
import 'package:pocket_herdr/ui/widgets/widget_controller.dart';
import 'package:pocket_herdr/ui/widgets/widget_feed.dart';

import 'support/home_fakes.dart';
import 'support/mods_fakes.dart';

final _now = DateTime(2026, 12, 11, 14, 2);

class _Out implements HomeWidgets {
  final writes = <(String, Map<String, Object?>)>[];
  @override
  Future<void> write(String name, Map<String, Object?> data) async =>
      writes.add((name, data));
}

void main() {
  group('agentsData', () {
    test(
      'what_needs_you_leads_longest_waiting_first_then_working_then_the_rest',
      () {
        final d = agentsData(
          [
            onMachine('m1', agent('t0', title: 'Idle', since: 9000)),
            onMachine(
              'm1',
              agent('t1', title: 'Newer', phase: Phase.needsYou, since: 2000),
            ),
            onMachine(
              'm1',
              agent(
                't2',
                title: 'Older',
                phase: Phase.needsYou,
                since: 1000,
                ask: ask(),
              ),
            ),
            onMachine(
              'm1',
              agent(
                't3',
                title: 'Busy',
                phase: Phase.working,
                activity: 'Running tests',
              ),
            ),
            onMachine(
              'm1',
              agent('t4', phase: Phase.needsYou, kind: AgentKind.shell),
            ),
          ],
          live: true,
          now: DateTime.fromMillisecondsSinceEpoch(1000 + 5 * 60000),
        );
        expect(d['head'], '2 need you · 1 working');
        final rows = (d['rows']! as List).cast<Map<String, Object?>>();
        expect(rows.map((r) => r['title']), ['Older', 'Newer', 'Busy', 'Idle']);
        expect(rows[0]['detail'], 'Run a command · proj');
        expect(rows[0]['age'], '5m');
        expect(rows[0]['link'], 'pocketherdr://agent/m1/t2');
        expect(rows[1]['detail'], 'Needs you · proj');
        expect(rows[2]['detail'], 'Running tests · proj');
        expect(rows[3]['detail'], 'proj');
        expect(rows[3]['dot'], 0);
      },
    );

    test('nothing_waiting_is_all_clear_with_the_working_count', () {
      final d = agentsData(
        [
          onMachine('m1', agent('t1', phase: Phase.working)),
          onMachine('m1', agent('t2')),
        ],
        live: true,
        now: _now,
      );
      expect(d['head'], 'All clear · 1 working');
      expect(d['asOf'], '14:02');
    });

    test('a_machine_offline_while_watching_is_named_in_its_own_row', () {
      final d = agentsData(
        [
          onMachine('m1', agent('t1')),
          onMachine('m2', agent('t2', phase: Phase.needsYou), stale: true),
        ],
        live: true,
        now: _now,
      );
      final rows = (d['rows']! as List).cast<Map<String, Object?>>();
      expect(rows.last['title'], 'machine m2 offline');
      expect(rows.last['link'], isNull);
      expect(d['head'], 'All clear');
    });

    test('not_watching_keeps_the_last_rows_muted_without_ages_and_names_no_machine_offline', () {
      // In the background the feed stops and marks everything stale: that is not
      // a machine going offline.
      final d = agentsData(
        [onMachine('m1', agent('t1', phase: Phase.needsYou), stale: true)],
        live: false,
        now: _now,
      );
      expect(d['head'], 'Not watching');
      expect(d['asOf'], 'as of 14:02');
      final rows = (d['rows']! as List).cast<Map<String, Object?>>();
      expect(rows.single['title'], 'Fix the thing');
      expect(rows.single['age'], '');
      expect(rows.single['dot'], 0);
    });

    test('at_most_six_rows', () {
      final d = agentsData(
        [for (var i = 0; i < 9; i++) onMachine('m1', agent('t$i'))],
        live: true,
        now: _now,
      );
      expect(d['rows'], hasLength(widgetRows));
    });
  });

  test('stripsData_keeps_six_strips_under_their_mods_names', () {
    final strips = [
      for (var i = 0; i < 8; i++)
        HomeStrip(
          machineId: 'm 1',
          machineName: 'Box',
          mod: modInfo('mod$i'),
          strip: ModStrip(text: 'strip $i', tone: ModTone.ok),
        ),
    ];
    final rows = stripsData(strips, now: _now)['rows']! as List;
    expect(rows, hasLength(widgetRows));
    expect((rows.first as Map)['detail'], 'strip 0');
    expect((rows.first as Map)['link'], 'pocketherdr://mod/m%201/mod0');
    expect(parseModLink((rows.first as Map)['link']! as String), (
      'm 1',
      'mod0',
    ));
  });

  test('parseModLink_takes_only_mod_links', () {
    expect(parseModLink('pocketherdr://agent/m1/t1'), isNull);
    expect(parseModLink('pocketherdr://mod/m1'), isNull);
    expect(parseModLink('https://mod/m1/x'), isNull);
  });

  group('HomeWidgetsController', () {
    late _Out out;
    late StreamController<Object?> links;
    late ModsController mods;
    late FakeMods backend;
    late ValueNotifier<int> theme;
    var live = true;
    var now = _now;

    setUp(() async {
      out = _Out();
      links = StreamController<Object?>.broadcast();
      backend = FakeMods()
        ..mods['m1'] = [modInfo('quota')]
        ..outputs['quota'] = {
          'strip': {'text': '41% used', 'tone': 'ok'},
          'blocks': <Object?>[],
        };
      mods = ModsController(
        backend: backend,
        prefs: MemoryPrefs(),
        machines: () => const [('m1', 'Box')],
        clock: () => now,
      );
      theme = ValueNotifier(0);
      live = true;
      now = _now;
    });

    HomeWidgetsController start(FakeSource source) => HomeWidgetsController(
      out: out,
      source: source,
      links: links.stream,
      live: () => live,
      mods: mods,
      theme: theme,
      clock: () => now,
    )..start();

    test(
      'writes_on_a_change_only_and_says_not_watching_when_the_links_close',
      () async {
        final source = _Stream();
        start(source);
        final waiting = [onMachine('m1', agent('t1', phase: Phase.needsYou))];
        source.ctrl.add(waiting);
        await pumpEventQueue();
        source.ctrl.add(waiting);
        await pumpEventQueue();
        expect(out.writes.where((w) => w.$1 == 'needs_you'), hasLength(1));
        expect(out.writes.last.$2['head'], '1 needs you');

        live = false;
        links.add(null);
        await pumpEventQueue();
        expect(out.writes.last.$2['head'], 'Not watching');

        // A new minute is a new "as of": written again, once.
        live = true;
        now = _now.add(const Duration(minutes: 1));
        links.add(null);
        await pumpEventQueue();
        expect(out.writes.last.$2['asOf'], '14:03');
      },
    );

    test('mod_strips_are_written_only_once_they_were_read', () async {
      start(_Stream());
      await mods.load();
      expect(out.writes.where((w) => w.$1 == 'mods'), isEmpty);
      await mods.setEnabled('m1', 'quota', true);
      expect(out.writes.where((w) => w.$1 == 'mods'), isEmpty);
      await mods.refreshStrips();
      final w = out.writes.lastWhere((w) => w.$1 == 'mods');
      expect(((w.$2['rows']! as List).single as Map)['detail'], '41% used');
    });
  });
}

class _Stream extends FakeSource {
  _Stream() : super(const []);
  final ctrl = StreamController<List<MachineAgent>>.broadcast();
  @override
  Stream<List<MachineAgent>> get agents => ctrl.stream;
}
