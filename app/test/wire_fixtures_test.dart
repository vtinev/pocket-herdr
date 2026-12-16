import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/data/wire/ask.dart';
import 'package:pocketdevdesk/data/wire/chat_event.dart';
import 'package:pocketdevdesk/data/wire/cursor.dart';
import 'package:pocketdevdesk/data/wire/mods.dart';

/// `fixtures/wire/*.json` is the contract shared with pocketd's own tests.
Object? roundtrip(String name, Map<String, Object?> json) {
  if (name == 'agent') return Agent.fromJson(json).toJson();
  if (name == 'ask') return Ask.fromJson(json).toJson();
  if (name == 'cursor') return Cursor.fromJson(json).toJson();
  if (name.startsWith('chat-')) return ChatEvent.fromJson(json).toJson();
  fail('no Dart type for fixtures/wire/$name.json');
}

void main() {
  final files = Directory('../fixtures/wire')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.json'))
      .toList();

  test('there are wire fixtures to check', () {
    expect(files, isNotEmpty);
  });

  test('every_wire_fixture_roundtrips', () {
    for (final f in files) {
      final name = f.uri.pathSegments.last.replaceAll('.json', '');
      final original = jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
      expect(roundtrip(name, original), original, reason: name);
    }
  });

  test('an agent kind this app does not know is other, not a crash', () {
    final json = jsonDecode(
      File('../fixtures/wire/agent.json').readAsStringSync(),
    ) as Map<String, Object?>;
    json['kind'] = 'brand-new-agent';
    json['phase'] = 'brand-new-phase';
    final agent = Agent.fromJson(json);
    expect(agent.kind, AgentKind.other);
    expect(agent.phase, Phase.unknown);
  });

  test('an agent carries its run id when pocketd sends one', () {
    final json = jsonDecode(
      File('../fixtures/wire/agent.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final absent = Agent.fromJson(json);
    expect(absent.runId, isNull);
    expect(absent.toJson().containsKey('run_id'), isFalse);

    json['run_id'] = 'p4242-1796114800000';
    final present = Agent.fromJson(json);
    expect(present.runId, 'p4242-1796114800000');
    expect(present.toJson(), json);
  });

  group('capabilities', () {
    Map<String, Object?> agentJson() =>
        jsonDecode(File('../fixtures/wire/agent.json').readAsStringSync())
            as Map<String, Object?>;

    test('absent_fields_mean_herdr_core_with_everything_granted', () {
      final agent = Agent.fromJson(agentJson());
      expect(agent.backend, 'hc');
      expect(agent.paneLabel, isNull);
      expect(agent.capabilities, isNull);
      expect(agent.unavailableReasons, isEmpty);
      for (final name in Agent.capabilityNames) {
        expect(agent.can(name), isTrue, reason: name);
        expect(agent.whyNot(name), isNull, reason: name);
      }
      final out = agent.toJson();
      expect(out.containsKey('backend'), isFalse);
      expect(out.containsKey('capabilities'), isFalse);
      expect(out.containsKey('unavailable_reasons'), isFalse);
    });

    test('an_unknown_capability_name_grants_nothing', () {
      final all = Agent.fromJson(agentJson());
      expect(all.can('teleport'), isFalse);
      expect(all.whyNot('teleport'), 'Not available for this agent');

      final json = agentJson()..['capabilities'] = ['teleport', 'screen'];
      final some = Agent.fromJson(json);
      expect(some.can('teleport'), isFalse);
      expect(some.can('screen'), isTrue);
      expect(some.can('send'), isFalse);
    });

    test('a_tmux_agent_decodes_its_grants_and_reasons_and_round_trips', () {
      final json = agentJson()
        ..['terminal'] = 'tmux-7'
        ..['backend'] = 'tmux'
        ..['place'] = 'work:1.0'
        ..['capabilities'] = ['screen', 'history']
        ..['unavailable_reasons'] = {
          'answer': 'Not available for tmux yet',
          'end': 'Not available for tmux yet',
          'interrupt': 'Not available for tmux yet',
          'keys': 'Not available for tmux yet',
          'model': "Model control isn't available for tmux yet",
          'send': 'Not available for tmux yet',
        };
      final agent = Agent.fromJson(json);
      expect(agent.terminal, 'tmux-7');
      expect(agent.backend, 'tmux');
      expect(agent.place, 'work:1.0');
      expect(agent.paneLabel, 'tmux work:1.0');
      expect(agent.capabilities, {'screen', 'history'});
      expect(agent.can('screen'), isTrue);
      expect(agent.can('history'), isTrue);
      expect(agent.whyNot('screen'), isNull);
      expect(agent.can('send'), isFalse);
      expect(agent.whyNot('send'), 'Not available for tmux yet');
      expect(
        agent.whyNot('model'),
        "Model control isn't available for tmux yet",
      );
      expect(agent.can('launch'), isFalse);
      expect(agent.whyNot('launch'), 'Not available for this agent');
      expect(agent.toJson(), json);
    });

    test('a_tmux_pane_without_its_place_is_still_labelled_tmux', () {
      final json = agentJson()..['backend'] = 'tmux';
      final agent = Agent.fromJson(json);
      expect(agent.place, isNull);
      expect(agent.paneLabel, 'tmux');
      expect(agent.toJson().containsKey('place'), isFalse);
    });

    test('malformed_capability_fields_never_crash', () {
      final json = agentJson()
        ..['capabilities'] = ['send', 3, null]
        ..['unavailable_reasons'] = {'end': 'gone', 'keys': 4};
      final agent = Agent.fromJson(json);
      expect(agent.capabilities, {'send'});
      expect(agent.unavailableReasons, {'end': 'gone'});
      expect(agent.whyNot('keys'), 'Not available for this agent');

      final odd = Agent.fromJson(
        agentJson()
          ..['capabilities'] = 'screen'
          ..['unavailable_reasons'] = ['x'],
      );
      expect(odd.capabilities, isNull);
      expect(odd.unavailableReasons, isEmpty);
    });
  });

  test('chat events replace by type and id', () {
    final a = ChatEvent.fromJson({
      'type': 'tool',
      'id': 'x',
      'name': 'Bash',
      'kind': 'bash',
      'title': 't',
      'status': 'running',
      'truncated': false,
    });
    final b = ChatEvent.fromJson({
      'type': 'message',
      'id': 'x',
      'role': 'user',
      'text': 'hi',
    });
    expect(a.key, 'tool:x');
    expect(b.key, 'message:x');
    expect(a.key == b.key, isFalse);
  });

  group('mod widgets', () {
    ModWidget? read(Map<String, Object?> widget) =>
        ModOutput.fromJson({'blocks': <Object?>[], 'widget': widget}).widget;

    test('rings_are_read_as_before', () {
      final w = read({
        'type': 'rings',
        'unit': 'used',
        'items': [
          {'label': 'Claude', 'logo': 'claude', 'value': 42},
        ],
      });
      expect(w, isA<RingsWidget>());
      final rings = w! as RingsWidget;
      expect(rings.unit, 'used');
      expect(rings.rings.single.max, 100);
      expect(rings.rings.single.logo, 'claude');
    });

    test('stat_takes_text_or_numbers_and_at_most_three', () {
      final w = read({
        'type': 'stat',
        'items': [
          {'label': 'Root', 'value': '26%', 'tone': 'warn'},
          {'label': 'Free', 'value': 693.0},
          {'label': 'no value'},
          {'value': 'no label'},
          {'label': 'Load', 'value': 1.5},
          {'label': 'Fourth', 'value': 'cut'},
        ],
      });
      final stat = w! as StatWidget;
      expect(stat.items.map((i) => i.label), ['Root', 'Free', 'Load']);
      expect(stat.items.map((i) => i.value), ['26%', '693', '1.5']);
      expect(stat.items[0].tone, ModTone.warn);
      expect(stat.items[1].tone, isNull);
    });

    test('list_takes_strings_or_text_objects_and_at_most_five', () {
      final w = read({
        'type': 'list',
        'items': [
          'plain',
          {'text': 'toned', 'tone': 'bad'},
          42,
          {'tone': 'ok'},
          'three',
          'four',
          'five',
          'six',
        ],
      });
      final list = w! as ListWidget;
      expect(list.items.map((i) => i.text), [
        'plain',
        'toned',
        'three',
        'four',
        'five',
      ]);
      expect(list.items[0].tone, isNull);
      expect(list.items[1].tone, ModTone.bad);
    });

    test('meters_take_numbers_a_unit_and_at_most_four', () {
      final w = read({
        'type': 'meters',
        'unit': 'used',
        'items': [
          {'label': 'Load', 'value': 3, 'max': 24},
          {'label': 'Memory', 'value': 95},
          {'label': 'text value', 'value': '9'},
          {'label': 'Disk', 'value': 10, 'tone': 'bad'},
          {'label': 'Swap', 'value': 1},
          {'label': 'Fifth', 'value': 1},
        ],
      });
      final meters = w! as MetersWidget;
      expect(meters.unit, 'used');
      expect(meters.items.map((i) => i.label), [
        'Load',
        'Memory',
        'Disk',
        'Swap',
      ]);
      expect(meters.items[0].fraction, 0.125);
      expect(meters.items[1].shownTone, ModTone.bad);
      expect(meters.items[2].shownTone, ModTone.bad, reason: 'its own tone');
      expect(meters.items[3].shownTone, ModTone.ok);
    });

    test('a_wrong_shape_or_an_unknown_kind_is_skipped', () {
      for (final bad in <Object?>[
        null,
        'stat',
        {'type': 'stat'},
        {'type': 'stat', 'items': 'x'},
        {'type': 'stat', 'items': <Object?>[]},
        {
          'type': 'list',
          'items': [1, 2],
        },
        {
          'type': 'meters',
          'items': [
            {'label': 'x'},
          ],
        },
        {
          'type': 'spark',
          'items': ['a'],
        },
      ]) {
        expect(
          ModOutput.fromJson({'widget': bad}).widget,
          isNull,
          reason: '$bad',
        );
      }
    });

    group('from_blocks', () {
      ModWidget? fromPage(List<Object?> blocks, [Object? widget]) =>
          ModOutput.fromJson({'blocks': blocks, 'widget': ?widget}).widget;

      test('meters_in_cards_make_a_meters_widget', () {
        final w = fromPage([
          {'type': 'text', 'text': 'hello'},
          {
            'type': 'card',
            'title': 'Claude',
            'children': [
              {'type': 'stat', 'label': 'Plan', 'value': 'Max'},
              {
                'type': 'row',
                'children': [
                  {
                    'type': 'meter',
                    'label': '5-Hour',
                    'value': 42,
                    'max': 100,
                    'suffix': 'used',
                  },
                ],
              },
            ],
          },
          {'type': 'meter', 'label': '7-Day', 'value': 9, 'max': 10},
        ]);
        // The stat comes first in the page, so the stats make it.
        expect(w, isA<StatWidget>());
        expect((w! as StatWidget).items.single.value, 'Max');
        final m =
            fromPage([
                  {
                    'type': 'meter',
                    'label': '5-Hour',
                    'value': 42,
                    'max': 100,
                    'suffix': 'used',
                  },
                  {'type': 'meter', 'label': '7-Day', 'value': 9, 'max': 10},
                  {'type': 'stat', 'label': 'Plan', 'value': 'Max'},
                ])!
                as MetersWidget;
        expect([for (final i in m.items) i.label], ['5-Hour', '7-Day']);
        expect(m.items.last.fraction, closeTo(0.9, 1e-9));
        expect(m.unit, 'used');
      });

      test('list_blocks_make_a_list_widget', () {
        final w = fromPage([
          {'type': 'badge', 'text': 'Max'},
          {
            'type': 'list',
            'items': ['one', 'two'],
          },
          {
            'type': 'list',
            'items': ['three'],
          },
        ]);
        expect(
          [for (final l in (w! as ListWidget).items) l.text],
          ['one', 'two', 'three'],
        );
      });

      test('a_printed_widget_wins_and_no_usable_block_means_none', () {
        final w = fromPage(
          [
            {'type': 'stat', 'label': 'Plan', 'value': 'Max'},
          ],
          {
            'type': 'list',
            'items': ['own'],
          },
        );
        expect(w, isA<ListWidget>());
        expect(
          fromPage([
            {'type': 'text', 'text': 'hello'},
            {'type': 'meter', 'value': 3},
            {'type': 'button', 'label': 'Go', 'arg': 'x'},
          ]),
          isNull,
        );
      });
    });
  });
}
