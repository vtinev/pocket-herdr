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
  group('needsYouData', () {
    test('the_longest_waiting_agent_leads_and_shells_and_offline_ones_are_left_out', () {
      final d = needsYouData(
        [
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
            agent('t3', phase: Phase.needsYou, kind: AgentKind.shell),
          ),
          onMachine('m2', agent('t4', phase: Phase.needsYou), stale: true),
        ],
        live: true,
        now: _now,
      );
      expect(d['count'], 2);
      expect(d['title'], 'Older');
      expect(d['question'], 'Run a command');
      expect(d['link'], 'pocketherdr://agent/m1/t2');
      expect(d['rest'], '+1 more');
      expect(d['asOf'], 'as of 14:02');
    });

    test('one_waiting_without_a_readable_question_says_needs_you', () {
      final d = needsYouData(
        [onMachine('m1', agent('t1', phase: Phase.needsYou))],
        live: true,
        now: _now,
      );
      expect(d['question'], 'Needs you');
      expect(d['rest'], '');
    });

    test('nothing_waiting_is_all_clear_with_the_working_count', () {
      final d = needsYouData(
        [
          onMachine('m1', agent('t1', phase: Phase.working)),
          onMachine('m1', agent('t2')),
        ],
        live: true,
        now: _now,
      );
      expect(d['count'], 0);
      expect(d['title'], isNull);
      expect(d['link'], isNull);
      expect(d['rest'], 'All clear · 1 working');
    });

    test('an_offline_machine_is_named_instead_of_all_clear', () {
      final d = needsYouData(
        [onMachine('m2', agent('t1', phase: Phase.needsYou), stale: true)],
        live: true,
        now: _now,
      );
      expect(d['count'], 0);
      expect(d['rest'], 'machine m2 offline');
    });

    test(
      'with_no_machine_connected_it_says_not_watching_and_shows_no_count',
      () {
        final d = needsYouData(
          [onMachine('m1', agent('t1', phase: Phase.needsYou))],
          live: false,
          now: _now,
        );
        expect(d['count'], 0);
        expect(d['title'], isNull);
        expect(d['link'], isNull);
        expect(d['rest'], 'Not watching');
      },
    );
  });

  test('stripsData_keeps_three_strips_with_their_links', () {
    final strips = [
      for (var i = 0; i < 4; i++)
        HomeStrip(
          machineId: 'm 1',
          machineName: 'Box',
          mod: modInfo('mod$i'),
          strip: ModStrip(text: 'strip $i', tone: ModTone.ok),
        ),
    ];
    final rows = stripsData(strips, now: _now)['rows']! as List;
    expect(rows, hasLength(3));
    expect((rows.first as Map)['text'], 'strip 0');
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
        expect(out.writes.last.$2['count'], 1);

        live = false;
        links.add(null);
        await pumpEventQueue();
        expect(out.writes.last.$2['rest'], 'Not watching');

        // A new minute is a new "as of": written again, once.
        live = true;
        now = _now.add(const Duration(minutes: 1));
        links.add(null);
        await pumpEventQueue();
        expect(out.writes.last.$2['asOf'], 'as of 14:03');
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
      expect(((w.$2['rows']! as List).single as Map)['text'], '41% used');
    });
  });
}

class _Stream extends FakeSource {
  _Stream() : super(const []);
  final ctrl = StreamController<List<MachineAgent>>.broadcast();
  @override
  Stream<List<MachineAgent>> get agents => ctrl.stream;
}
