import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocketdevdesk/data/repositories/agents_repository.dart';
import 'package:pocketdevdesk/data/services/home_widgets.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/data/wire/mods.dart';
import 'package:pocketdevdesk/ui/mods/mods_controller.dart';
import 'package:pocketdevdesk/ui/theme/tokens.dart';
import 'package:pocketdevdesk/ui/widgets/widget_controller.dart';
import 'package:pocketdevdesk/ui/widgets/widget_feed.dart';

import 'support/home_fakes.dart';
import 'support/mods_fakes.dart';

final _now = DateTime(2026, 12, 11, 14, 2);

class _Out implements HomeWidgets {
  final writes = <(String, Map<String, Object?>)>[];
  final saved = <String>[];
  Set<String>? kept;

  @override
  Future<void> write(String name, Map<String, Object?> data) async =>
      writes.add((name, data));

  @override
  Future<String> saveImage(String name, Uint8List png) async {
    saved.add(name);
    return '/files/widgets/$name.png';
  }

  @override
  Future<void> keepImages(Set<String> keep) async => kept = keep;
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
        expect(rows[0]['link'], 'pocketdevdesk://agent/m1/t2');
        expect(rows[1]['detail'], 'Needs you · proj');
        expect(rows[2]['detail'], 'Running tests · proj');
        expect(rows[3]['detail'], 'proj');
        expect(rows[3]['dot'], 0);
      },
    );

    test('a_row_link_names_the_run', () {
      final d = agentsData(
        [
          onMachine(
            'm1',
            Agent.fromJson({...agent('t1').toJson(), 'run_id': 'p5-6'}),
          ),
        ],
        live: true,
        now: _now,
      );
      final rows = (d['rows']! as List).cast<Map<String, Object?>>();
      expect(rows.single['link'], 'pocketdevdesk://agent/m1/t1?run=p5-6');
    });

    test('a_tmux_row_links_to_its_pane_and_run', () {
      final d = agentsData(
        [
          onMachine(
            'm1',
            Agent.fromJson({
              ...agent('tmux-7').toJson(),
              'run_id': 'p42-1700',
              'backend': 'tmux',
              'capabilities': ['screen', 'history'],
            }),
          ),
        ],
        live: true,
        now: _now,
      );
      final rows = (d['rows']! as List).cast<Map<String, Object?>>();
      expect(
        rows.single['link'],
        'pocketdevdesk://agent/m1/tmux-7?run=p42-1700',
      );
    });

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

    test(
      'not_live_keeps_the_last_rows_as_they_were_without_ages_or_offline_names',
      () {
        // In the background the feed stops and marks everything stale: that is not
        // a machine going offline, and nothing is wrong to shout about.
        final d = agentsData(
          [onMachine('m1', agent('t1', phase: Phase.needsYou), stale: true)],
          live: false,
          now: _now,
          icon: (m) => '/icons/${m.agent.terminal}.png',
        );
        expect(d['head'], '1 needs you');
        expect(d['asOf'], 'as of 14:02');
        final rows = (d['rows']! as List).cast<Map<String, Object?>>();
        expect(rows.single['title'], 'Fix the thing');
        expect(rows.single['age'], '');
        expect(rows.single['dot'], isNot(0));
        expect(rows.single['icon'], '/icons/t1.png');
      },
    );

    test('a_long_list_is_capped', () {
      final d = agentsData(
        [
          for (var i = 0; i < widgetRows + 5; i++)
            onMachine('m1', agent('t$i')),
        ],
        live: true,
        now: _now,
      );
      expect(d['rows'], hasLength(widgetRows));
    });
  });

  test('a_mod_widget_is_read_with_its_unit_and_at_most_six_rings', () {
    final o = ModOutput.fromJson({
      'blocks': <Object?>[],
      'widget': {
        'type': 'rings',
        'items': [
          {'label': 'Claude', 'logo': 'claude', 'value': 42},
          {'label': 'bad'},
          {'label': 'Codex', 'value': 81, 'max': 100},
          {'label': 'Gemini', 'value': 95, 'tone': 'ok'},
          for (var i = 0; i < 6; i++) {'label': 'More $i', 'value': 1},
        ],
        'unit': 'used',
      },
    });
    final widget = o.widget! as RingsWidget;
    final rings = widget.rings;
    expect(rings, hasLength(RingsWidget.maxRings));
    expect(rings.take(3).map((r) => r.label), ['Claude', 'Codex', 'Gemini']);
    expect(widget.unit, 'used');
    expect(rings[0].shownTone, ModTone.ok);
    expect(rings[1].shownTone, ModTone.warn);
    expect(rings[2].shownTone, ModTone.ok, reason: 'its own tone wins');
    expect(
      ModOutput.fromJson({
        'widget': {'type': 'spark'},
      }).widget,
      isNull,
    );
  });

  group('mod widget kinds', () {
    test('a_stat_widget_sends_its_figures_as_text_with_their_colour', () {
      final w =
          ModWidget.fromJson({
                'type': 'stat',
                'items': [
                  {'label': 'Root', 'value': '26%', 'tone': 'bad'},
                  {'label': 'Free', 'value': 693},
                  {'label': 'Note', 'value': 'x', 'tone': 'muted'},
                ],
              })!
              as StatWidget;
      expect(statItems(w), [
        {'label': 'Root', 'value': '26%', 'color': Tk.attention.toARGB32()},
        {'label': 'Free', 'value': '693', 'color': Tk.text.toARGB32()},
        {'label': 'Note', 'value': 'x', 'color': Tk.muted.toARGB32()},
      ]);
      final d = modWidgetData(
        kind: 'stat',
        items: statItems(w),
        link: 'pocketdevdesk://mod/m1/disk',
        title: 'Disk',
        at: _now,
      );
      expect(d['kind'], 'stat');
      expect(d['items'], hasLength(3));
      expect(d.containsKey('rings'), isFalse);
      expect(d['asOf'], 'as of 14:02');
      expect(d['bg'], isA<int>());
    });

    test('a_list_widget_sends_its_lines', () {
      final w =
          ModWidget.fromJson({
                'type': 'list',
                'items': [
                  'plain',
                  {'text': 'dirty: 2 uncommitted', 'tone': 'warn'},
                ],
              })!
              as ListWidget;
      expect(listItems(w), [
        {'text': 'plain', 'color': Tk.text.toARGB32()},
        {'text': 'dirty: 2 uncommitted', 'color': Tk.text.toARGB32()},
      ]);
    });

    test('a_meters_widget_sends_percent_and_unit_as_text_beside_its_bars', () {
      final w =
          ModWidget.fromJson({
                'type': 'meters',
                'unit': 'used',
                'items': [
                  {'label': 'Load', 'value': 3, 'max': 24},
                  {'label': 'Memory', 'value': 95},
                ],
              })!
              as MetersWidget;
      expect(meterItems(w, ['/b/1.png', '/b/2.png']), [
        {
          'label': 'Load',
          'value': '13% used',
          'color': Tk.text.toARGB32(),
          'bar': '/b/1.png',
        },
        {
          'label': 'Memory',
          'value': '95% used',
          'color': Tk.attention.toARGB32(),
          'bar': '/b/2.png',
        },
      ]);
    });

    test('rings_keep_their_pictures_and_say_their_kind', () {
      final d = modWidgetData(
        rings: ['/r/1.png'],
        link: 'pocketdevdesk://mod/m1/quota',
        title: 'Plan Quotas',
        at: _now,
      );
      expect(d['kind'], 'rings');
      expect(d['rings'], ['/r/1.png']);
      expect(d.containsKey('items'), isFalse);
    });
  });

  test('modLink_round_trips', () {
    expect(parseModLink(modLink('m 1', 'plan-quotas')), ('m 1', 'plan-quotas'));
  });

  test('parseModLink_takes_only_mod_links', () {
    expect(parseModLink('pocketdevdesk://agent/m1/t1'), isNull);
    expect(parseModLink('pocketdevdesk://mod/m1'), isNull);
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

    // When set, ring pictures wait for it: a slow draw.
    Completer<void>? drawGate;

    HomeWidgetsController start(FakeSource source) => HomeWidgetsController(
      out: out,
      source: source,
      links: links.stream,
      live: () => live,
      mods: mods,
      theme: theme,
      clock: () => now,
      paintIcon: (p, k) async => Uint8List(1),
      paintPill: (r, {unit = ''}) async {
        await drawGate?.future;
        return Uint8List(1);
      },
    )..start();

    test('writes_on_a_change_only_with_icons_and_says_as_of_when_the_feed_stops', () async {
      final source = _Stream();
      start(source);
      final waiting = [onMachine('m1', agent('t1', phase: Phase.needsYou))];
      source.ctrl.add(waiting);
      await pumpEventQueue();
      source.ctrl.add(waiting);
      await pumpEventQueue();
      // Written once without its icon, then again once it is drawn; never twice
      // for the same thing.
      final agentWrites = out.writes.where((w) => w.$1 == 'needs_you');
      expect(agentWrites, hasLength(2));
      expect(out.saved, hasLength(1));
      final row = ((out.writes.last.$2['rows']! as List).single as Map);
      expect(row['icon'], '/files/widgets/${out.saved.single}.png');
      expect(out.writes.last.$2['head'], '1 needs you');

      live = false;
      links.add(null);
      await pumpEventQueue();
      expect(out.writes.last.$2['asOf'], 'as of 14:02');

      // A new minute is a new "as of": written again, once.
      live = true;
      now = _now.add(const Duration(minutes: 1));
      links.add(null);
      await pumpEventQueue();
      expect(out.writes.last.$2['asOf'], '14:03');
    });

    test(
      'pictures_a_widget_shows_stay_until_their_replacements_are_written',
      () async {
        backend.mods['m1'] = [
          modInfo('quota', places: ['page', 'widget']),
        ];
        Map<String, Object?> rings(int claude) => {
          'blocks': <Object?>[],
          'widget': {
            'type': 'rings',
            'items': [
              {'label': 'Claude', 'logo': 'claude', 'value': claude},
              {'label': 'Codex', 'logo': 'openai', 'value': 10},
            ],
          },
        };
        backend.outputs['quota'] = rings(40);
        final source = _Stream();
        start(source);
        source.ctrl.add(const []);
        await mods.load();
        await mods.setEnabled('m1', 'quota', true);
        await mods.refreshStrips();
        await pumpEventQueue();
        List<String> shown() =>
            ((out.writes.lastWhere((w) => w.$1 == 'mod:m1/quota').$2['rings'])!
                    as List)
                .map(
                  (p) => (p! as String).split('/').last.replaceAll('.png', ''),
                )
                .toList();
        final before = shown();
        expect(before, hasLength(2));

        // Claude moves on; its new ring is slow to draw.
        drawGate = Completer();
        backend.outputs['quota'] = rings(55);
        await mods.refreshStrips(force: true);
        await pumpEventQueue();
        expect(
          shown(),
          before,
          reason: 'not written until every ring is drawn',
        );
        expect(out.kept, containsAll(before), reason: 'what it shows stays');

        drawGate!.complete();
        await pumpEventQueue();
        final after = shown();
        expect(after.first, isNot(before.first));
        expect(after.last, before.last, reason: 'Codex did not change');
        expect(
          out.kept,
          isNot(contains(before.first)),
          reason: 'then the old one goes',
        );
      },
    );

    test('a_mod_widget_is_drawn_ring_by_ring_and_offered_once_read', () async {
      backend.mods['m1'] = [
        modInfo('quota', places: ['page', 'widget']),
      ];
      backend.outputs['quota'] = {
        'blocks': <Object?>[],
        'widget': {
          'type': 'rings',
          'items': [
            {'label': 'Claude', 'logo': 'claude', 'value': 42},
          ],
        },
      };
      start(_Stream());
      await mods.load();
      await mods.setEnabled('m1', 'quota', true);
      expect(out.writes.where((w) => w.$1 == 'mod_list'), isEmpty);
      await mods.refreshStrips();
      await pumpEventQueue();
      final list = out.writes.lastWhere((w) => w.$1 == 'mod_list').$2;
      expect(list['mods'], [
        {'key': 'mod:m1/quota', 'title': 'quota', 'machine': 'Box'},
      ]);
      final w = out.writes.lastWhere((w) => w.$1 == 'mod:m1/quota').$2;
      expect(w['link'], 'pocketdevdesk://mod/m1/quota');
      expect(w['rings'], hasLength(1));
      expect(w['asOf'], 'as of 14:02');
      expect(
        mods.strips,
        isEmpty,
        reason: 'a widget-only mod has no home strip',
      );
    });

    test(
      'stat_and_list_widgets_are_written_at_once_without_pictures',
      () async {
        backend.mods['m1'] = [
          modInfo('disk', places: ['page', 'widget']),
          modInfo('git', places: ['page', 'widget']),
        ];
        backend.outputs['disk'] = {
          'blocks': <Object?>[],
          'widget': {
            'type': 'stat',
            'items': [
              {'label': 'Root', 'value': '26%'},
            ],
          },
        };
        backend.outputs['git'] = {
          'blocks': <Object?>[],
          'widget': {
            'type': 'list',
            'items': ['dirty: 2 uncommitted'],
          },
        };
        start(_Stream());
        await mods.load();
        await mods.setEnabled('m1', 'disk', true);
        await mods.setEnabled('m1', 'git', true);
        await mods.refreshStrips();
        await pumpEventQueue();
        final disk = out.writes.lastWhere((w) => w.$1 == 'mod:m1/disk').$2;
        expect(disk['kind'], 'stat');
        expect((disk['items']! as List).single, containsPair('value', '26%'));
        expect(disk['link'], 'pocketdevdesk://mod/m1/disk');
        final git = out.writes.lastWhere((w) => w.$1 == 'mod:m1/git').$2;
        expect(git['kind'], 'list');
        expect(
          (git['items']! as List).single,
          containsPair('text', 'dirty: 2 uncommitted'),
        );
        expect(out.saved, isEmpty, reason: 'text needs no picture');
        final list = out.writes.lastWhere((w) => w.$1 == 'mod_list').$2;
        expect(list['mods'], hasLength(2));
      },
    );

    test('a_meters_widget_is_written_once_its_bars_are_drawn', () async {
      backend.mods['m1'] = [
        modInfo('load', places: ['page', 'widget']),
      ];
      backend.outputs['load'] = {
        'blocks': <Object?>[],
        'widget': {
          'type': 'meters',
          'items': [
            {'label': 'Load', 'value': 3, 'max': 24},
            {'label': 'Memory', 'value': 40},
          ],
        },
      };
      final bars = <ModRing>[];
      final gate = Completer<void>();
      HomeWidgetsController(
        out: out,
        source: _Stream(),
        links: links.stream,
        live: () => live,
        mods: mods,
        theme: theme,
        clock: () => now,
        paintIcon: (p, k) async => Uint8List(1),
        paintBar: (m) async {
          bars.add(m);
          await gate.future;
          return Uint8List(1);
        },
      ).start();
      await mods.load();
      await mods.setEnabled('m1', 'load', true);
      await mods.refreshStrips();
      await pumpEventQueue();
      expect(bars.map((b) => b.label), ['Load', 'Memory']);
      expect(
        out.writes.where((w) => w.$1 == 'mod:m1/load'),
        isEmpty,
        reason: 'not before every bar is drawn',
      );
      gate.complete();
      await pumpEventQueue();
      final w = out.writes.lastWhere((w) => w.$1 == 'mod:m1/load').$2;
      expect(w['kind'], 'meters');
      final items = (w['items']! as List).cast<Map<String, Object?>>();
      expect(items.map((i) => i['value']), ['13%', '40%']);
      expect(
        items.map((i) => i['bar']),
        everyElement(startsWith('/files/widgets/b')),
      );
    });

    test('widget_polish_done_dot_pins_summary_and_ask_link', () {
      final a = onMachine(
        'm1',
        agent('t1', phase: Phase.needsYou, title: 'Needs'),
      );
      final b = onMachine(
        'm1',
        agent('t2', phase: Phase.done, title: 'Finished'),
      );
      final data = agentsData(
        [a, b],
        live: true,
        now: _now,
        pins: {'m1/t2'},
        summaries: {'m1/t2': 'Fixed login bug'},
        hasAi: true,
      );
      expect(data['askLink'], 'pocketdevdesk://ask');
      final rows = (data['rows']! as List).cast<Map<String, Object?>>();
      expect(rows.first['title'], 'Finished');
      expect(rows.first['dot'], Tk.ok.toARGB32());
      expect(rows.first['detail'], 'Fixed login bug');
    });
  });
}

class _Stream extends FakeSource {
  _Stream() : super(const []);
  final ctrl = StreamController<List<MachineAgent>>.broadcast();
  @override
  Stream<List<MachineAgent>> get agents => ctrl.stream;
}
